# 狀態

**階段**：M3 完成，待驗收
**更新**：2026-12-29

## 已完成（Phase 0）
- repo 建立（public）
- Telegram 橋接與 lead 角色檔就位
- 產品規格（SPEC.md）與路線圖（ROADMAP.md）確認
- 技術選型：Swift/SwiftUI + FFmpeg
- 派工系統：issue 範本、worker 角色檔、labels
- 測試素材產生腳本（tools/gen_test_assets.sh）

## 已完成（M1）
- #6 Xcode 專案骨架 ✓
- #7 核心資料模型 ✓
- #8 匯入影片檔 ✓
- #9 Clip editor（in/out 點）✓
- #10 Timeline 拖拉排序 ✓
- #11 連續預覽播放 ✓

## 已完成（M2）
- #25 UX 重構（主視窗兩欄 + 彈出編輯視窗 + 插入點）✓
- #26 圖片卡（import jpg/png、插入 timeline、fade-in/out、預覽）✓

## 已完成（M3）
- #34 FFmpeg 整合 + lossless concat + 匯出 UI ✓
- #35 混合 timeline 輸出（圖片卡 re-encode + 影片 lossless）✓

## 進行中
- 無

## 下一步
- Ironhead 驗收 M3（需先執行 tools/setup_ffmpeg.sh 取得 binary）
- 通過後開始 M4（字幕）

## 卡住
- 無
