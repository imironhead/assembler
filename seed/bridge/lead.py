"""Runs one lead turn through Claude Code in headless mode."""

from __future__ import annotations

import asyncio
import json
import os
import signal

import state as st
from config import CLAUDE_BIN, REPO_DIR, ROLE_FILE, TURN_TIMEOUT_SEC

_current_proc: asyncio.subprocess.Process | None = None


def is_running() -> bool:
    """Return True while a lead turn is in progress."""
    return _current_proc is not None and _current_proc.returncode is None


def kill() -> bool:
    """Abort the running lead turn, if any. Returns True if something was killed."""
    if is_running():
        # Claude Code may spawn children, so signal the whole process group.
        try:
            os.killpg(_current_proc.pid, signal.SIGTERM)
        except ProcessLookupError:
            return False
        return True
    return False


async def run(prompt: str) -> str:
    """Send a prompt to the lead, wait for the reply, and return its text."""
    global _current_proc
    args = [
        CLAUDE_BIN,
        "-p",
        "--output-format", "json",
        "--permission-mode", "acceptEdits",
        "--append-system-prompt", ROLE_FILE.read_text(encoding="utf-8"),
    ]
    if st.state.get("session_id"):
        args += ["--resume", st.state["session_id"]]

    # The prompt goes through stdin so text starting with "-" is never
    # parsed as a CLI flag.
    _current_proc = await asyncio.create_subprocess_exec(
        *args,
        cwd=REPO_DIR,
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        start_new_session=True,
    )
    proc = _current_proc
    try:
        out, err = await asyncio.wait_for(
            proc.communicate(prompt.encode("utf-8")), timeout=TURN_TIMEOUT_SEC
        )
    except asyncio.TimeoutError:
        kill()
        await proc.wait()
        return f"⏱ 這輪超過 {TURN_TIMEOUT_SEC} 秒，已中止。"
    finally:
        _current_proc = None

    if proc.returncode in (-signal.SIGTERM, -signal.SIGKILL):
        return "⏹ 這輪已被中止。"
    return _parse_reply(out, err, proc.returncode)


def _parse_reply(out: bytes, err: bytes, returncode: int | None) -> str:
    """Turn Claude Code's JSON output into reply text and update session state."""
    try:
        data = json.loads(out.decode("utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError):
        tail = err.decode("utf-8", "replace")[-1500:]
        return f"⚠️ lead 沒有正常回覆（exit {returncode}）。\n{tail}"

    if data.get("session_id"):
        st.state["session_id"] = data["session_id"]
    st.state["last_cost_usd"] = data.get("total_cost_usd")
    st.save()

    reply = data.get("result") or "（lead 沒有輸出文字）"
    if data.get("is_error"):
        reply = "⚠️ " + reply
    return reply
