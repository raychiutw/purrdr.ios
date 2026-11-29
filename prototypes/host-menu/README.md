# 主機 tab 選單階層重整(原型,用完即丟)

問題:「設定主機」與「編輯主機」兩條重複路徑、階層太多、常用項目沒排在上面。

開啟:直接雙擊 `index.html`(單檔、無相依)。上方切「現況 / 方案 A / B / C」,畫面可點進各層,左側顯示目前階數、樹狀圖(可點)、舊→新對照、優缺點。可切深色與 XXXL 字級,「顯示常用度」會疊上推論標籤(**依功能性質推論,沒有使用數據**)。
網址 hash 可直接帶狀態,例如 `#v=A&p=root>cfg>conn&dark=1&xxxl=1&u=1`。

- 現況:2026-11-29 讀碼盤點(HostsTab、HostOverviewView、HostSubPages、HostEditorView、HostServiceSection、HostThemeViews、CodexLauncherSection、UsageSectionView、PlanUsageView)。階數從主機 tab 首頁算起(首頁 = 第 1 階)。
- A 一個設定頁(推薦):設定與編輯整併成「主機設定」,常用留首頁,最深 3 階。
- B 攤平首頁:開關全放首頁,最深 2 階,首頁很長。
- C Agent 為中心:設定跟著 Agent 走,其餘收進「管理這台主機」,最深 3 階。

未決:主機服務更新說明要不要保留獨立頁;公開金鑰是否只在 SSH 顯示;範例主機的「移除範例主機」未畫入。
