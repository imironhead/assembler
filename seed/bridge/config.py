"""Configuration for the bridge, loaded once from seed/bridge/.env."""

from __future__ import annotations

import os
from pathlib import Path

from dotenv import load_dotenv

BRIDGE_DIR = Path(__file__).resolve().parent
# load_dotenv puts values into os.environ, so child processes (the lead,
# and through it run-engineer.sh) inherit GH_TOKEN, MAX_ENGINEERS, etc.
load_dotenv(BRIDGE_DIR / ".env")


def _int_env(name: str, default: int) -> int:
    """Read an integer environment variable, falling back to a default."""
    raw = os.environ.get(name, "").strip()
    return int(raw) if raw else default


TOKEN = os.environ.get("TELEGRAM_BOT_TOKEN", "")
ALLOWED_USER_ID = _int_env("TELEGRAM_ALLOWED_USER_ID", 0)
REPO_DIR = Path(os.environ.get("REPO_DIR", BRIDGE_DIR.parent.parent)).resolve()
CLAUDE_BIN = os.environ.get("CLAUDE_BIN", "claude")
GH_BIN = os.environ.get("GH_BIN", "gh")

LEAD_MODEL = os.environ.get("LEAD_MODEL", "opus")

TURN_TIMEOUT_SEC = _int_env("TURN_TIMEOUT_SEC", 900)
# Start a fresh lead session after this many turns, or after a turn whose
# total input (summed over every model call in that turn) exceeds this many
# tokens. The lead recovers from the state files. 0 disables either rule.
LEAD_ROTATE_TURNS = _int_env("LEAD_ROTATE_TURNS", 30)
LEAD_ROTATE_INPUT_TOKENS = _int_env("LEAD_ROTATE_INPUT_TOKENS", 500_000)
HEARTBEAT_MIN = _int_env("HEARTBEAT_MIN", 30)          # 0 disables heartbeats
ENGINEER_POLL_SEC = _int_env("ENGINEER_POLL_SEC", 10)
CI_POLL_SEC = _int_env("CI_POLL_SEC", 60)               # 0 disables CI polling

ROLE_FILE = REPO_DIR / "seed" / "roles" / "lead.md"
RUNTIME_DIR = REPO_DIR / ".runtime"
BRIDGE_RUNTIME = RUNTIME_DIR / "bridge"                 # lead must not read this
STATE_FILE = BRIDGE_RUNTIME / "state.json"
USAGE_FILE = BRIDGE_RUNTIME / "usage.jsonl"             # one line per lead turn
LEGACY_STATE_FILE = RUNTIME_DIR / "bridge_state.json"   # v1 location
ENGINEERS_DIR = RUNTIME_DIR / "engineers"                   # written by the supervisor

SILENT_PREFIX = "[靜默]"
TG_CHUNK = 4000  # Telegram limit is 4096 characters per message
