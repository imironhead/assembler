#!/usr/bin/env bash
# The only dispatch command the lead is allowed to run:
#   ./seed/dispatch/run-worker.sh <issue-number>              start a worker
#   ./seed/dispatch/run-worker.sh <issue-number> --continue   send it back with feedback
# All rules live in dispatch.py; this wrapper only chooses a Python interpreter.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Print the Python to use: the repo's virtualenv if present, else python3 on PATH.
pick_python() {
  if [ -x "$REPO_ROOT/.venv/bin/python" ]; then
    echo "$REPO_ROOT/.venv/bin/python"
  else
    command -v python3
  fi
}

PYTHON="$(pick_python)"
exec "$PYTHON" "$SCRIPT_DIR/dispatch.py" "$@"
