"""Telegram bridge for the lead agent.

Relays messages from one allowed Telegram user to Claude Code (headless mode)
running inside the project repository. Work hours are controlled manually:

  /work   start working (lead accepts messages, Mac is kept awake)
  /pause  stop after the current turn finishes
  /stop   stop immediately (kills the running turn)
  /status show state
  /new    start a fresh lead session (lead recovers from the state files)
"""

import asyncio
import json
import logging
import os
import signal
from pathlib import Path

from dotenv import load_dotenv
from telegram import Update
from telegram.constants import ChatAction
from telegram.ext import (
    Application,
    CommandHandler,
    ContextTypes,
    MessageHandler,
    filters,
)

BRIDGE_DIR = Path(__file__).resolve().parent
load_dotenv(BRIDGE_DIR / ".env")

TOKEN = os.environ["TELEGRAM_BOT_TOKEN"]
ALLOWED_USER_ID = int(os.environ["TELEGRAM_ALLOWED_USER_ID"])
REPO_DIR = Path(os.environ.get("REPO_DIR", BRIDGE_DIR.parent.parent)).resolve()
CLAUDE_BIN = os.environ.get("CLAUDE_BIN", "claude")
TURN_TIMEOUT_SEC = int(os.environ.get("TURN_TIMEOUT_SEC", "900"))

ROLE_FILE = REPO_DIR / "seed" / "roles" / "lead.md"
RUNTIME_DIR = REPO_DIR / ".runtime"
STATE_FILE = RUNTIME_DIR / "bridge_state.json"
TG_CHUNK = 4000  # Telegram limit is 4096 characters per message

logging.basicConfig(
    format="%(asctime)s %(levelname)s %(message)s", level=logging.INFO
)
log = logging.getLogger("bridge")


# ---------------------------------------------------------------- state ----

def load_state() -> dict:
    if STATE_FILE.exists():
        try:
            return json.loads(STATE_FILE.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            log.warning("State file is corrupt, starting fresh")
    return {"active": False, "session_id": None, "last_cost_usd": None}


def save_state() -> None:
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(json.dumps(state, indent=2), encoding="utf-8")


state = load_state()
turn_lock = asyncio.Lock()          # one lead turn at a time
current_proc: asyncio.subprocess.Process | None = None
caffeinate_proc: asyncio.subprocess.Process | None = None


# ------------------------------------------------------------ keep awake ----

async def start_caffeinate() -> None:
    """Prevent idle sleep while working (macOS only)."""
    global caffeinate_proc
    if caffeinate_proc and caffeinate_proc.returncode is None:
        return
    try:
        caffeinate_proc = await asyncio.create_subprocess_exec("caffeinate", "-i")
    except FileNotFoundError:
        log.warning("caffeinate not found (not macOS?), skipping")


def stop_caffeinate() -> None:
    global caffeinate_proc
    if caffeinate_proc and caffeinate_proc.returncode is None:
        caffeinate_proc.terminate()
    caffeinate_proc = None


# ------------------------------------------------------------- lead call ----

def kill_current_turn() -> bool:
    if current_proc and current_proc.returncode is None:
        # Claude Code may spawn children, so kill the whole process group.
        os.killpg(current_proc.pid, signal.SIGTERM)
        return True
    return False


async def run_lead(prompt: str) -> str:
    """Run one lead turn and return the reply text."""
    global current_proc
    args = [
        CLAUDE_BIN,
        "-p",
        "--output-format", "json",
        "--permission-mode", "acceptEdits",
        "--append-system-prompt", ROLE_FILE.read_text(encoding="utf-8"),
    ]
    if state.get("session_id"):
        args += ["--resume", state["session_id"]]

    # The prompt goes through stdin so text starting with "-" is never
    # parsed as a CLI flag.
    current_proc = await asyncio.create_subprocess_exec(
        *args,
        cwd=REPO_DIR,
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        start_new_session=True,
    )
    try:
        out, err = await asyncio.wait_for(
            current_proc.communicate(prompt.encode("utf-8")),
            timeout=TURN_TIMEOUT_SEC,
        )
    except asyncio.TimeoutError:
        kill_current_turn()
        return f"⏱ 這輪超過 {TURN_TIMEOUT_SEC} 秒，已中止。"
    finally:
        returncode = current_proc.returncode
        current_proc = None

    if returncode in (-signal.SIGTERM, -signal.SIGKILL):
        return "⏹ 這輪已被中止。"

    try:
        data = json.loads(out.decode("utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError):
        tail = err.decode("utf-8", "replace")[-1500:]
        return f"⚠️ lead 沒有正常回覆（exit {returncode}）。\n{tail}"

    if data.get("session_id"):
        state["session_id"] = data["session_id"]
    state["last_cost_usd"] = data.get("total_cost_usd")
    save_state()

    reply = data.get("result") or "（lead 沒有輸出文字）"
    if data.get("is_error"):
        reply = "⚠️ " + reply
    return reply


# -------------------------------------------------------------- helpers ----

def split_message(text: str) -> list[str]:
    chunks = []
    while len(text) > TG_CHUNK:
        cut = text.rfind("\n", 0, TG_CHUNK)
        if cut <= 0:
            cut = TG_CHUNK
        chunks.append(text[:cut])
        text = text[cut:].lstrip("\n")
    chunks.append(text)
    return chunks


async def keep_typing(update: Update) -> None:
    while True:
        await update.effective_chat.send_action(ChatAction.TYPING)
        await asyncio.sleep(4)


# ------------------------------------------------------------- handlers ----

async def on_message(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not state["active"]:
        await update.message.reply_text("目前是收工狀態。要開工請傳 /work")
        return

    if turn_lock.locked():
        await update.message.reply_text("前一則還在處理，這則已排隊。")

    async with turn_lock:
        if not state["active"]:
            await update.message.reply_text("已收工，這則沒有送出。")
            return
        typing = asyncio.create_task(keep_typing(update))
        try:
            reply = await run_lead(update.message.text)
        finally:
            typing.cancel()
        for chunk in split_message(reply):
            await update.message.reply_text(chunk)

    if not state["active"]:
        stop_caffeinate()
        await update.message.reply_text("這輪做完了，已收工。")


async def cmd_work(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    state["active"] = True
    save_state()
    await start_caffeinate()
    await update.message.reply_text("開工。lead 已上線，Mac 會保持喚醒。")


async def cmd_pause(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    state["active"] = False
    save_state()
    if turn_lock.locked():
        await update.message.reply_text("收到，目前這輪做完就收工。")
    else:
        stop_caffeinate()
        await update.message.reply_text("已收工。")


async def cmd_stop(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    state["active"] = False
    save_state()
    killed = kill_current_turn()
    stop_caffeinate()
    await update.message.reply_text(
        "已立即停止，進行中的這輪被中止。" if killed else "已收工（沒有進行中的工作）。"
    )


async def cmd_status(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    cost = state.get("last_cost_usd")
    lines = [
        f"狀態：{'開工中' if state['active'] else '收工'}",
        f"處理中：{'是' if turn_lock.locked() else '否'}",
        f"session：{state.get('session_id') or '（無）'}",
        f"上一輪花費：{f'${cost:.4f}' if isinstance(cost, (int, float)) else '—'}",
    ]
    await update.message.reply_text("\n".join(lines))


async def cmd_new(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if turn_lock.locked():
        await update.message.reply_text("還有一輪在處理，等它結束再開新 session。")
        return
    state["session_id"] = None
    save_state()
    await update.message.reply_text("下一則訊息會開新的 session，lead 會從狀態檔恢復。")


async def on_startup(app: Application) -> None:
    if state["active"]:
        await start_caffeinate()
    log.info("Bridge started. repo=%s active=%s", REPO_DIR, state["active"])


def main() -> None:
    app = (
        Application.builder()
        .token(TOKEN)
        .concurrent_updates(True)  # lets /stop work while a turn is running
        .post_init(on_startup)
        .build()
    )
    me = filters.User(user_id=ALLOWED_USER_ID)  # everyone else is ignored
    app.add_handler(CommandHandler("work", cmd_work, filters=me))
    app.add_handler(CommandHandler("pause", cmd_pause, filters=me))
    app.add_handler(CommandHandler("stop", cmd_stop, filters=me))
    app.add_handler(CommandHandler("status", cmd_status, filters=me))
    app.add_handler(CommandHandler("new", cmd_new, filters=me))
    app.add_handler(MessageHandler(me & filters.TEXT & ~filters.COMMAND, on_message))
    try:
        app.run_polling()
    finally:
        stop_caffeinate()


if __name__ == "__main__":
    main()
