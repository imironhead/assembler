"""Reads worker status files written by seed/dispatch/dispatch.py, and stops workers."""

from __future__ import annotations

import json
import logging
import os
import signal
from datetime import datetime, timezone
from pathlib import Path

from config import WORKERS_DIR

log = logging.getLogger("bridge.workers")

FINISHED_STATES = {"done", "blocked", "failed", "timeout", "killed", "error"}


def _now() -> str:
    """Current time as an ISO 8601 string."""
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _status_path(worker_id: str) -> Path:
    """Path of the status file for a worker."""
    return WORKERS_DIR / worker_id / "status.json"


def read_all() -> list[dict]:
    """Return every worker's status, oldest first. Unreadable files are skipped."""
    statuses = []
    if not WORKERS_DIR.exists():
        return statuses
    for path in sorted(WORKERS_DIR.glob("*/status.json")):
        try:
            statuses.append(json.loads(path.read_text(encoding="utf-8")))
        except (OSError, json.JSONDecodeError):
            log.warning("Cannot read %s", path)
    return statuses


def write(status: dict) -> None:
    """Overwrite a worker's status file atomically."""
    path = _status_path(status["id"])
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(status, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(path)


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


def running() -> list[dict]:
    """Return workers whose status is 'running' and whose process is still alive."""
    return [s for s in read_all() if s.get("state") == "running" and pid_alive(s.get("pid"))]


def reap_dead() -> list[dict]:
    """Mark 'running' workers whose process vanished as 'error'. Returns the ones changed."""
    changed = []
    for s in read_all():
        if s.get("state") == "running" and not pid_alive(s.get("pid")):
            s.update(state="error", finished_at=_now(),
                     summary="worker 程序意外結束，沒有留下結果")
            write(s)
            changed.append(s)
    return changed


def kill_all() -> list[str]:
    """Stop every running worker and mark it 'killed'. Returns the stopped ids."""
    stopped = []
    for s in running():
        # Supervisor and Claude Code run in separate process groups; stop both.
        for pgid in (s.get("claude_pgid"), s.get("pgid") or s.get("pid")):
            if not pgid:
                continue
            try:
                os.killpg(pgid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        s.update(state="killed", finished_at=_now(), summary="被 /stop 中止")
        write(s)
        stopped.append(s["id"])
    return stopped


def event_key(status: dict) -> str:
    """Dedupe key for a finished worker: the same run is reported only once."""
    return f"worker:{status['id']}:{status.get('finished_at')}"


def describe(status: dict) -> str:
    """One-paragraph description of a finished worker, used as the lead's event text."""
    wid = status["id"]
    lines = [
        f"worker {wid} 結束，狀態：{status.get('state')}",
        f"branch：{status.get('branch')}",
        f"摘要：{status.get('summary') or '（無）'}",
        f"報告：.runtime/workers/{wid}/report.md",
    ]
    return "\n".join(lines)
