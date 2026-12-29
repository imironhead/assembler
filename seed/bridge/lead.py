"""Runs one lead turn through Claude Code in headless mode."""

from __future__ import annotations

import asyncio
import json
import os
import signal
from datetime import datetime

import state as st
from config import (
    BRIDGE_RUNTIME,
    CLAUDE_BIN,
    LEAD_MODEL,
    LEAD_ROTATE_INPUT_TOKENS,
    LEAD_ROTATE_TURNS,
    REPO_DIR,
    ROLE_FILE,
    TURN_TIMEOUT_SEC,
    USAGE_FILE,
)

FRESH_SESSION_NOTE = (
    "（bridge 為了控制用量開了新的 session。你不記得之前的對話，"
    "請先讀 STATUS.md、DECISIONS.md、ROADMAP.md 恢復狀態，再處理下面的內容。）\n\n"
)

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


def reset_session() -> None:
    """Forget the current session so the next turn starts fresh."""
    st.state.update(session_id=None, session_turns=0, rotate_pending=False)
    st.save()


def _needs_rotation() -> bool:
    """Decide whether the next turn should start a fresh session to keep context small."""
    if not st.state.get("session_id"):
        return False
    if st.state.get("rotate_pending"):
        return True
    turns = st.state.get("session_turns") or 0
    return LEAD_ROTATE_TURNS > 0 and turns >= LEAD_ROTATE_TURNS


async def run(prompt: str, kind: str = "user") -> str:
    """Send a prompt to the lead, wait for the reply, and return its text.

    `kind` is the event type that triggered this turn; it is only recorded
    in the usage log.
    """
    global _current_proc
    if _needs_rotation():
        reset_session()
        prompt = FRESH_SESSION_NOTE + prompt

    args = [
        CLAUDE_BIN,
        "-p",
        "--model", LEAD_MODEL,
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
    return _parse_reply(out, err, proc.returncode, kind)


def total_input_tokens(usage: dict) -> int:
    """Sum every kind of input token in a usage record (fresh, cache write, cache read)."""
    return sum(int(usage.get(k) or 0) for k in (
        "input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))


def _log_usage(kind: str, data: dict) -> None:
    """Append one line describing this turn's cost and tokens to usage.jsonl."""
    usage = data.get("usage") or {}
    record = {
        "ts": datetime.now().astimezone().isoformat(timespec="seconds"),
        "kind": kind,
        "model": LEAD_MODEL,
        "session_id": data.get("session_id"),
        "session_turn": st.state.get("session_turns"),
        "cost_usd": data.get("total_cost_usd"),
        "input_tokens": total_input_tokens(usage),
        "output_tokens": usage.get("output_tokens"),
    }
    BRIDGE_RUNTIME.mkdir(parents=True, exist_ok=True)
    with USAGE_FILE.open("a", encoding="utf-8") as f:
        f.write(json.dumps(record, ensure_ascii=False) + "\n")


def _parse_reply(out: bytes, err: bytes, returncode: int | None, kind: str) -> str:
    """Turn Claude Code's JSON output into reply text and update session state."""
    try:
        data = json.loads(out.decode("utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError):
        tail = err.decode("utf-8", "replace")[-1500:]
        return f"⚠️ lead 沒有正常回覆（exit {returncode}）。\n{tail}"

    if data.get("session_id"):
        st.state["session_id"] = data["session_id"]
    st.state["session_turns"] = (st.state.get("session_turns") or 0) + 1
    st.state["last_cost_usd"] = data.get("total_cost_usd")
    input_tokens = total_input_tokens(data.get("usage") or {})
    st.state["last_input_tokens"] = input_tokens
    if LEAD_ROTATE_INPUT_TOKENS > 0 and input_tokens >= LEAD_ROTATE_INPUT_TOKENS:
        st.state["rotate_pending"] = True
    st.save()
    _log_usage(kind, data)

    reply = data.get("result") or "（lead 沒有輸出文字）"
    if data.get("is_error"):
        reply = "⚠️ " + reply
    return reply
