"""Background loops that turn outside changes into events, and keep the Mac awake."""

from __future__ import annotations

import asyncio
import json
import logging
import time

import lead
import state as st
import engineers
from config import CI_POLL_SEC, GH_BIN, HEARTBEAT_MIN, REPO_DIR, ENGINEER_POLL_SEC
from events import queue

log = logging.getLogger("bridge.watchers")

# Number of the lead's open PRs seen by the last CI poll (None = unknown).
open_pr_count: int | None = None

CI_FAILED = {"FAILURE", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE", "ERROR"}


# ------------------------------------------------------------------ engineers ----

def check_engineers_once() -> int:
    """Queue an event for every newly finished engineer. Returns how many were queued."""
    engineers.reap_dead()
    queued = 0
    for status in engineers.read_all():
        if status.get("state") not in engineers.FINISHED_STATES:
            continue
        key = engineers.event_key(status)
        if st.was_notified(key):
            continue
        queue.put_system("engineer", engineers.describe(status), key)
        st.mark_notified(key)
        queued += 1
    return queued


async def watch_engineers() -> None:
    """Poll engineer status files forever."""
    while True:
        try:
            check_engineers_once()
        except Exception:  # keep the loop alive whatever happens
            log.exception("Engineer watcher failed")
        await asyncio.sleep(ENGINEER_POLL_SEC)


# ----------------------------------------------------------------------- CI ----

def rollup_result(checks: list[dict]) -> str | None:
    """Collapse a PR's statusCheckRollup into 'success', 'failure', 'pending' or None (no checks)."""
    if not checks:
        return None
    for c in checks:
        # CheckRun entries have status/conclusion; StatusContext entries have state.
        if "state" in c and "status" not in c:
            if c["state"] in ("PENDING", "EXPECTED"):
                return "pending"
        elif c.get("status") != "COMPLETED":
            return "pending"
    for c in checks:
        if (c.get("conclusion") or c.get("state") or "") in CI_FAILED:
            return "failure"
    return "success"


async def fetch_open_prs() -> list[dict] | None:
    """List open PRs authored by the token owner (the lead), or None if gh failed."""
    # --author @me keeps PRs opened by strangers out of the lead's events.
    proc = await asyncio.create_subprocess_exec(
        GH_BIN, "pr", "list", "--state", "open", "--author", "@me",
        "--json", "number,headRefName,headRefOid,statusCheckRollup",
        cwd=REPO_DIR,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
    )
    out, err = await proc.communicate()
    if proc.returncode != 0:
        log.warning("gh pr list failed: %s", err.decode("utf-8", "replace").strip())
        return None
    return json.loads(out.decode("utf-8") or "[]")


async def check_ci_once() -> int:
    """Queue an event for every PR whose checks just finished. Returns how many were queued."""
    global open_pr_count
    prs = await fetch_open_prs()
    if prs is None:
        return 0
    open_pr_count = len(prs)
    queued = 0
    for pr in prs:
        result = rollup_result(pr.get("statusCheckRollup") or [])
        if result not in ("success", "failure"):
            continue
        key = f"ci:{pr['number']}:{pr['headRefOid']}:{result}"
        if st.was_notified(key):
            continue
        verdict = "全部通過" if result == "success" else "有失敗"
        text = f"PR #{pr['number']}（branch {pr['headRefName']}）的檢查{verdict}。"
        queue.put_system("ci", text, key)
        st.mark_notified(key)
        queued += 1
    return queued


async def watch_ci() -> None:
    """Poll GitHub for CI results while working. Disabled when CI_POLL_SEC is 0."""
    if CI_POLL_SEC <= 0:
        return
    while True:
        if st.state["active"]:
            try:
                await check_ci_once()
            except FileNotFoundError:
                log.warning("gh is not installed; CI watcher stopped")
                return
            except Exception:
                log.exception("CI watcher failed")
        await asyncio.sleep(CI_POLL_SEC)


# ---------------------------------------------------------------- heartbeat ----

HEARTBEAT_TEXT = "定時巡檢：檢查 engineer、PR 和 ready 的工作票，有空出的名額就派工。沒事的話用 [靜默] 回覆。"


def has_work_in_flight() -> bool:
    """True if an engineer is running or the lead has open PRs; otherwise a check-up is pointless."""
    return bool(engineers.running()) or (open_pr_count or 0) > 0


async def heartbeat() -> None:
    """While working, queue a check-up event every HEARTBEAT_MIN minutes."""
    if HEARTBEAT_MIN <= 0:
        return
    last = time.monotonic()
    while True:
        await asyncio.sleep(30)
        if not st.state["active"]:
            last = time.monotonic()  # restart the interval after /work
            continue
        if time.monotonic() - last < HEARTBEAT_MIN * 60:
            continue
        last = time.monotonic()
        if not has_work_in_flight():
            log.info("Heartbeat skipped: nothing in flight")
            continue
        if not queue.has_pending("heartbeat"):
            queue.put_system("heartbeat", HEARTBEAT_TEXT)


# --------------------------------------------------------------- keep awake ----

class Caffeinate:
    """Keeps a `caffeinate -i` process alive while there is work going on (macOS)."""

    def __init__(self) -> None:
        """Start with no caffeinate process."""
        self._proc: asyncio.subprocess.Process | None = None

    def wanted(self) -> bool:
        """Mac should stay awake while working, or while a lead turn or engineer still runs."""
        return st.state["active"] or lead.is_running() or bool(engineers.running())

    async def sync(self) -> None:
        """Start or stop caffeinate so that it matches wanted()."""
        alive = self._proc is not None and self._proc.returncode is None
        if self.wanted() and not alive:
            try:
                self._proc = await asyncio.create_subprocess_exec("caffeinate", "-i")
            except FileNotFoundError:
                log.warning("caffeinate not found (not macOS?)")
        elif not self.wanted() and alive:
            self.stop()

    def stop(self) -> None:
        """Terminate caffeinate if it is running."""
        if self._proc is not None and self._proc.returncode is None:
            self._proc.terminate()
        self._proc = None

    async def loop(self) -> None:
        """Re-check every few seconds forever."""
        while True:
            try:
                await self.sync()
            except Exception:
                log.exception("Caffeinate sync failed")
            await asyncio.sleep(5)


caffeinate = Caffeinate()
