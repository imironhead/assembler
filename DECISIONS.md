# 決策紀錄

格式：`[D-###] 決策內容`，註明由誰決定與日期。

## 已決定

- **[D-001]** 專案題目是旅遊片段組裝器（OpenShot 的替代方案），範圍限於剪接、排序、字幕、章節、無損輸出。（Ironhead，2026-12-27）
- **[D-002]** 開發方式：由 lead 指揮 agent 團隊，Ironhead 原則上不讀程式碼，以證據驗收。（Ironhead，2026-12-27）
- **[D-003]** repo 公開。（Ironhead，2026-12-27）
- **[D-004]** 先用單一 repo，種子放在 `seed/`，之後再評估是否拆開。（Ironhead，2026-12-27）
- **[D-005]** lead 跑在 Ironhead 的 Mac 上，工時由他透過 Telegram 手動開工與收工。（Ironhead，2026-12-27）
- **[D-006]** 與 lead 溝通的管道：Telegram 用來討論；Orca 或 GitHub 用來操作與留紀錄。（Ironhead，2026-12-27）

- **[D-007]** 平台：macOS only。（Ironhead，2026-12-27）
- **[D-008]** 技術選型：原生 Swift/SwiftUI。（Ironhead，2026-12-27）
- **[D-009]** 預覽時不顯示字幕，只看畫面，以換取流暢度。（Ironhead，2026-12-27）
- **[D-010]** 字幕由使用者手動輸入（無自動語音辨識）。（Ironhead，2026-12-27）
- **[D-011]** 輸出模式：(a) 無字幕時 lossless concat（快）；(b) 有字幕可選擇燒入畫面（re-encode）或匯出 SRT 檔。（Ironhead，2026-12-27）
- **[D-012]** UI 原則：字體大、功能單純，適合老花眼使用。（Ironhead，2026-12-27）

- **[D-013]** Git 流程採用 GitHub Flow：feature branch → PR → master，不開 dev branch。（Ironhead，2026-12-28）

- **[D-014]** 底層影片處理核心採用 FFmpeg（lossless concat、字幕燒入）。App 需 bundle FFmpeg binary，不走 App Store。（Ironhead，2026-12-28）

- **[D-015]** 同一源檔切多段為常用功能，M1 資料結構直接支援，不延後。（Ironhead，2026-12-28）

- **[D-016]** Worker 完成後自動在 GitHub issue 留言通知 lead，不靠輪詢。（Ironhead，2026-12-28）
- **[D-017]** 派工機制：`seed/dispatch/run-worker.sh <issue>` 建 worktree、套 worker 權限、背景執行 `claude -p`。（lead 自行決定，2026-12-28）

- **[D-018]** 主視窗 UX 重構：三欄改為「素材列表 + 連續預覽」兩欄，底部保留 timeline；片段編輯改為彈出視窗。（Ironhead，2026-12-28）
- **[D-019]** 插入流程：在 timeline 選插入位置（預設尾端）→ 彈出編輯視窗設 in/out → 確認後插入指定位置。點既有片段也會開相同視窗編輯。（Ironhead，2026-12-28）
- **[D-020]** 素材列表保留（方案 A）：先 import 一批影片，之後任意重複取用，不用每次重開檔案。（Ironhead，2026-12-28）
- **[D-021]** title card（ImageCard）與相鄰影片之間需有淡出淡入過渡效果，fade-in 與 fade-out 時長 per-card 設定，預設各 0.5 秒。未來可考慮批次修改所有 image card 的時長。（Ironhead，2026-12-28）
- **[D-022]** UX 重構排在 M2 第一張票，先做好 layout 再疊 image card 功能。（lead 自行決定，2026-12-28）

- **[D-023]** ImageCard 的 fade-in/fade-out 採用 cross-fade（與相鄰影片重疊），遵循標準剪輯軟體邏輯：transition 時間從相鄰 clip 借用（clip 被截短），而非額外加長。輸出時只有 transition 區段需 re-encode，其餘維持 lossless。（Ironhead，2026-12-29）

## 待決定

（無）
