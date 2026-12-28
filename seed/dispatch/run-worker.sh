#!/usr/bin/env bash
# Usage: seed/dispatch/run-worker.sh <issue-number>
# Dispatch a worker agent to handle a GitHub issue.
# The worker runs headless in a git worktree and notifies lead when done.

set -e

ISSUE=$1

if [ -z "$ISSUE" ]; then
  echo "Usage: $0 <issue-number>"
  exit 1
fi

REPO_ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
DISPATCH_DIR="$REPO_ROOT/seed/dispatch"
WORKTREE_BASE="$REPO_ROOT/.worktrees"
WORKTREE_DIR="$WORKTREE_BASE/issue-$ISSUE"
LOG_FILE="$WORKTREE_BASE/issue-$ISSUE.log"

# Fetch issue title to build branch name
ISSUE_TITLE=$(gh issue view "$ISSUE" --json title -q .title 2>/dev/null \
  | tr '[:upper:]' '[:lower:]' \
  | sed 's/[^a-z0-9]/-/g' \
  | sed 's/--*/-/g' \
  | sed 's/^-//;s/-$//' \
  | cut -c1-40)

BRANCH="feature/${ISSUE}-${ISSUE_TITLE}"

echo "→ Issue   : #$ISSUE"
echo "→ Branch  : $BRANCH"
echo "→ Worktree: $WORKTREE_DIR"
echo "→ Log     : $LOG_FILE"

# Ensure master is up to date
git -C "$REPO_ROOT" fetch origin
git -C "$REPO_ROOT" checkout master
git -C "$REPO_ROOT" merge --ff-only origin/master

# Create worktree
mkdir -p "$WORKTREE_BASE"
git -C "$REPO_ROOT" worktree add "$WORKTREE_DIR" -b "$BRANCH"

# Inject worker settings (not committed to repo)
mkdir -p "$WORKTREE_DIR/.claude"
cp "$DISPATCH_DIR/worker-settings.json" "$WORKTREE_DIR/.claude/settings.json"

# Build prompt (substitute $ISSUE)
PROMPT=$(sed "s/\$ISSUE/$ISSUE/g" "$DISPATCH_DIR/worker-prompt.txt")

# Launch worker in background
echo "→ Starting worker..."
cd "$WORKTREE_DIR"
nohup claude -p "$PROMPT" > "$LOG_FILE" 2>&1 &
WORKER_PID=$!

echo "→ Worker PID: $WORKER_PID"
echo "→ Tail log : tail -f $LOG_FILE"
echo ""
echo "Worker dispatched. Lead will be notified via issue comment when done."
