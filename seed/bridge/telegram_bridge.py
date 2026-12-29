"""Telegram front-end and event loop for the lead agent (bridge v2).

Everything the lead reacts to goes through one queue:
  - messages from Ironhead (always first)
  - engineer finished / failed          (watchers.watch_engineers)
  - CI results on the lead's PRs         (watchers.watch_ci)
  - periodic check-ups while working     (watchers.heartbeat)

Commands:
  /work    start working
  /pause   stop taking new work; the running lead turn and engineers finish
  /stop    stop now: abort the lead turn and kill all engineers
  /status  show state
  /cost    today's usage of the lead and the engineers
  /new     start a fresh lead session (lead recovers from the state files)
"""

from __future__ import annotations

import asyncio
import logging

from telegram import Update
from telegram.constants import ChatAction
from telegram.ext import Application, CommandHandler, ContextTypes, MessageHandler, filters

import engineers
import lead
import state as st
import usage
import watchers
from config import ALLOWED_USER_ID, REPO_DIR, SILENT_PREFIX, TG_CHUNK, TOKEN
from events import Event, queue

logging.basicConfig(format="%(asctime)s %(levelname)s %(name)s %(message)s", level=logging.INFO)
log = logging.getLogger("bridge")

# Set while working; the dispatcher waits on it before taking the next event.
# Created in on_startup so it belongs to the bot's event loop.
active_flag: asyncio.Event | None = None
background_tasks: list[asyncio.Task] = []


# ------------------------------------------------------------------ helpers ----

def split_message(text: str) -> list[str]:
    """Split a long reply into chunks that fit in one Telegram message."""
    chunks = []
    while len(text) > TG_CHUNK:
        cut = text.rfind("\n", 0, TG_CHUNK)
        if cut <= 0:
            cut = TG_CHUNK
        chunks.append(text[:cut])
        text = text[cut:].lstrip("\n")
    chunks.append(text)
    return chunks


async def send(app: Application, text: str) -> None:
    """Send text to Ironhead, split into several messages if needed."""
    for chunk in split_message(text):
        await app.bot.send_message(chat_id=ALLOWED_USER_ID, text=chunk)


def set_active(value: bool) -> None:
    """Switch work hours on or off and persist the change."""
    st.state["active"] = value
    st.save()
    if active_flag is None:
        return
    if value:
        active_flag.set()
    else:
        active_flag.clear()


def build_prompt(event: Event) -> str:
    """Wrap an event as the text the lead receives."""
    if event.kind == "user":
        return event.text
    return (
        f"[系統事件：{event.kind}]\n{event.text}\n\n"
        f"（這不是 Ironhead 傳的訊息。依照角色檔的「事件處理」規則處理；"
        f"不需要通知 Ironhead 時，回覆以 {SILENT_PREFIX} 開頭。）"
    )


async def keep_typing(app: Application) -> None:
    """Show 'typing…' in the chat until cancelled."""
    while True:
        await app.bot.send_chat_action(chat_id=ALLOWED_USER_ID, action=ChatAction.TYPING)
        await asyncio.sleep(4)


# --------------------------------------------------------------- dispatcher ----

async def dispatcher(app: Application) -> None:
    """Take events off the queue one at a time and hand them to the lead."""
    while True:
        await active_flag.wait()
        event = await queue.get()
        if not st.state["active"]:
            # Paused while waiting: keep the event for the next /work.
            queue.requeue(event)
            continue
        await handle_event(app, event)


async def handle_event(app: Application, event: Event) -> None:
    """Run one lead turn for an event and deliver the reply."""
    is_user = event.kind == "user"
    typing = asyncio.create_task(keep_typing(app)) if is_user else None
    try:
        reply = await lead.run(build_prompt(event), kind=event.kind)
    except Exception as exc:  # never let one bad turn kill the dispatcher
        log.exception("Lead turn failed")
        reply = f"⚠️ bridge 呼叫 lead 時出錯：{exc}"
    finally:
        if typing:
            typing.cancel()

    if not is_user and reply.startswith(SILENT_PREFIX):
        log.info("Silent reply to %s event: %s", event.kind, reply[:200])
    else:
        prefix = "" if is_user else f"🔔 [{event.kind}] "
        await send(app, prefix + reply)

    if not st.state["active"] and not lead.is_running():
        await send(app, "這輪做完了，lead 已停止接新工作。")


# ------------------------------------------------------------------ handlers ----

async def on_message(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    """Queue a text message from Ironhead for the lead."""
    if not st.state["active"]:
        await update.message.reply_text("目前是收工狀態。要開工請傳 /work")
        return
    if lead.is_running() or queue.size() > 0:
        await update.message.reply_text("lead 正在忙，這則已排隊（會優先處理）。")
    queue.put_user(update.message.text)


async def cmd_work(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    """Start working: accept messages and process queued events."""
    set_active(True)
    await watchers.caffeinate.sync()
    pending = queue.size()
    note = f"，佇列裡有 {pending} 件事待處理" if pending else ""
    await update.message.reply_text(f"開工。lead 已上線{note}。")


async def cmd_pause(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    """Stop taking new work; running lead turn and engineers are allowed to finish."""
    set_active(False)
    busy = []
    if lead.is_running():
        busy.append("lead 這輪")
    n = len(engineers.running())
    if n:
        busy.append(f"{n} 個 engineer")
    if busy:
        await update.message.reply_text(
            f"收到。{'、'.join(busy)}做完就停；期間的事件會留到下次 /work。"
        )
    else:
        await update.message.reply_text("已收工。")
    await watchers.caffeinate.sync()


async def cmd_stop(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    """Stop immediately: abort the lead turn and kill every engineer."""
    set_active(False)
    killed_lead = lead.kill()
    killed_engineers = engineers.kill_all()
    await watchers.caffeinate.sync()
    parts = []
    if killed_lead:
        parts.append("lead 這輪")
    if killed_engineers:
        parts.append(f"engineer {', '.join(killed_engineers)}")
    msg = f"已立即停止：{'、'.join(parts)}已中止。" if parts else "已收工（沒有進行中的工作）。"
    await update.message.reply_text(msg)


async def cmd_status(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    """Report work hours, lead session, queue and engineers."""
    cost = st.state.get("last_cost_usd")
    running = engineers.running()
    lines = [
        f"狀態：{'開工中' if st.state['active'] else '收工'}",
        f"lead：{'處理中' if lead.is_running() else '閒置'}",
        f"佇列：{queue.size()} 件",
        f"engineer：{', '.join(s['id'] for s in running) if running else '無'}",
        f"session：第 {st.state.get('session_turns') or 0} 輪"
        f"{'（下一輪換新）' if st.state.get('rotate_pending') else ''}",
        f"上一輪花費：{f'${cost:.4f}' if isinstance(cost, (int, float)) else '—'}",
    ]
    await update.message.reply_text("\n".join(lines))


async def cmd_new(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    """Forget the lead session so the next turn starts fresh from the state files."""
    if lead.is_running():
        await update.message.reply_text("lead 還在處理，等這輪結束再開新 session。")
        return
    lead.reset_session()
    await update.message.reply_text("下一輪會開新的 session，lead 會從狀態檔恢復。")


async def cmd_cost(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    """Show today's usage of the lead (per event type) and of the engineers."""
    await update.message.reply_text(usage.summary())


# ------------------------------------------------------------------ lifecycle ----

async def on_startup(app: Application) -> None:
    """Restore work hours and start the background loops."""
    global active_flag
    active_flag = asyncio.Event()
    if st.state["active"]:
        active_flag.set()
    for coro in (
        dispatcher(app),
        watchers.watch_engineers(),
        watchers.watch_ci(),
        watchers.heartbeat(),
        watchers.caffeinate.loop(),
    ):
        background_tasks.append(asyncio.create_task(coro))
    log.info("Bridge v2 started. repo=%s active=%s", REPO_DIR, st.state["active"])


async def on_shutdown(app: Application) -> None:
    """Cancel background loops and release caffeinate."""
    for task in background_tasks:
        task.cancel()
    watchers.caffeinate.stop()


def main() -> None:
    """Build the Telegram application and run it until interrupted."""
    if not TOKEN or not ALLOWED_USER_ID:
        raise SystemExit("TELEGRAM_BOT_TOKEN and TELEGRAM_ALLOWED_USER_ID must be set in seed/bridge/.env")
    app = (
        Application.builder()
        .token(TOKEN)
        .concurrent_updates(True)  # lets /stop work while a turn is running
        .post_init(on_startup)
        .post_shutdown(on_shutdown)
        .build()
    )
    me = filters.User(user_id=ALLOWED_USER_ID)  # everyone else is ignored
    app.add_handler(CommandHandler("work", cmd_work, filters=me))
    app.add_handler(CommandHandler("pause", cmd_pause, filters=me))
    app.add_handler(CommandHandler("stop", cmd_stop, filters=me))
    app.add_handler(CommandHandler("status", cmd_status, filters=me))
    app.add_handler(CommandHandler("new", cmd_new, filters=me))
    app.add_handler(CommandHandler("cost", cmd_cost, filters=me))
    app.add_handler(MessageHandler(me & filters.TEXT & ~filters.COMMAND, on_message))
    app.run_polling()


if __name__ == "__main__":
    main()
