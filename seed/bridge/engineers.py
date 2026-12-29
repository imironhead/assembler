"""Reads engineer status files written by seed/dispatch/dispatch.py, and stops engineers."""

from __future__ import annotations

import json
import logging
import os
import signal
from datetime import datetime, timezone
from pathlib import Path

from config import ENGINEERS_DIR

log = logging.getLogger("bridge.engineers")

FINISHED_STATES = {"done", "blocked", "failed", "timeout", "killed", "error"}


def _now() -> str:
    """Current time as an ISO 8601 string."""
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _status_path(engineer_id: str) -> Path:
    """Path of the status file for an engineer."""
    return ENGINEERS_DIR / engineer_id / "status.json"


def read_all() -> list[dict]:
    """Return every engineer's status, oldest first. Unreadable files are skipped."""
    statuses = []
    if not ENGINEERS_DIR.exists():
        return statuses
    for path in sorted(ENGINEERS_DIR.glob("*/status.json")):
        try:
            statuses.append(json.loads(path.read_text(encoding="utf-8")))
        except (OSError, json.JSONDecodeError):
            log.warning("Cannot read %s", path)
    return statuses


def write(status: dict) -> None:
    """Overwrite an engineer's status file atomically."""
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
    """Return engineers whose status is 'running' and whose process is still alive."""
    return [s for s in read_all() if s.get("state") == "running" and pid_alive(s.get("pid"))]


def reap_dead() -> list[dict]:
    """Mark 'running' engineers whose process vanished as 'error'. Returns the ones changed."""
    changed = []
    for s in read_all():
        if s.get("state") == "running" and not pid_alive(s.get("pid")):
            s.update(state="error", finished_at=_now(),
                     summary="engineer 程序意外結束，沒有留下結果")
            write(s)
            changed.append(s)
    return changed


def kill_all() -> list[str]:
    """Stop every running engineer and mark it 'killed'. Returns the stopped ids."""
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
    """Dedupe key for a finished engineer: the same run is reported only once."""
    return f"engineer:{status['id']}:{status.get('finished_at')}"


def describe(status: dict) -> str:
    """One-paragraph description of a finished engineer, used as the lead's event text."""
    wid = status["id"]
    lines = [
        f"engineer {wid} 結束（第 {status.get('round')} 輪，模型 {status.get('model')}），狀態：{status.get('state')}",
        f"branch：{status.get('branch')}",
        f"摘要：{status.get('summary') or '（無）'}",
        f"報告：.runtime/engineers/{wid}/report.md",
    ]
    return "\n".join(lines)
