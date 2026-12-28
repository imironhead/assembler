#!/usr/bin/env python3
"""Dispatches worker agents. The lead reaches this only through run-worker.sh.

Usage (via run-worker.sh):
  run-worker.sh <issue>              start a worker for a GitHub issue
  run-worker.sh <issue> --continue   send the worker back with feedback from
                                     .runtime/feedback/issue-<issue>.md

What this script enforces, so the lead cannot change it:
  - only open issues written by the trusted author are accepted
  - each worker gets its own branch and worktree under .worktrees/
  - the worker runs with a minimal environment: no GH_TOKEN, no Telegram token
  - worker permissions come from seed/dispatch/worker-settings.json
  - at most MAX_WORKERS run at once, and none while the bridge is paused
  - the result is written to .runtime/workers/issue-<n>/ by this script,
    not by the worker, so a crash or timeout is still reported

Standard library only; runs on the macOS system Python (3.9+).
"""

from __future__ import annotations

import fnmatch
import json
import os
import re
import shutil
import signal
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

DISPATCH_DIR = Path(__file__).resolve().parent
SEED_DIR = DISPATCH_DIR.parent
REPO = SEED_DIR.parent

WORKERS_DIR = REPO / ".runtime" / "workers"
FEEDBACK_DIR = REPO / ".runtime" / "feedback"
BRIDGE_STATE = REPO / ".runtime" / "bridge" / "state.json"
WORKTREE_BASE = REPO / ".worktrees"

WORKER_SETTINGS = DISPATCH_DIR / "worker-settings.json"
PROMPT_TEMPLATE = DISPATCH_DIR / "worker-prompt.txt"
PROTECTED_PATHS = DISPATCH_DIR / "protected-paths.txt"
WORKER_ROLE = SEED_DIR / "roles" / "worker.md"

CLAUDE_BIN = os.environ.get("CLAUDE_BIN", "claude")
GH_BIN = os.environ.get("GH_BIN", "gh")
MAX_WORKERS = int(os.environ.get("MAX_WORKERS", "2"))
WORKER_TIMEOUT_SEC = int(os.environ.get("WORKER_TIMEOUT_SEC", "3600"))
TRUSTED_AUTHOR = os.environ.get("SEED_TRUSTED_AUTHOR", "imironhead")

# Only these variables reach the worker. Tokens are deliberately absent.
ENV_PASSTHROUGH = ("HOME", "USER", "LOGNAME", "PATH", "SHELL", "TMPDIR",
                   "LANG", "LC_ALL", "LC_CTYPE", "TERM", "ANTHROPIC_API_KEY")

FINISHED_STATES = {"done", "blocked", "failed", "timeout", "killed", "error"}


class DispatchError(Exception):
    """A refusal that is reported to the lead as a one-line message."""


# ------------------------------------------------------------------ helpers ----

def now() -> str:
    """Current time as an ISO 8601 string."""
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def worker_id(issue: str) -> str:
    """Worker id used for directories and status files."""
    return f"issue-{issue}"


def worker_dir(wid: str) -> Path:
    """Directory holding a worker's status, prompt, report and log."""
    return WORKERS_DIR / wid


def read_status(wid: str) -> dict | None:
    """Load a worker's status file, or None if it does not exist."""
    path = worker_dir(wid) / "status.json"
    if not path.exists():
        return None
    return json.loads(path.read_text(encoding="utf-8"))


def write_status(status: dict) -> None:
    """Write a worker's status file atomically."""
    d = worker_dir(status["id"])
    d.mkdir(parents=True, exist_ok=True)
    tmp = d / "status.tmp"
    tmp.write_text(json.dumps(status, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(d / "status.json")


def pid_alive(pid: int | None) -> bool:
    """Return True if a process with this pid exists."""
    if not pid:
        return False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def run(cmd: list[str], cwd: Path = REPO, check: bool = True) -> str:
    """Run a command and return its stdout; raise DispatchError on failure when check is set."""
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if check and proc.returncode != 0:
        raise DispatchError(f"{' '.join(cmd[:3])} 失敗：{proc.stderr.strip()[:300]}")
    return proc.stdout.strip()


def slugify(title: str) -> str:
    """Make a short branch-safe slug from an issue title (ASCII only)."""
    slug = re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")
    return slug[:40].strip("-")


# ------------------------------------------------------------------- checks ----

def check_bridge_active() -> None:
    """Refuse while the bridge is paused. Running without a bridge (manual use) is allowed."""
    if not BRIDGE_STATE.exists():
        return
    try:
        active = json.loads(BRIDGE_STATE.read_text(encoding="utf-8")).get("active", True)
    except json.JSONDecodeError:
        return
    if not active:
        raise DispatchError("目前是收工狀態，不能派工。")


def running_workers() -> list[str]:
    """Ids of workers that are running right now."""
    ids = []
    if WORKERS_DIR.exists():
        for path in WORKERS_DIR.glob("*/status.json"):
            try:
                s = json.loads(path.read_text(encoding="utf-8"))
            except json.JSONDecodeError:
                continue
            if s.get("state") == "running" and pid_alive(s.get("pid")):
                ids.append(s["id"])
    return ids


def check_capacity(wid: str) -> None:
    """Refuse if this worker is already running or all slots are taken."""
    busy = running_workers()
    if wid in busy:
        raise DispatchError(f"{wid} 已經在執行中。")
    if len(busy) >= MAX_WORKERS:
        raise DispatchError(f"同時最多 {MAX_WORKERS} 個 worker，目前執行中：{', '.join(busy)}。")


# -------------------------------------------------------------------- issue ----

def fetch_issue(issue: str) -> dict:
    """Read an issue with gh and verify it is open and written by the trusted author."""
    raw = run([GH_BIN, "issue", "view", issue, "--json", "title,body,author,state,comments"])
    data = json.loads(raw)
    author = (data.get("author") or {}).get("login")
    if author != TRUSTED_AUTHOR:
        raise DispatchError(f"issue #{issue} 的作者是 {author}，不是 {TRUSTED_AUTHOR}，拒絕派工。")
    if data.get("state") != "OPEN":
        raise DispatchError(f"issue #{issue} 不是 open 狀態。")
    return data


def render_brief(issue: str, data: dict) -> str:
    """Issue title, body and the trusted author's comments, as the worker's brief."""
    parts = [f"# Issue #{issue}：{data['title']}", "", data.get("body") or "（沒有內文）"]
    comments = [c for c in data.get("comments") or []
                if (c.get("author") or {}).get("login") == TRUSTED_AUTHOR]
    if comments:
        parts += ["", "## 補充說明（留言）"]
        for c in comments:
            parts += ["", c.get("body", "")]
    return "\n".join(parts) + "\n"


# ----------------------------------------------------------------- worktree ----

def default_branch_ref() -> str:
    """Ref new branches start from: origin's default branch, falling back to master/main."""
    ref = run(["git", "rev-parse", "--abbrev-ref", "origin/HEAD"], check=False)
    if ref and ref != "origin/HEAD":
        return ref
    for name in ("origin/master", "origin/main", "master", "main"):
        if run(["git", "rev-parse", "--verify", "--quiet", name], check=False):
            return name
    raise DispatchError("找不到預設分支。")


def exclude_worker_dir() -> None:
    """Make git ignore .worker/ in every worktree (via the shared info/exclude file)."""
    common = Path(run(["git", "rev-parse", "--git-common-dir"]))
    if not common.is_absolute():
        common = REPO / common
    exclude = common / "info" / "exclude"
    exclude.parent.mkdir(parents=True, exist_ok=True)
    existing = exclude.read_text(encoding="utf-8") if exclude.exists() else ""
    if ".worker/" not in existing.splitlines():
        with exclude.open("a", encoding="utf-8") as f:
            f.write(("\n" if existing and not existing.endswith("\n") else "") + ".worker/\n")


def create_worktree(issue: str, title: str) -> tuple[Path, str, str]:
    """Create a fresh branch and worktree for an issue. Returns (path, branch, base ref)."""
    wt = WORKTREE_BASE / worker_id(issue)
    if wt.exists():
        raise DispatchError(f"{wt.relative_to(REPO)} 已存在；要退回修改請用 --continue。")
    run(["git", "fetch", "origin"], check=False)  # best effort; offline still works
    base = default_branch_ref()
    slug = slugify(title)
    branch = f"feature/{issue}-{slug}" if slug else f"feature/{issue}"
    WORKTREE_BASE.mkdir(parents=True, exist_ok=True)
    run(["git", "worktree", "add", "-b", branch, str(wt), base])
    return wt, branch, base


def reset_worker_outputs(wt: Path) -> Path:
    """Prepare an empty .worker/ directory in the worktree and return it."""
    out = wt / ".worker"
    out.mkdir(exist_ok=True)
    for name in ("status", "report.md"):
        (out / name).unlink(missing_ok=True)
    return out


# ------------------------------------------------------------------ dispatch ----

def dispatch(issue: str, cont: bool) -> None:
    """Validate, prepare the worktree and prompt, then start the supervisor in the background."""
    if not re.fullmatch(r"\d{1,6}", issue):
        raise DispatchError("issue 編號格式不對，只接受數字。")
    wid = worker_id(issue)
    check_bridge_active()
    check_capacity(wid)
    data = fetch_issue(issue)
    exclude_worker_dir()

    previous = read_status(wid)
    if cont:
        if not previous or previous.get("state") not in FINISHED_STATES:
            raise DispatchError(f"{wid} 沒有已結束的紀錄，不能 --continue。")
        feedback_file = FEEDBACK_DIR / f"{wid}.md"
        if not feedback_file.exists():
            raise DispatchError(f"請先把退回意見寫到 .runtime/feedback/{wid}.md。")
        feedback = feedback_file.read_text(encoding="utf-8")
        feedback_file.rename(feedback_file.with_name(f"{wid}.{datetime.now():%Y%m%d-%H%M%S}.md"))
        wt, branch, base = Path(previous["worktree"]), previous["branch"], previous["base"]
        if not wt.exists():
            raise DispatchError(f"worktree {wt} 不見了，不能 --continue。")
        round_no = previous.get("round", 1) + 1
        session_id = previous.get("session_id")
    else:
        feedback = ""
        wt, branch, base = create_worktree(issue, data["title"])
        round_no = 1
        session_id = None

    out = reset_worker_outputs(wt)
    (out / "brief.md").write_text(render_brief(issue, data), encoding="utf-8")
    prompt = PROMPT_TEMPLATE.read_text(encoding="utf-8").format(
        issue=issue, branch=branch, base=base, round=round_no,
        feedback=feedback.strip() or "（無，這是第一輪）",
    )
    d = worker_dir(wid)
    d.mkdir(parents=True, exist_ok=True)
    (d / "prompt.md").write_text(prompt, encoding="utf-8")

    status = {
        "id": wid, "issue": int(issue), "state": "running", "round": round_no,
        "branch": branch, "base": base, "worktree": str(wt),
        "session_id": session_id, "started_at": now(), "finished_at": None,
    }
    log = (d / "worker.log").open("a", encoding="utf-8")
    proc = subprocess.Popen(
        [sys.executable, str(Path(__file__).resolve()), "--supervise", wid],
        cwd=REPO, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
        start_new_session=True,  # survives the lead's turn ending
    )
    status.update(pid=proc.pid, pgid=proc.pid)
    write_status(status)
    print(f"已派工：{wid}（第 {round_no} 輪）\nbranch：{branch}\nworktree：{wt.relative_to(REPO)}\n"
          f"完成後 bridge 會用系統事件通知你，報告在 .runtime/workers/{wid}/report.md")


# ---------------------------------------------------------------- supervise ----

def worker_env() -> dict:
    """Minimal environment for the worker: no tokens, no Claude Code nesting markers."""
    return {k: os.environ[k] for k in ENV_PASSTHROUGH if k in os.environ}


def protected_globs() -> list[str]:
    """Path patterns a worker must not change, from protected-paths.txt."""
    if not PROTECTED_PATHS.exists():
        return []
    lines = PROTECTED_PATHS.read_text(encoding="utf-8").splitlines()
    return [l.strip() for l in lines if l.strip() and not l.lstrip().startswith("#")]


def collect_git_facts(wt: Path, base: str) -> dict:
    """Mechanical facts about the worker's branch, so nobody has to read the diff."""
    commits = run(["git", "rev-list", "--count", f"{base}..HEAD"], cwd=wt, check=False)
    changed = run(["git", "diff", "--name-only", f"{base}...HEAD"], cwd=wt, check=False)
    dirty = run(["git", "status", "--porcelain"], cwd=wt, check=False)
    changed_files = [f for f in changed.splitlines() if f]
    globs = protected_globs()
    violations = [f for f in changed_files if any(fnmatch.fnmatch(f, g) for g in globs)]
    return {
        "commits": int(commits) if commits.isdigit() else None,
        "changed_files": changed_files,
        "uncommitted": [l for l in dirty.splitlines() if l],
        "violations": violations,
    }


def read_worker_verdict(out: Path) -> tuple[str | None, str]:
    """Read .worker/status: first line is done/blocked/failed, the rest is the summary."""
    path = out / "status"
    if not path.exists():
        return None, ""
    lines = path.read_text(encoding="utf-8").strip().splitlines()
    if not lines:
        return None, ""
    verdict = lines[0].strip().lower()
    if verdict not in ("done", "blocked", "failed"):
        return None, "\n".join(lines)
    return verdict, "\n".join(lines[1:]).strip()


def wait_for_own_status(wid: str, timeout: float = 15.0) -> dict:
    """Wait until dispatch() has recorded this process as the worker's supervisor."""
    import time
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        status = read_status(wid)
        if status and status.get("pid") == os.getpid():
            return status
        time.sleep(0.2)
    raise SystemExit(f"status for {wid} was never written; giving up")


def supervise(wid: str) -> None:
    """Run the worker to completion (or timeout) and write its final status and report."""
    status = wait_for_own_status(wid)
    wt, d = Path(status["worktree"]), worker_dir(wid)
    out = wt / ".worker"
    args = [
        CLAUDE_BIN, "-p",
        "--output-format", "json",
        "--permission-mode", "acceptEdits",
        "--settings", str(WORKER_SETTINGS),
        "--append-system-prompt", WORKER_ROLE.read_text(encoding="utf-8"),
    ]
    if status.get("session_id"):
        args += ["--resume", status["session_id"]]

    child = subprocess.Popen(
        args, cwd=wt, env=worker_env(), text=True,
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        start_new_session=True,
    )
    status["claude_pgid"] = child.pid
    write_status(status)

    def on_term(signum, frame):
        """On /stop: kill the worker's process group, record it, and exit."""
        try:
            os.killpg(child.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        status.update(state="killed", finished_at=now(), summary="被 /stop 中止")
        write_status(status)
        sys.exit(1)

    signal.signal(signal.SIGTERM, on_term)

    prompt = (d / "prompt.md").read_text(encoding="utf-8")
    timed_out = False
    try:
        stdout, stderr = child.communicate(prompt, timeout=WORKER_TIMEOUT_SEC)
    except subprocess.TimeoutExpired:
        timed_out = True
        os.killpg(child.pid, signal.SIGKILL)
        stdout, stderr = child.communicate()

    result = {}
    try:
        result = json.loads(stdout or "{}")
    except json.JSONDecodeError:
        pass
    if stderr:
        print(stderr[-4000:], file=sys.stderr)

    verdict, summary = read_worker_verdict(out)
    if timed_out:
        state, summary = "timeout", f"超過 {WORKER_TIMEOUT_SEC} 秒被中止。{summary}".strip()
    elif verdict:
        state = verdict
    else:
        state = "failed"
        summary = summary or "worker 沒有留下 .worker/status。" + \
            (f" 最後輸出：{(result.get('result') or '')[-300:]}" if result else "")

    report_src = out / "report.md"
    report_dst = d / "report.md"
    if report_src.exists():
        shutil.copyfile(report_src, report_dst)
    else:
        report_dst.write_text(
            f"# {wid}：worker 沒有留下報告\n\n最後輸出：\n\n{result.get('result') or '（無）'}\n",
            encoding="utf-8",
        )

    facts = collect_git_facts(wt, status["base"])
    if facts["violations"]:
        summary = f"⚠️ 動到受保護路徑：{', '.join(facts['violations'])}。{summary}"
    status.update(
        state=state, summary=summary, finished_at=now(), exit_code=child.returncode,
        session_id=result.get("session_id") or status.get("session_id"),
        cost_usd=result.get("total_cost_usd"), **facts,
    )
    write_status(status)


# ---------------------------------------------------------------------- main ----

def main(argv: list[str]) -> int:
    """Parse arguments and run dispatch or supervise; print refusals for the lead."""
    if len(argv) >= 2 and argv[0] == "--supervise":
        supervise(argv[1])
        return 0
    if not argv or len(argv) > 2 or (len(argv) == 2 and argv[1] != "--continue"):
        print("用法：run-worker.sh <issue 編號> [--continue]", file=sys.stderr)
        return 2
    try:
        dispatch(argv[0], cont=len(argv) == 2)
    except DispatchError as e:
        print(f"派工失敗：{e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
