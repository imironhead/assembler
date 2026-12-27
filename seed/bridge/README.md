# Telegram 橋接

讓你用 Telegram 跟 lead 對話，並手動控制工時。

## 前置條件
- Mac 上已安裝並登入 Claude Code（終端機執行 `claude` 能正常使用）
- Python 3.10 以上
- （選用）`gh` 已登入，lead 才能開 issue

## 安裝
```bash
cd <repo>
python3 -m venv .venv
.venv/bin/pip install -r seed/bridge/requirements.txt
cp seed/bridge/.env.example seed/bridge/.env
# 編輯 .env，填入 bot token 與你的 Telegram user ID
.venv/bin/python seed/bridge/telegram_bridge.py
```

## 指令
| 指令 | 作用 |
|---|---|
| `/work` | 開工：lead 開始接訊息，Mac 保持喚醒 |
| `/pause` | 收工：目前這輪做完才停 |
| `/stop` | 立即停止：中止進行中的這輪 |
| `/status` | 狀態、session、上一輪花費 |
| `/new` | 開新 session（lead 從狀態檔恢復） |

收工時橋接服務本身仍在執行（很省資源），所以你隨時能從手機傳 `/work` 開工。

## 注意
- 只有 `.env` 裡指定的 user ID 能使用，其他人的訊息一律忽略
- MacBook 闔上螢幕時，`caffeinate` 擋不住睡眠，除非接著電源和外接螢幕
- 開機自動啟動：參考 `com.ironhead.lead-bridge.plist`
