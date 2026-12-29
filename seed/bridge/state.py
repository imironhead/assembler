"""Persistent bridge state (work hours, lead session, already-notified events)."""

from __future__ import annotations

import json
import logging

from config import BRIDGE_RUNTIME, LEGACY_STATE_FILE, STATE_FILE

log = logging.getLogger("bridge.state")

# Keys of events already delivered to the lead are kept so that a restart
# does not replay them; the list is trimmed to this length.
MAX_NOTIFIED = 500

DEFAULT_STATE = {
    "active": False,
    "session_id": None,
    "last_cost_usd": None,
    "session_turns": 0,           # turns run in the current lead session
    "last_input_tokens": None,    # total input tokens of the last turn
    "rotate_pending": False,      # start a fresh session before the next turn
    "notified": [],
}


def load() -> dict:
    """Load state from disk, migrating the v1 file if present."""
    for path in (STATE_FILE, LEGACY_STATE_FILE):
        if path.exists():
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
                return {**DEFAULT_STATE, **data}
            except json.JSONDecodeError:
                log.warning("State file %s is corrupt, ignoring it", path)
    return dict(DEFAULT_STATE)


state = load()


def save() -> None:
    """Write the current state to disk atomically."""
    BRIDGE_RUNTIME.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(STATE_FILE)


def was_notified(key: str) -> bool:
    """Return True if an event with this key was already queued."""
    return key in state["notified"]


def mark_notified(key: str) -> None:
    """Remember that an event with this key was queued, and persist it."""
    state["notified"].append(key)
    del state["notified"][:-MAX_NOTIFIED]
    save()
