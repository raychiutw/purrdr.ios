# ADR-0020:只接 herdr Pane,以 Agent hook 加結構化來源與手機核准

日期:2026-12-01
狀態:已決定，尚未實作。補充 ADR-0013。

## 背景

讀 TUI 畫面判斷核准與串流並不可靠。改由主機啟動 Agent 可以拿到結構化介面，但會失去使用者已在 herdr Pane 裡跑的那個 session，而接手既有 Pane 是 Purrdr 的定位(ADR-0013)。實測顯示 Claude Code 的 hook 可以在 Pane 內的互動 TUI 取得分批文字並回答權限請求，所以不必二選一。

## 決策

- 不由主機啟動 Agent，只接 Pane;Pane 來源永久保留，是沒有 hook 時的退路。
- 畫面只看能力，不看 Agent 種類。串流與對話紀錄去重，列的身分不變。
- 第一版的範圍:

  | Agent | 來源 |
  |---|---|
  | Claude Code | 完整:分批文字、手機核准、問題卡 |
  | Antigravity | 只通知、不攔截;回答走 Pane 按鍵。「在等核准」的判斷用真 TUI 驗過才開放 |
  | Codex | 維持現狀，等 herdr#4649(Purrdr 以 `--no-daemon` 啟動,與共用 app-server 不相容) |

- **手機核准**:等到有人回答為止，上限 24 小時或 Agent 允許的最大值;逾時退回看畫面送按鍵，**不自動放行**。手機與 TUI 先答先贏。每次核准綁請求識別碼;唯讀裝置不能核准。只提供允許一次、拒絕與 Claude 自己的選項。hook 出錯時立刻放手，讓 TUI 照常運作。
- hook 隨主機服務安裝、同一次同意，主機首頁可單獨關閉。只增刪自己的項目;設定被鎖就不裝;只對 herdr Pane 內的 session 生效;hook 程式就是主機服務的執行檔。

## 考慮過但不採用

- **主機啟動並擁有 Agent**(Agent SDK、`codex app-server`、`agy -p`):拿不到既有 Pane，且產品內執行 Claude Code 另有條款問題。
- **Antigravity 用 hook 攔截核准**:`PreToolUse` 每個工具都觸發，攔截會讓每個工具都等手機。

## Consequences

- 會寫入 Agent 的設定檔，適用既有的可還原寫入規則。
- ADR-0013 的 2026-11-23 更新(Antigravity 權限提示等 herdr 修正)仍有效，直到 hook 判斷驗證通過。
