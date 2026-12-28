# Bridge v2

讓你用 Telegram 跟 lead 對話、控制工時，並把 worker 和 CI 的結果自動交給 lead。

## 架構

```
你的訊息 ─┐
worker 結束 ─┼─→ 事件佇列 ─（一次一件，你的訊息優先）─→ lead ─→ 需要時通知你
CI 結果  ─┤
定時巡檢 ─┘
```

| 檔案 | 作用 |
|---|---|
| `telegram_bridge.py` | 主程式：Telegram 指令、事件分派 |
| `events.py` | 事件佇列 |
| `lead.py` | 呼叫 lead（Claude Code headless） |
| `watchers.py` | 監看 worker、CI、定時巡檢、保持 Mac 喚醒 |
| `workers.py` | 讀取與停止 worker |
| `state.py` | bridge 狀態（存在 `.runtime/bridge/`） |
| `config.py` | 讀取 `.env` |

派工腳本在 `seed/dispatch/`，說明見下方。

## 前置條件
- Mac 上已安裝並登入 Claude Code
- Python 3.9 以上
- `gh` 已安裝（不用登入，用 `.env` 裡的 `GH_TOKEN`）

## 安裝
```bash
cd <repo>
python3 -m venv .venv
.venv/bin/pip install -r seed/bridge/requirements.txt
cp seed/bridge/.env.example seed/bridge/.env   # 填入 token 與 user ID
chmod +x seed/dispatch/run-worker.sh
.venv/bin/python seed/bridge/telegram_bridge.py
```

## 指令
| 指令 | 作用 |
|---|---|
| `/work` | 開工：lead 接訊息、處理事件，Mac 保持喚醒 |
| `/pause` | 收工：不接新工作；lead 這輪和 worker 做完才停，期間的事件留到下次開工 |
| `/stop` | 立即停止：中止 lead 這輪，並停止所有 worker |
| `/status` | 狀態、佇列、執行中的 worker、上一輪花費 |
| `/new` | 開新 session（lead 從狀態檔恢復） |

## 通知
lead 處理系統事件後，回覆以 `[靜默]` 開頭的不會傳給你，只寫進日誌。
其他回覆會以 `🔔 [事件類型]` 開頭傳到 Telegram。

## 派工（`seed/dispatch/`）

lead 只能執行 `./seed/dispatch/run-worker.sh <issue> [--continue]`。腳本強制：
- 只接受 open、且作者是 `SEED_TRUSTED_AUTHOR` 的 issue
- 每個 worker 有自己的 branch 和 worktree（`.worktrees/issue-<n>`）
- worker 的環境變數只保留最少的幾個，**沒有 `GH_TOKEN`**
- worker 權限來自 `worker-settings.json`
- 同時最多 `MAX_WORKERS` 個，收工時不能派工
- 結果由腳本寫到 `.runtime/workers/issue-<n>/`（`status.json`、`report.md`、`worker.log`），worker 當掉或逾時也會留下紀錄
- 列出 worker 動到的檔案，對照 `protected-paths.txt` 標出違規

## 注意
- 只有 `.env` 指定的 user ID 能使用，其他人一律忽略
- MacBook 闔上螢幕時 `caffeinate` 擋不住睡眠，除非接著電源和外接螢幕
- 開機自動啟動：參考 `com.ironhead.lead-bridge.plist`
