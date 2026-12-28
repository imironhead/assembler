# Assembler

旅遊片段組裝器：把出遊拍的大量短片接成長片，加上字幕與章節。
定位不是通用剪輯軟體：只做剪接、排序、字幕、章節、無損輸出。

## 所有 agent 共用的規則
- 與 Ironhead 溝通用台灣繁體中文
- 程式碼註解用英文；註解若是在描述或引用內容，可用原文
- Git：所有 agent 可以 commit、push feature branch；只有 lead 可以開 PR 並 merge；任何 agent 不能直接 push master
- `STATUS.md`、`DECISIONS.md`、`ROADMAP.md` 由 lead 維護，其他角色不修改
- `seed/` 是可重複使用的種子（lead 角色、Telegram 橋接、協定），日後可能拆成獨立 repo；專案程式碼不要放進去
