# 設定功能動線盤點與稽核(sitemap、返回動線、重複與錯誤)

日期:2026-12-08 · 範圍:`src/PurrdrFeatures`、`src/PurrdrAgentFeatures` 的設定 tab 與相關入口 · 方式:唯讀,以程式碼為一手來源(AGENTS.md、DESIGN.md、GLOSSARY.md 只當對照;不一致處列為文件問題)。

第二輪更新:已讀取 Apple 官方 HIG 與 SwiftUI 文件(第 9 節),每項建議附 HIG 依據與取捨、並整併為 7 個工作包(第 10 節);全部問題已重新核實(狀態欄)。

互動版(可依類別/嚴重度/狀態篩選,含工作包與 HIG 分頁):[`settings-flow-audit.html`](settings-flow-audit.html)。

## 1. 摘要

共 **33** 項:錯誤的動線 10、重複的功能 11、不對的功能 8、文件過時 4。嚴重度:高 0、中 13、低 20。待驗證 2 項。第二輪(2026-12-08)依 Apple HIG 與 SwiftUI 官方文件重寫建議並重新核實,狀態:已核實 29、已更正 2、待驗證 2、撤回 0。

沒有「高」:所有問題都不會造成資料遺失或閃退,多半是返回目標不對、同一概念多處散落、文案過時。最值得先修的是中度的 F1、F2、F3、F4(落點錯誤)與 W1、W3、D4(用量顯示)。

| 類別 | 高 | 中 | 低 | 小計 |
|---|---|---|---|---|
| 錯誤的動線 | 0 | 4 | 6 | 10 |
| 重複的功能 | 0 | 6 | 5 | 11 |
| 不對的功能 | 0 | 3 | 5 | 8 |
| 文件過時 | 0 | 0 | 4 | 4 |

### 對使用者原話的對應

- 「回上一頁也有錯誤」→ F1(儲存後回根頁)、F2(推播落在編輯器)、F3(通知裝置捷徑返回錯層)、F4、F5、F6。
- 「agent 設定重複」→ D5、W2、D11:啟用、整合、Hook 是三件事,安裝介面 5 個入口 3 個元件,啟用開關在第 4 層。
- 「資料顯示也散落」→ 第 6 節矩陣、D4、D7、D8、D10、D6。
- 「聊天輸入有餘額顯示方式」→ 第 7 節:輸入列內沒有餘額元件;指的是「用量顯示:已用/剩餘」放在設定 > 聊天與輸入(W3),另外聊天列表 Context 小環不跟這個設定(W1)。

## 2. 驗證方式與限制

- 一手來源:本 repo 原始碼、測試、ADR-0025、DESIGN.md、GLOSSARY.md。每項附 `檔案:行號`(行號為本分支 `docs/settings-flow-audit` 建立時的版本)。
- 沒有跑 UI 測試、xcodebuild(本機沒有 iOS 平台)。已嘗試在 macOS 跑 `swift test --filter SettingsRouteTests|SettingsFlowTests`,在沙箱內停在 SwiftPM 套件解析階段(第一次因另一個 SwiftPM 實例佔用 .build 而等待,第二次未產出結果),**沒有取得測試結果**;所有「返回目標」皆由程式碼讀取與 `NavigationStack` 路徑推演,未在模擬器操作。
- 已讀過的現有測試:`SettingsRouteTests`、`SettingsFlowTests`、`TopNavigationModelTests` 的 hostPage 案例、`HostsUITests` 與 `HostMenuUITests` 的返回步驟(結論見 F1、F2、F6)。
- 待驗證項目:F8、F10(各項說明如何驗證)。
- AGENTS.md 的描述可能過時,以程式碼為準;不一致列入 X 類。

## 3. Sitemap

四個 tab:聊天、檔案、流量、設定(`TopLevelTab`,TopNavigationModel.swift:411-420;TabView 於 TopNavigationView.swift:289-322)。圖例:藍=tab、灰=頁、橙=sheet;標 ⚠ 的節點附問題編號。互動版 HTML 內有 SVG 圖。

```mermaid
graph LR
  n0[["聊天 tab"]]
  n1["聊天列表(Spaces)"]
  n2["對話(隱藏 tab bar)"]
  n3("聊天面板:用量與 Context ⚠F5")
  n4("「⋯」選單各 sheet")
  n5["Pane 終端機 / Git 變更 / 版面圖 / Subagent"]
  n6["新增聊天(push)"]
  n7["版面圖"]
  n8[["檔案 tab"]]
  n9["檔案瀏覽(逐層資料夾)"]
  n10[["流量 tab"]]
  n11["流量摘要"]
  n12("期間/分類 sheet")
  n13[["設定 tab"]]
  n14["帳號(account) ⚠F4"]
  n15["Purrdr Plus ⚠D2"]
  n16["通知裝置 ⚠D1 F3"]
  n17["登入方式 / 已登入裝置"]
  n18["登入/加入流程"]
  n19["主機詳細頁(host) ⚠F2 F8"]
  n20["連線設定 ⚠F1 F2"]
  n21["通知(子頁) ⚠F6 D8"]
  n22["Agent 列表 ⚠W2"]
  n23["Agent 詳細(啟用/整合/Hook) ⚠D5 D11"]
  n24["主機服務 ⚠D10"]
  n25["已配對裝置 ⚠D6"]
  n26["怎麼更新 / 安裝或更新 ⚠F6 F8"]
  n27["名稱 / 外觀 / 進階 ⚠D3"]
  n28["登入 Shell(隱藏 tab bar)"]
  n29["分享 / 配對引導 ⚠F1"]
  n30["新增主機引導(多頁) ⚠F10"]
  n31["匯入引導 / 匯入失敗 ⚠F10"]
  n32["所有主機用量 ⚠F5 W6"]
  n33["一般:通知(逐台) ⚠F3 D3"]
  n34["→ 主機通知子頁(同上) ⚠F6"]
  n35["一般:外觀(App) ⚠D3"]
  n36["一般:聊天與輸入(含用量顯示) ⚠W3 D4"]
  n37["一般:App 鎖 / Demo 模式"]
  n38["支援 ⚠D3"]
  n39["關於 > 第三方授權"]
  n40[["全域 sheet / 疊層"]]
  n41("Plus 付費牆 sheet(purrdr://plus) ⚠D2")
  n42("歡迎頁 sheet")
  n43("Demo 退出膠囊與確認")
  n44("合併主機確認 alert")
  n0 --> n1
  n1 --> n2
  n2 --> n3
  n2 --> n4
  n2 --> n5
  n1 --> n6
  n1 --> n7
  n8 --> n9
  n10 --> n11
  n11 --> n12
  n13 --> n14
  n14 --> n15
  n14 --> n16
  n14 --> n17
  n14 --> n18
  n13 --> n19
  n19 --> n20
  n19 --> n21
  n19 --> n22
  n22 --> n23
  n19 --> n24
  n24 --> n25
  n24 --> n26
  n19 --> n27
  n19 --> n28
  n19 --> n29
  n13 --> n30
  n13 --> n31
  n13 --> n32
  n13 --> n33
  n33 --> n34
  n13 --> n35
  n13 --> n36
  n13 --> n37
  n13 --> n38
  n13 --> n39
  n40 --> n41
  n40 --> n42
  n40 --> n43
  n40 --> n44
```

### 設定 tab 樹(以 `SettingsRoute` 為準)

```
聊天 tab
  - 聊天列表(Spaces)
    - 對話(隱藏 tab bar)
      - 聊天面板:用量與 Context   ⚠F5
      - 「⋯」選單各 sheet
      - Pane 終端機 / Git 變更 / 版面圖 / Subagent
    - 新增聊天(push)
    - 版面圖
檔案 tab
  - 檔案瀏覽(逐層資料夾)
流量 tab
  - 流量摘要
    - 期間/分類 sheet
設定 tab
  - 帳號(account)   ⚠F4
    - Purrdr Plus   ⚠D2
    - 通知裝置   ⚠D1 F3
    - 登入方式 / 已登入裝置
    - 登入/加入流程
  - 主機詳細頁(host)   ⚠F2 F8
    - 連線設定   ⚠F1 F2
    - 通知(子頁)   ⚠F6 D8
    - Agent 列表   ⚠W2
      - Agent 詳細(啟用/整合/Hook)   ⚠D5 D11
    - 主機服務   ⚠D10
      - 已配對裝置   ⚠D6
      - 怎麼更新 / 安裝或更新   ⚠F6 F8
    - 名稱 / 外觀 / 進階   ⚠D3
    - 登入 Shell(隱藏 tab bar)
    - 分享 / 配對引導   ⚠F1
  - 新增主機引導(多頁)   ⚠F10
  - 匯入引導 / 匯入失敗   ⚠F10
  - 所有主機用量   ⚠F5 W6
  - 一般:通知(逐台)   ⚠F3 D3
    - → 主機通知子頁(同上)   ⚠F6
  - 一般:外觀(App)   ⚠D3
  - 一般:聊天與輸入(含用量顯示)   ⚠W3 D4
  - 一般:App 鎖 / Demo 模式
  - 支援   ⚠D3
  - 關於 > 第三方授權
全域 sheet / 疊層
  - Plus 付費牆 sheet(purrdr://plus)   ⚠D2
  - 歡迎頁 sheet
  - Demo 退出膠囊與確認
  - 合併主機確認 alert
```

## 4. 返回動線

設定 tab 是單一 `NavigationStack(path: $flow.path)`(SettingsTab.swift:44)。**返回鍵實際行為由 path 決定**;`SettingsRoute.parent` 只被測試使用(F6)。tab bar 只在登入 Shell 隱藏(SettingsRoute.swift:208),符合 ADR-0025。

### 4.1 逐路由

| 路由 | 進入點 | 宣告 parent | 實際返回 | 判定 | 備註 |
|---|---|---|---|---|---|
| host(sel) | 根頁主機列(NavigationLink);purrdr://settings/host/<id>(path=[host]) | 根頁 | 根頁 | 一致 | 推播 offline/recovered 本應到此(F2) |
| addHost | 根頁「＋」與「Add Host」列;pendingAddHost(聊天/檔案空狀態、歡迎頁) | 根頁 | 根頁;完成→根頁 | 一致 | 跨 tab 來源不回(F5) |
| importGuide / importFailed | purrdr://host?d=… 與 purrdr://pair?…(path=[…]) | 根頁 | 根頁 | 一致 | 進入時覆蓋整個堆疊(F10) |
| pairGuide(id) | 主機頁「輸入配對碼」;通知子頁 append;openPairing([host, pairGuide]) | host | 主機頁(或通知子頁);完成→根頁 | 錯誤 | 宣告父=host 與通知子頁來源不符;完成後 finish→根頁(F1、F6) |
| connectionSettings(id) | 主機頁「Connection Settings」;「Check Host」;推播 hostEditor/hostPage | host | 主機頁;儲存→根頁 | 錯誤 | F1、F2 |
| share(id) | 主機頁 Tools >「Share…」 | host | 主機頁 | 一致 |  |
| loginShell(sel) | 主機頁 Tools >「Login Shell」 | host | 主機頁 | 一致 | 唯一隱藏 tab bar 的設定路由(SettingsRoute.swift:208) |
| hostServiceUpdate(id) | 主機服務子頁「How to Update」;主機頁自動詢問 | host | 主機服務子頁(或主機頁,視來源) | 有疑慮 | 宣告父=host 與手動來源不符(F6);自動詢問見 F8 |
| hostServiceInstall(id) | 主機服務子頁「Install or Update」;自動詢問 | host | 同上 | 有疑慮 | 同上 |
| allUsage | 根頁「Usage on All Hosts」;用量推播;聊天面板按鈕 | 根頁 | 根頁 | 有疑慮 | 跨 tab 來源不回(F5) |
| account | 根頁帳號卡;每日上限推播(path=[account]);requestSignIn append | 根頁 | 根頁;requestSignIn 來源→登入後回原頁 | 一致 | F4 落點問題 |
| plus | 帳號頁 Plus 卡、主機同步「Needs Plus」(append) | account | 帳號頁 | 一致 | 另有 sheet 版本(D2) |
| pushDevices | 帳號頁列;一般>通知捷徑(path=[account, pushDevices]) | account | 帳號頁(捷徑來源本應回通知頁) | 錯誤 | F3、D1 |
| signInMethods / signInDevices | 帳號頁列 | account | 帳號頁 | 一致 |  |
| accountEntry(page) | 帳號頁(未登入)選擇頁;由 AccountEntryFlow 驅動 | account | 帳號頁(第 2 步起不可返回,拉回流程狀態) | 一致 | SettingsFlowTests 涵蓋 |
| notifications(sel) | 主機頁「Notifications」;一般>通知逐台 | host | 主機頁,或一般>通知 | 有疑慮 | F6;兩個來源 |
| agents(sel) | 主機頁「Agent」 | host | 主機頁 | 一致 |  |
| agent(sel, id) | Agent 列表列 | agents | Agent 列表 | 一致 | 第 4 層 |
| hostService(id) | 主機頁「Host Service」 | host | 主機頁 | 一致 |  |
| pairedDevices(id) | 主機服務子頁「Paired Devices」 | hostService | 主機服務子頁 | 一致 | SettingsRouteTests 涵蓋 |
| hostName(id) | 主機頁「Name」 | host | 主機頁(return 儲存→removeLast;離開時再存) | 一致 | 與連線設定行為不同(F1) |
| appearance(id) / advanced(id) | 主機頁「Appearance」「Advanced」 | host | 主機頁 | 一致 |  |
| generalNotifications / generalAppearance / chatAndInput / appLock / demoMode / support / about | 根頁「一般」「支援」「關於」 | 根頁 | 根頁 | 一致 | about 內第三方授權為 NavigationLink(GeneralSettingsPages.swift:250) |

### 4.2 深層連結、推播與程式觸發

| 入口 | 來源 | 落點 | 返回到 | 判定 | 問題 |
|---|---|---|---|---|---|
| purrdr://settings | TopNavigationModel.swift:349-357 | 只切到設定 tab,堆疊不變 | 保留原頁 | 有疑慮 | F7 |
| purrdr://settings/host/<id> | TopNavigationModel.swift:352-355;SettingsTab.swift:371-376 | path=[host] | 根頁 | 一致 |  |
| purrdr://plus | TopNavigationModel.swift:362-365 | Plus 付費牆 sheet(不在設定堆疊) | 關閉 sheet | 有疑慮 | D2 |
| purrdr://host?d=… / purrdr://pair?… | TopNavigationModel.swift:387-392;SettingsTab.swift:340-344 | path=[importGuide \| importFailed] | 根頁 | 有疑慮 | F10 |
| purrdr://chats、小工具、Live Activity | TopNavigationModel.swift:358-361;TopNavigationView.swift:121-128 | 切到聊天 tab / 開聊天 | — | 一致 |  |
| 推播:Agent 需要你/完成 | HostsModel.swift:1034-1037;TopNavigationModel.swift:290-292 | 聊天 tab 開聊天 | 返回到聊天列表 | 一致 |  |
| 推播:host_offline / host_recovered(.hostPage) | HostsModel.swift:1030;TopNavigationModel.swift:295 | path=[host, connectionSettings] | 主機頁 | 錯誤 | F2 |
| 推播:host_service*(.hostEditor) | HostsModel.swift:1031;TopNavigationModel.swift:293 | path=[host, connectionSettings] | 主機頁 | 錯誤 | F2(應落在主機服務子頁) |
| 推播:daily_limit_reached(.accountNotifications) | HostsModel.swift:1013;TopNavigationModel.swift:294 | path=[account] | 根頁 | 錯誤 | F4 |
| 推播:usage_alert(.allUsage) | HostsModel.swift:1016-1023;TopNavigationModel.swift:296 | path=[allUsage] | 根頁(不回聊天) | 有疑慮 | F5 |
| 推播:test | HostsModel.swift:1011 | 只開 app(不換 tab) | — | 一致 |  |
| SettingsFlow.openPairing(新增主機引導最後一頁) | SettingsRoute.swift:244-246 | path=[host, pairGuide] | 主機頁 | 一致 | 完成後見 F1 |
| SettingsFlow.requestSignIn(主機通知「Sign In」) | SettingsRoute.swift:264-276 | append(.account),登入完成 prefix(depth) 回原頁 | 原頁 | 一致 | SettingsFlowTests.swift:110-166 涵蓋 |
| 一般>通知>「通知裝置」 | GeneralSettingsPages.swift:45;SettingsRoute.swift:259-261 | path=[account, pushDevices] | 帳號頁 | 錯誤 | F3 |
| Option-Command-, | TopNavigationModel.swift:321-324 | 切設定 tab | 保留原頁 | 有疑慮 | F7 |

### 4.3 現有測試覆蓋

- 已守住:路徑替換類入口的落點(`SettingsFlowTests`:openEditor、openPairing、openAccount、requestSignIn/signInFinished、plusActivated);路由的 parent 宣告與 tab bar 隱藏(`SettingsRouteTests`);推播事件對應的 `PushDestination`(`PushRouteEventTests`)。
- **沒守住**:(a) 連線設定/配對「儲存」後的落點(F1;UI 測試沒人按 `hostEditor.save`);(b) 通知裝置捷徑的返回(F3);(c) `.hostPage` 的真實落點(F2,測試名稱與斷言相反);(d) 跨 tab 入口返回(F5);(e) 自動更新詢問在更深頁時的行為(F8)。

## 5. Agent 設定比較

| 位置 | 元件 | 控制什麼 | 資料來源 | 重複/矛盾 |
|---|---|---|---|---|
| 設定 > 主機 > Agent(列表頁) | HostAgentsRow / HostAgentsPage(HostAgentPages.swift:20-37、:61-99) | 檢視:各 Agent On/Off、頁尾說明 | HostConfiguration.enabledAgents(HostRoster.swift:87-97) | 列只顯示 On/Off,不能切;無整合徽章 |
| 設定 > 主機 > Agent > <Agent> | HostAgentDetailPage(HostAgentPages.swift:102-152) | 啟用開關、偵測結果、整合列、Claude Code Hook | enabledAgents;AgentIntegrationModel;ClaudeHooksSettingsModel | 第 4 層才能切啟用;整合列只在「啟用+偵測到+非 fine/unknown」出現(:128-130) |
| 新增主機引導 Step.agentIntegration | AddHostGuideView.swift:335-357 | 列出「已啟用且需安裝」的 Agent,一鍵安裝/之後再說 | 同一個 AgentIntegrationModel;啟用由偵測預設(HostAgentSettings.initial) | 引導內沒有「選擇啟用哪些 Agent」的步驟 |
| 聊天 .needsIntegration | ConversationView.swift:458-467 AgentIntegrationCard | 卡片:安裝、失敗再試、手動指令 | 同上 | 第三種外觀,文案不同 |
| 提問卡 / 核准卡 | AgentRequestCardViews.swift:137;AgentIntegrationViews.swift:249-265 | 同一張卡(context=.terminalAnswer) | 同上 | #949 新增入口 |
| 新增聊天 | NewChatModel.swift:226、:442-487;HostMember+Screens.swift:95 | Agent 選單只列啟用者;啟動前整合未就緒則阻擋並提示 | enabledAgents + AgentIntegrationModel | 啟用與整合各擋一次 |
| 設定 > 主機 > 用量區 Agent 選擇 | HostUsageSection.swift:39-48(usage.agent 勾選列) | 選擇看哪個 Agent 的用量(非設定,資料來自啟用清單) | PlanUsageModel.agents ← enabledAgents(HostsModel.swift:367) | 外觀與設定列相同(inline 勾選),易被誤認為「啟用」開關 |
| 設定 > 主機 > 用量區「Turn On Usage Display」 | HostUsageSection.swift:98-111 | 每個 Agent 允許修改主機以讀用量 | UsageSectionModel 同意狀態 | D4:名稱與 一般>聊天與輸入>用量顯示 相撞 |
| 設定 > 一般 | GeneralSettingsPages.swift | 沒有任何 Agent 設定(正確) | — | — |

結論:資料來源其實只有兩個——`enabledAgents`(本機設定,不同步)與每台主機一份的 `AgentIntegrationModel`——沒有互相矛盾的真相;重複的是**呈現**:同一個整合狀態有三種外觀、五個入口,啟用開關在最深一層。見 D5、W2、D11。

## 6. 資料散落矩陣

| 資料 | 出現位置(元件、檔案) | 觀察 |
|---|---|---|
| 方案用量(額度) | 設定 > 主機詳細頁「Plan Usage」:HostUsageSection + UsageRingCard(HostUsageSection.swift:35-75)<br>設定根頁 > Usage on All Hosts:CrossHostUsageView(同帳號合併,有 email 開關;CrossHostUsageView.swift:20-110)<br>聊天面板「Plan Usage · 主機」:UsageContentView + UsageRingCard(ConversationUsageViews.swift:61-160)<br>聊天頂列用量環:UsageRingButton + UsageSummary(只取最高一項;UsageSummary.swift)<br>設定 > 一般 > 聊天與輸入「Usage Display」(已用/剩餘;GeneralSettingsPages.swift:153-165) | 圓環卡三處共用元件;頂列環另算「最需注意一項」,週期名稱不同(Weekly vs Weekly Limit)。偏好放在聊天與輸入。聊天列表 Context 小環不跟設定(W1)。 |
| Context(上下文) | 聊天列表每列 ContextMeter(永遠已用 %;AgentProgressViews.swift:18)<br>聊天面板「This Chat」Context 卡(跟 Display;含 tokens)<br>頂列環(Context 是候選之一) | 同一個數字三種呈現,只有列表不跟「已用/剩餘」(W1)。 |
| 每日推播上限 | 主機通知子頁每台一列 PushUsageRow(「Today N of M」+ 歸零時間;HostHomeSections.swift:60)<br>每日上限推播 → 帳號頁(無此資訊;F4) | 帳號層級資料掛在每台主機頁(D8),格式與其他用量不同。 |
| 網路流量 | 流量 tab(DataUsageView:本次/今日/期間/分類)<br>聊天上傳影片的行動數據警告(ComposerView.swift:111) | 概念獨立,但英文文案用 data usage(W8)。 |
| 主機狀態與版本 | 設定根頁主機列:圓點+狀態標題(SettingsHostRow,SettingsTab.swift:551-569)<br>主機詳細頁狀態列:標題+副標(連線方式、位址、herdr 版本;HostOverviewView.swift:240-335、:372-391)<br>連線設定列右側:連線方式(HostHomeSections.swift:192-195)<br>聊天 offline「Reconnecting…」橫幅、錯誤文案(HostErrorText) | herdr 版本只在詳細頁副標;文案裡仍指「Hosts」(W4)。 |
| 主機服務版本與更新 | 主機頁「Host Service」列右側版本(HostSubpages.swift:13-21)<br>主機服務子頁:版本、自動更新、怎麼更新、安裝(HostSubpages.swift:26-91)<br>更新說明頁 HostServiceUpdateView / 安裝頁 HostServiceInstallScreen<br>通知子頁更新列(HostPushSection.swift:266)<br>用量區、聊天面板、新增聊天資料夾、Send When Done 各自的「需要更新」說明(D7)<br>自動詢問(HostOverviewView.swift:84-90) | 至少 8 種文案、5 個入口,狀態列沒有「有新版」徽章(D10)。 |
| 通知 | 設定 > 一般 > 通知:各主機 On/Off 清單+通知裝置捷徑(GeneralSettingsPages.swift:19-63)<br>主機頁「Notifications」列 → 子頁:開關、種類、測試、今日上限、其他裝置數(HostAgentPages.swift:6-58、HostHomeSections.swift:34-174)<br>帳號 > Notification Devices(清單、改名、遠端關閉)<br>Plus 頁功能列「Notifications:Off / N hosts」「Notification Devices:N devices」(PlusFeatures.swift:44-58)<br>新增主機引導最後一頁 HostPushRow(AddHostGuideView.swift:690) | 開關只有一處(主機通知子頁),但狀態被 4 處重述;裝置管理三個入口(D1)。 |
| 裝置清單 | 主機服務 > Paired Devices(撤銷別支裝置)<br>帳號 > Notification Devices<br>帳號 > Signed-In Devices<br>主機通知頁「Other devices here: N」 | 四種名稱相近(D6)。 |
| 帳號與 Plus | 設定根頁帳號卡(名稱、Purrdr Plus · Active / Member)<br>帳號頁 Plus 卡與 Host Sync 區<br>設定內 Plus 頁(.plus 路由)與 purrdr://plus sheet(兩套,D2)<br>主機通知頁/一般通知「Sign-In Required」 | 狀態來源同一個(AccountState),呈現位置多。 |

## 7. 餘額/用量顯示盤點

| 位置 | 檔案 | 呈現方式 | 問題 |
|---|---|---|---|
| 設定 > 一般 > 聊天與輸入 > Usage Display | GeneralSettingsPages.swift:153-165 | 全域偏好 Used/Remaining(存 PlanUsageModel.Display.storageKey;預設已用,PlanUsageModel.swift:193-195) | 詞彙「用量顯示」與主機頁「開啟用量顯示」相撞(D4);放在輸入頁不直覺(W3) |
| 聊天頂列用量環 UsageRingButton | ConversationUsageViews.swift:8-56;UsageSummary.swift | 環填滿=顯示的百分比;顏色依已用;只顯示最高一項;VoiceOver「Usage: Weekly Limit 7% left」 | remaining 模式下環越空越紅(方向與顏色相反,建議在說明/VoiceOver 補強);週期名稱與圓環卡不同(D9) |
| 聊天面板 UsageContentView | ConversationUsageViews.swift:61-160 | This Chat Context 卡(tokens)+ Plan Usage 圓環卡 + Updated 時間 + 所有主機用量入口 | 無 context 資料時有兩種不同說明字串(tokens used / hasn’t reported);DESIGN 面板標題寫「Usage & Context」 |
| 主機詳細頁 Plan Usage | HostUsageSection.swift | 圓環卡 + Agent 勾選列 + 用量選項 | 下拉才查詢,文案「Uses data, not tokens」 |
| 所有主機用量 | CrossHostUsageView.swift | 同帳號合併的圓環卡 + email 遮罩開關 | 空狀態沒有指引(W6) |
| 聊天列表 ContextMeter | AgentProgressViews.swift:18-42 | 小環+已用 %,不跟設定 | W1 |
| 今日推播上限 PushUsageRow | HostHomeSections.swift:60;HostPushSection.swift:341 | 「Today N of M」+「Resets at …」,達上限橙字 | 第三種格式;每台主機重複(D8) |
| 模型/effort 說明 | ModelCapsule.swift:268、:348-349 | 「uses your quota faster」「3.5× or more usage」 | 詞彙 quota/usage(W7) |
| 聊天輸入列 ComposerView | ComposerView.swift | 沒有任何餘額/額度元件(只有送出前的行動數據警告 :111) | 結論:使用者說的「聊天輸入的餘額顯示方式」對應的是設定 W3,不是輸入列內元件 |

與 GLOSSARY「用量圓環卡」對照:圓環卡(主機頁、面板、所有主機用量)規範一致且共用元件;**不符之處**是 (1) 聊天列表 ContextMeter 不依設定(W1);(2) 頂列環與圓環卡的週期名稱不同(D9);(3) 今日推播上限是另一種格式且重複(D8);(4) 文件寫「7 天」程式寫 Weekly(X4)。

## 8. 問題清單

### 錯誤的動線(10)

#### F1 [中] 儲存連線設定、完成配對後一律清空路徑回「設定根頁」,不是回主機詳細頁

- **證據**:src/PurrdrFeatures/SettingsTab.swift:39-41(finish 設 path=[]);:147、:153、:163(新增/匯入/配對引導完成);:176、:178(連線設定儲存、改圖示)。對照 :265(名稱頁 close=removeLast,回主機頁)。UI 測試只檢查有「儲存」鈕,沒人按它(tests/PurrdrUITests/HostsUITests.swift:163、HostMenuUITests.swift:197)。
- **重現/推演**:設定 > 某台主機 > 連線設定 > 改位址 > 右上「儲存」。預期:回到該主機詳細頁(上一層)。實際:路徑被清空,落在設定根頁;同一台主機的「名稱」頁儲存卻回主機頁,行為不一致。配對引導(主機頁「輸入配對碼」)完成後同樣落在根頁。
- **狀態**:已核實。讀 SettingsTab.swift:39-41 finish()=path=[];:147、:153、:163、:176、:178 皆呼叫它;對照 :265 名稱頁 close=removeLast。純程式推演即可證明落點,UI 測試仍沒人按 hostEditor.save。
- **原建議(第一輪)**:finish() 改成「退回到引導/編輯頁的父層」(path 移除到主機詳細頁為止),只有新增主機引導(來自根頁)才回根頁;補一條 SettingsFlow 單元測試與一條 UI 測試,按下儲存後斷言落點。
- **建議(依 HIG)**:儲存/完成後退回「引導或編輯頁的上一層」:從主機詳細頁進入的連線設定/配對,儲存後回該主機詳細頁;只有從設定根頁開的新增主機引導才回根頁。實作是 path.removeLast(到主機頁為止),不要整條清空。
- **HIG 依據**:Toolbars、SwiftUI NavigationStack(開發者文件)(見第 9 節)
- **取捨**:優點:與名稱頁一致、符合 Back「retrace their steps」。代價:finish() 需知道進入深度,要在 SettingsFlow 記入口或以 path 內容判斷(path 的最後一個 .host 之前截斷)。
- **工作包**:P1

#### F2 [中] 推播「主機離線/已恢復」(.hostPage) 與「主機服務」通知都落在連線設定編輯器,不是主機詳細頁或主機服務頁

- **證據**:src/PurrdrFeatures/TopNavigationModel.swift:293-295(.hostEditor 與 .hostPage 都呼叫 openHostEditor);SettingsRoute.swift:239-241(openEditor: path=[host, connectionSettings]);HostsModel.swift:1030、:1363-1367(註解寫「開那台主機的主機頁」);tests/PurrdrFeaturesTests/TopNavigationModelTests.swift:285-293 名稱寫「開那台主機的頁面」卻斷言 pendingHostEditor == id,等於把錯誤行為固化。已有正確的路徑 pendingSettingsHost(TopNavigationModel.swift:352-355、SettingsTab.swift:371-376)沒被使用。
- **重現/推演**:收到「主機恢復連線」推播,點它。預期:設定 > 該主機詳細頁(看狀態)。實際:開到「連線設定」表單(連線方式、位址、配對碼、測試連線)。「host_service」開頭的通知(新版主機服務)同樣落在連線設定,而版本與更新在「主機服務」子頁。
- **狀態**:已核實。TopNavigationModel.swift:293-295 兩者都 openHostEditor;SettingsRoute.swift:239-241 path=[host, connectionSettings];TopNavigationModelTests.swift:285-293 的測試名「開那台主機的頁面」斷言卻是 pendingHostEditor(測試與敘述相反);PushRouteEventTests.swift:62 只驗到 PushDestination。
- **原建議(第一輪)**:.hostPage 改走 pendingSettingsHost;host_service 事件新增落點到 .hostService(id) 子頁(path=[host, hostService]);修正測試斷言與 PushDestination 註解。
- **建議(依 HIG)**:「主機離線/已恢復」落到主機詳細頁(狀態在那裡),host_service 通知落到「主機服務」子頁(path=[host, hostService]);連線設定編輯器只留給「改連線」的明確入口。
- **HIG 依據**:SwiftUI NavigationStack(開發者文件)、Toolbars(見第 9 節)
- **取捨**:優點:使用者看到推播講的事;Back 回到設定根頁。代價:需新增 host_service 落點與測試;與 AGENTS 對 .hostEditor 的註解要同步。
- **工作包**:P2

#### F3 [中] 一般設定 > 通知 >「通知裝置」捷徑重置整個路徑,返回去帳號頁而不是通知頁

- **證據**:src/PurrdrFeatures/GeneralSettingsPages.swift:45(flow.openPushDevices());SettingsRoute.swift:259-261(path=[.account, .pushDevices]);守門測試 SettingsRouteTests.swift:188-194 只要求 pushDevices 是葉子。
- **重現/推演**:設定 > 通知 > 點「Notification Devices」。預期:推入通知裝置頁,返回回到「通知」。實際:路徑換成 [帳號, 通知裝置];按返回先到「帳號」(使用者沒去過),通知頁已從堆疊消失,再按一次才回設定根頁。
- **狀態**:已核實。GeneralSettingsPages.swift:45 呼叫 openPushDevices();SettingsRoute.swift:259-261 path=[.account,.pushDevices],路徑換掉為程式可證。
- **原建議(第一輪)**:改成在現有路徑 append(.pushDevices)(它是葉子,沒有登入以外的前置條件);「深度與其他入口一致」不應高於「返回回到來處」。
- **建議(依 HIG)**:「通知裝置」捷徑改 append(.pushDevices),Back 回「通知」頁;未登入才先 requestSignIn。
- **HIG 依據**:Toolbars、SwiftUI NavigationStack(開發者文件)(見第 9 節)
- **取捨**:優點:最小改動且符合 Back。代價:SettingsRouteTests 要放寬「深度與其他入口一致」的守門(它守的是設計而不是使用者體驗)。
- **工作包**:P1

#### F4 [中] 每日上限推播(daily_limit_reached)開到帳號頁,但帳號頁已沒有今日用量

- **證據**:src/PurrdrFeatures/HostsModel.swift:1013(→ .accountNotifications);TopNavigationModel.swift:294(openAccount);只有 HostHomeSections.swift:60 顯示 PushUsageRow(主機通知子頁);MemberView.swift 帳號頁全文沒有 PushUsage;HostsModel.swift:1364-1365 註解仍寫「帳號頁『通知』區塊有今日用量」。
- **重現/推演**:收到「已達每日上限」推播並點擊。預期:看到今日用量與歸零時間。實際:落在帳號頁(帳號資料、Plus、通知裝置…),找不到「今日 N / 100 則」;要自己走 設定 > 主機 > 通知 才看得到。
- **狀態**:已核實。grep PushUsage:只有 HostHomeSections.swift:60 的 PushUsageRow 使用,MemberView.swift 沒有;HostsModel 把 daily_limit_reached 對到 .accountNotifications。
- **原建議(第一輪)**:落點改為「今日用量」所在處,或把今日上限提到帳號頁/設定 > 通知(帳號層級資料不該放在每台主機頁,見 D8)。
- **建議(依 HIG)**:落點改為「今日用量」所在處。先決定 D8 後再定:若今日上限提到帳號層級(設定 > 通知 或帳號頁),落點就是那裡;若維持在主機通知頁,落點改 .hostPage 的通知子頁。
- **HIG 依據**:Managing notifications、Settings(見第 9 節)
- **取捨**:優點:點推播就看到答案。代價:依 D8 的決定,可能新增帳號層級小區塊。
- **工作包**:P2

#### F5 [低] 跨 tab 跳進設定後沒有「回到原處」的出口,堆疊殘留

- **證據**:src/PurrdrFeatures/ConversationUsageViews.swift:96-102(面板按「Usage on All Hosts」:dismiss 後 openAllUsage);TopNavigationModel.swift:258-283(openAddHost / openAccount / openAllUsage 只設 pending 旗標並 tab=.settings);SettingsTab.swift:352-356(path=[.allUsage])。
- **重現/推演**:在聊天面板點「Usage on All Hosts」。預期:看完可回聊天。實際:切到設定 tab,返回鈕回到設定根頁;之後使用者再點設定 tab,仍看到殘留的「所有主機用量」頁。檔案/聊天空狀態的「新增主機」、用量推播同理。
- **狀態**:已核實。入口只設 pending 旗標並 tab=.settings,堆疊殘留可由程式推演;是否算缺陷屬設計決定(見建議)。
- **原建議(第一輪)**:屬設計取捨(ADR-0025 單一路徑模型沒定義跨 tab 返回)。二擇一:在 DESIGN 明寫為預期行為;或跨 tab 入口記住來源 tab,堆疊回到根頁時還原。
- **建議(依 HIG)**:不實作「返回聊天」:跨 tab 入口是「前往另一處」,依 tab 慣例 tab 各自保留堆疊;在 DESIGN 寫明並讓入口在設定根頁不殘留(回到根頁時清掉由外部入口推入的深頁,或下次切回設定 tab 時還原根頁)。
- **HIG 依據**:SwiftUI NavigationStack(開發者文件)、SwiftUI NavigationPath(開發者文件)、Modality(見第 9 節)
- **取捨**:取捨:HIG 沒有跨 tab 返回的規範(Navigation and search 頁僅有索引,無內文可引);屬產品決定,故需 ADR。優點:行為可預期。代價:殘留堆疊與「清掉」兩者各有使用者抱怨風險,建議採「保留」並明文。
- **工作包**:P2

#### F6 [低] SettingsRoute.parent / title 只有測試在用,生產程式不讀;宣告的父頁與實際 push 來源不一致,測試守的是宣告不是行為

- **證據**:src/PurrdrFeatures/SettingsRoute.swift:72-107(title)、:110-124(parent);全專案 src/ 沒有任何讀取(只有 hidesTabBar:208、hostID、hostSelection 被用)。不一致例:.notifications 宣告父=host,但可從 一般 > 通知 進入(GeneralSettingsPages.swift:34);.hostServiceUpdate/.hostServiceInstall 宣告父=host,實際從主機服務子頁進入(HostSubpages.swift:64、:74);.pairGuide 宣告父=host,通知頁也 append(SettingsTab.swift:231)。守門:tests/PurrdrFeaturesTests/SettingsRouteTests.swift:144-158。
- **重現/推演**:推演:設定 > 通知 > 某主機 > 通知子頁,返回鍵實際回到「通知」清單(NavigationStack 的 path),但 parent 宣告為主機詳細頁。
- **狀態**:已核實。grep:src/ 內沒有讀取 SettingsRoute.parent/title 的生產程式碼,只有 SettingsRouteTests.swift:65-83 使用。
- **原建議(第一輪)**:二擇一:刪除 parent/title(讓 NavigationStack path 為唯一真相),或讓 path 由 parent 鏈推導並以它驅動 navigationTitle,避免「模型與畫面分叉」。
- **建議(依 HIG)**:刪除 SettingsRoute.parent(與只服務測試的 title),以 NavigationStack path 為唯一真相;守門測試改測 SettingsFlow 的實際落點。
- **HIG 依據**:SwiftUI NavigationStack(開發者文件)、SwiftUI NavigationPath(開發者文件)(見第 9 節)
- **取捨**:優點:消除模型與畫面分叉。代價:要改寫 SettingsRouteTests(它目前守的是宣告)。若想保留階層用於麵包屑/restore,則改成由 path 推導。
- **工作包**:P1

#### F7 [低] purrdr://settings 與 Option-Command-, 只切 tab,不重設設定堆疊;purrdr://settings/host/<id> 卻會重設

- **證據**:src/PurrdrFeatures/TopNavigationModel.swift:349-357、:321-324;SettingsTab.swift:371-376(path=[.host])。
- **重現/推演**:已在 設定 > 主機 > Agent > Claude Code,從外部點 purrdr://settings:停在 Claude Code 頁(不回根頁)。點 purrdr://settings/host/<id>:堆疊被換成該主機頁。
- **狀態**:已核實。TopNavigationModel.swift:349-357 切 tab 不碰 path;:321-324 settings/host/<id> 設 pendingSettingsHost,SettingsTab.swift:371-376 重設 path。
- **原建議(第一輪)**:在 DESIGN 寫明(切 tab 保留堆疊是 iOS 慣例);或讓兩者一致。
- **建議(依 HIG)**:維持「切 tab 保留堆疊」(iOS 慣例),把 purrdr://settings/host/<id> 視為「明確要求跳到某頁」所以重設——在 DESIGN 寫明這個區別即可。
- **HIG 依據**:SwiftUI NavigationStack(開發者文件)、Settings(見第 9 節)
- **取捨**:優點:零程式變更。代價:文件承擔一致性。
- **工作包**:P1

#### F8 [低] 「舊主機各問一次」的自動更新詢問可能蓋在使用者已進入的更深頁面上

- **證據**:src/PurrdrFeatures/HostOverviewView.swift:65-67、:84-90(onChange 觸發 openRoute → SettingsTab.swift:129 的 flow.path.append);主機詳細頁留在 NavigationStack 內,被蓋住時不會 onDisappear。
- **重現/推演**:推演:進舊主機詳細頁,主機服務還在 .loading 時立刻進「Agent」子頁;狀態讀完變成 needsNewerHostService,onChange 在底層頁面觸發,append(.hostServiceInstall) 蓋到 Agent 頁上。
- **狀態**:待驗證。程式推演成立(HostOverviewView.swift:65-67 的 onChange(initial:true) 在底層頁也會觸發、openRoute=flow.path.append,SettingsTab.swift:129),但有 shouldAutoPromptHostServiceUpgrade 只問一次的保護,且狀態更新時機取決於 runtime。驗證:模擬器連舊版主機服務(< 0.19.0)的 SSH 主機,進主機頁後立刻進 Agent 子頁,看是否在 Agent 頁上蓋出更新頁;或寫 HostOverviewView 的 onChange 單元測試(需抽出判斷)。
- **原建議(第一輪)**:觸發條件加上「目前最上層是這個主機頁」(例如傳入 flow.path.last == .host(id))。
- **建議(依 HIG)**:自動更新詢問加條件「目前最上層是這台主機詳細頁」(flow.path.last == .host(id));否則延後到回到該頁時。
- **HIG 依據**:SwiftUI NavigationStack(開發者文件)、Modality(見第 9 節)
- **取捨**:優點:不蓋在使用者正在看的頁上。代價:使用者可能一直在子頁而晚點才看到詢問(已有設定頁的紅點/更新列可補)。
- **工作包**:P1

#### F9 [低] 目的頁在 model 取不到時畫出空白頁(只有返回鈕)

- **證據**:src/PurrdrFeatures/SettingsTab.swift:123、:182、:192、:210、:235、:241、:250、:256、:262、:272、:282(if let … 沒有 else)。
- **重現/推演**:推演:在某主機的子頁時,該主機被另一台裝置同步刪除或權杖重置,畫面變成空白頁。
- **狀態**:已核實。靜態缺陷成立:SettingsTab.swift:123 等 11 處 if let 皆沒有 else(已逐一讀 :123-134、:182-186)。觸發情境(主機被同步刪除時人在子頁)屬 runtime,嚴重度維持低。
- **原建議(第一輪)**:給統一的「這台主機已不在了」狀態並自動退回根頁。
- **建議(依 HIG)**:model 取不到時顯示統一的「這台主機已不在了」空狀態並自動退回根頁,而不是空白頁。
- **HIG 依據**:SwiftUI NavigationStack(開發者文件)、Tab bars(見第 9 節)
- **取捨**:HIG 要求空狀態要說明原因(Tab bars:「If a section is empty, explain why」)。代價:11 處 destination 要改成共用 ViewBuilder。
- **工作包**:P1

#### F10 [低] 新增主機引導的內部頁與「刪除會員前的訂閱說明」不在 flow.path,深層連結會直接丟掉進行中的流程

- **證據**:src/PurrdrFeatures/AddHostGuideView.swift:69、:144(navigationDestination(isPresented:));MemberView.swift:379;SettingsTab.swift:340-376(各 openPending* 直接 path=[…])。
- **重現/推演**:推演:在新增主機引導填到一半,從外部點 purrdr://pair?…:引導被換成匯入引導,已填欄位遺失,沒有確認。另外 flow.browsingHost/isOnAccount/tabBarHidden 看不到最深一層。
- **狀態**:待驗證。navigationDestination(isPresented:) 在 AddHostGuideView.swift:69、:144 為 view 內部狀態,SettingsTab 的 openPending* 直接 path=[…] 的事實已核實;「引導被換成匯入引導且欄位遺失」需 UI 重現。驗證:UI 測試 -seedHost 後開新增主機引導、填位址,再用 xcrun simctl openurl 開 purrdr://pair?…。
- **原建議(第一輪)**:外部連結進來前若目前在引導中,先詢問,或把連結暫存到引導結束。
- **建議(依 HIG)**:外部連結進來時若新增主機引導進行中,先詢問是否放棄,或暫存連結到引導結束。
- **HIG 依據**:Modality、Sheets(見第 9 節)
- **取捨**:優點:不無聲丟資料(HIG Modality:「avoid data loss by getting confirmation before closing a modal view」)。代價:新增一個確認狀態。需先以 UI 重現(待驗證)。
- **工作包**:P2

### 重複的功能(11)

#### D1 [中] 「通知裝置」有三個入口,且標題與列同名重複

- **證據**:帳號頁列 MemberView.swift:304-314(區塊標題與列文字都是 Notification Devices);Plus 付費牆 sheet 功能列 TopNavigationView.swift:99-104 + PlusFeatures.swift:72-81(canRename 硬寫 true);一般 > 通知捷徑 GeneralSettingsPages.swift:43-58。設定 tab 內的 Plus 頁刻意不給入口(SettingsTab.swift:95-102,destination: nil)。
- **重現/推演**:三條路進同一頁,各自的返回行為不同(見 F3);Plus sheet 與帳號頁對 canRename 的判斷不同(sheet 恆 true,帳號頁用 hasPlus,SettingsTab.swift:214)。
- **狀態**:已核實。三個入口與 canRename 的差異皆讀碼確認:MemberView 帳號頁(canRename: hasPlus,SettingsTab.swift:214)、TopNavigationView.swift:99-104(canRename: true)、GeneralSettingsPages.swift:43-58。「sheet 對未登入者行為」已從主張中移除。
- **原建議(第一輪)**:保留帳號頁一個入口;一般 > 通知改成說明文字加連到帳號;Plus 頁只做說明。
- **建議(依 HIG)**:保留一個入口(帳號頁);一般 > 通知改成說明文字加「在帳號頁管理」;Plus 頁維持說明列、不給入口,也不在 sheet 內 push。
- **HIG 依據**:Managing notifications、Lists and tables、Modality(見第 9 節)
- **取捨**:HIG 要求 app 內可管理通知設定(已滿足);重複入口並非必要。代價:一般 > 通知少一個捷徑,多走一步。
- **工作包**:P5

#### D2 [中] Purrdr Plus 有兩套畫面:設定 tab 內的 .plus 路由,與 purrdr://plus 開的 sheet

- **證據**:TopNavigationModel.swift:362-365(sheet=.plus);TopNavigationView.swift:90-115(PlusSheet + 功能列目的頁);SettingsTab.swift:209-212、MemberView.swift:434、HostSyncSection.swift:31(SettingsRoute.plus)。PlusFeatures.swift:3、:71 註解仍是舊設計。
- **重現/推演**:同一個 PlusView 掛在兩個容器,PlusFeatureLinks 設定不同(sheet 有目的頁,設定內沒有)。使用者從連結進入與從帳號進入看到的功能列行為不一樣;sheet 內沒有回到帳號的路。
- **狀態**:已核實。TopNavigationModel.swift:362-365 設 sheet=.plus;SettingsTab.swift:209-212 另有 .plus 路由。
- **原建議(第一輪)**:purrdr://plus 改成「切到設定 tab 並推入 帳號 > Plus」,刪除 sheet 版本;或明定 sheet 為唯一付費牆。
- **建議(依 HIG)**:purrdr://plus 切到設定 tab 並推入 .plus 路由,刪除 sheet 版本;或反過來只保留 sheet 且不在 sheet 內 push 子頁。二擇一,我建議前者(ADR-0025 已把帳號搬進設定 tab)。
- **HIG 依據**:Sheets、Modality(見第 9 節)
- **取捨**:優點:單一路徑,符合「單一 sheet、單一路徑」。代價:付費牆是轉換關鍵,sheet 的曝光與關閉簡單,改為頁面需評估轉換;需要 ADR(修改 #619 與 ADR-0025 的邊界)。
- **工作包**:P5

#### D3 [中] 同名頁:Notifications ×3、Appearance ×2、Support ×2,返回鈕與大標題無法區分

- **證據**:SettingsRoute.swift:72-107 title:.notifications / .generalNotifications 皆為 Notifications、.appearance / .generalAppearance 皆為 Appearance;GeneralSettingsPages.swift:214(Support 頁內又有一列 Support)。
- **重現/推演**:設定 > 通知 > 主機 > 通知:連續兩層都叫 Notifications;主機的 Appearance(圖示與主題色)與 App 的 Appearance(深淺色)同名卻是不同東西。
- **狀態**:已核實。同名標題由 SettingsRoute.swift:72-107 與各頁 navigationTitle 讀得;AGENTS #739 令收合小標題隱藏,更難分辨。
- **原建議(第一輪)**:主機層級改稱「主機通知」「主機外觀」;Support 頁內的「Support」列改「聯絡支援」。
- **建議(依 HIG)**:主機層級的 Notifications、Appearance 在標題加主機名稱或「主機」前綴(例:「主機通知」);Support 兩處合併或改名。
- **HIG 依據**:Toolbars、Lists and tables(見第 9 節)
- **取捨**:優點:#739 隱藏小標題後仍可區分。代價:需補 zh-Hant 字串與 UI 測試識別碼不變。
- **工作包**:P5

#### D4 [中] 「用量顯示」一詞兩義

- **證據**:HostUsageSection.swift:105(按鈕 Turn On Usage Display:允許修改主機以取得方案用量);GeneralSettingsPages.swift:153-165(Usage Display:已用/剩餘)。GLOSSARY 與 DESIGN 兩個都用「用量顯示」。
- **重現/推演**:使用者找「剩餘額度顯示方式」時,會誤入主機頁「開啟用量顯示」;反之亦然。
- **狀態**:已核實。「用量顯示」在 GENERAL 設定(已用/剩餘)與 HostUsageSection 的「開啟用量顯示」(同意讀取)兩義,皆讀碼確認。
- **原建議(第一輪)**:把前者改名「開啟用量讀取」,後者保留「用量顯示:已用/剩餘」。
- **建議(依 HIG)**:把「同意讀取用量」改名「開啟用量讀取」,與「用量顯示:已用/剩餘」(顯示偏好)分開用語;同時 GLOSSARY 增一條。
- **HIG 依據**:Settings、Toggles(見第 9 節)
- **取捨**:優點:一詞一義。代價:字串遷移與 GLOSSARY/ADR 引用更新。
- **工作包**:P3

#### D5 [中] Agent「啟用」與「整合」是兩套設定,整合安裝介面散在 5 個入口、3 個元件

- **證據**:啟用:HostAgentPages.swift:114(Toggle);整合列 AgentIntegrationRow(AgentIntegrationViews.swift:180-222,用於 HostAgentPages.swift:131 與 AddHostGuideView.swift:348);聊天卡 AgentIntegrationCard(ConversationView.swift:458-467);提問/核准卡 TerminalAnswerIntegrationOffer(AgentIntegrationViews.swift:249-265、AgentRequestCardViews.swift:137);新增聊天阻擋 NewChatModel.swift:226、:442-487。另有 Claude Code Hook(HostAgentPages.swift:138-140)。
- **重現/推演**:同一個 AgentIntegrationModel(每台主機一份)被三種外觀包裝,文案各自不同(「Needs setup to show its chats」「Set Up X」「Purrdr can’t show this chat yet…」)。啟用只能在第 4 層切(見 W2)。
- **狀態**:已核實。各引用行號皆讀到對應元件;兩個資料來源(enabledAgents、AgentIntegrationModel)確認無矛盾。
- **原建議(第一輪)**:維持單一 model;文案集中成一份、列表頁加「需要設定」徽章;Hook 與整合同在 Agent 詳細頁的同一區。
- **建議(依 HIG)**:Agent 列表頁直接放啟用開關(列上 switch)與「需要設定」狀態文字,細節與 Hook 收進詳細頁的「進階」;整合安裝的文案集中成一份。
- **HIG 依據**:Disclosure controls、Toggles、Lists and tables(見第 9 節)
- **取捨**:優點:常用在最上層、進階預設收起(Disclosure controls)。代價:列表列要讀每台主機的整合狀態(多一次讀取);AgentIntegrationCard 等 3 個元件需共用文案層。
- **工作包**:P4

#### D6 [低] 四種「裝置」清單名稱相近

- **證據**:主機服務 > Paired Devices(SettingsRoute.swift:56-57,HostSubpages.swift:79-83);帳號 > Notification Devices(MemberView.swift:304);帳號 > Signed-In Devices(MemberView.swift:331-337);通知頁 Other devices here(HostHomeSections.swift:134)。
- **重現/推演**:使用者要撤銷遺失的手機時不知該去哪一個。
- **狀態**:已核實。四種裝置清單名稱由程式碼字串確認。
- **原建議(第一輪)**:各頁標題加一句用途,或在帳號頁以單一「我的裝置」彙整。
- **建議(依 HIG)**:四種「裝置」清單改名拉開:通知裝置、已配對裝置、這支裝置的金鑰、裝置權杖(依實際內容)並在 GLOSSARY 定義。
- **HIG 依據**:Lists and tables、Toolbars(見第 9 節)
- **取捨**:優點:列名可辨。代價:純文案,低風險。
- **工作包**:P5

#### D7 [低] 「主機服務太舊」提示至少 8 種文案,其中 2 處逐字重複

- **證據**:PlanUsageText.swift:28;HostUsageSection.swift:120 與 ConversationUsageViews.swift:135(逐字相同);HostServiceSection.swift:252-254;HostPushSection.swift:67、:271、:202;HostHomeSections.swift:127;HostErrorText.swift:134、:150-152;NewChatView.swift:103;SendWhenDoneViews.swift:26。
- **重現/推演**:更新說明與動作入口不一致;其中 HostErrorText 指向不存在的「Hosts」(見 W4)。
- **狀態**:已核實。文案分布由 grep 重數;HostErrorText 內即有 10 條「In Hosts…」(見 W4 更正),逐字重複的兩處(HostUsageSection.swift:120 與 ConversationUsageViews.swift:135)確認。
- **原建議(第一輪)**:集中成一個 HostServiceUpdateHint 元件/文案,動作入口固定為「主機頁 > 主機服務」。
- **建議(依 HIG)**:「主機服務太舊」文案收斂成兩種(一句行動版 + 進階詳情),集中在一個產生處(HostServiceUpdateText),逐字重複的兩處共用。
- **HIG 依據**:Lists and tables、Disclosure controls(見第 9 節)
- **取捨**:優點:列文字簡短、進階收起;符合 AGENTS「畫面文字給不熟悉技術的人看」。代價:各處測試的字串斷言要更新。
- **工作包**:P6

#### D8 [中] 帳號層級的「今日推播上限」在每台主機的通知頁重複顯示

- **證據**:HostHomeSections.swift:60(每台主機頁各畫一次 PushUsageRow,同一個後台數字);PushUsageModel.swift:8-18(單一 model,與主機無關)。一般 > 通知頁與帳號頁都沒有。
- **重現/推演**:有 3 台主機就看到 3 次相同的「Today 23 of 100」,而且是唯一的 N of M 格式,跟其他用量的百分比不同。
- **狀態**:已核實。PushUsageRow 只在 HostHomeSections.swift:60 以每台主機的 pushUsage 顯示(同一個帳號層級資料)。
- **原建議(第一輪)**:移到帳號頁或 設定 > 通知 一處;主機通知頁只在達上限時顯示警示。
- **建議(依 HIG)**:今日推播上限是帳號層級資料,只在一處顯示(建議設定 > 通知或帳號頁),主機通知頁不重複;F4 的推播落點跟著它。
- **HIG 依據**:Settings、Managing notifications(見第 9 節)
- **取捨**:優點:消除重複與「資料放錯層」。代價:每台主機通知頁少一行(需產品確認使用者是否習慣在主機頁看)。
- **工作包**:P3

#### D9 [低] 用量週期名稱有三套

- **證據**:PlanUsageText.swift:39-41(5 Hours / Weekly);UsageSummary.swift:21-26(Context / Current Session / Weekly Limit);DESIGN.md、AGENTS.md 寫「7 天」。
- **重現/推演**:同一個用量,圓環卡寫 Weekly、頂列環的 VoiceOver 寫 Weekly Limit。
- **狀態**:已核實。週期名稱三套由 PlanUsageText 與頂列環字串讀得。
- **原建議(第一輪)**:統一一份名稱表(圓環卡與頂列環共用)。
- **建議(依 HIG)**:頂列環、圓環卡、面板統一週期名稱(5 小時/每週…),共用一個 PlanPeriodName。
- **HIG 依據**:Gauges(見第 9 節)
- **取捨**:優點:同一概念同一標籤(Gauges:succinct labels)。代價:觸動多處字串與 VoiceOver 文案。
- **工作包**:P3

#### D10 [低] 主機服務版本/更新資訊分散在 5 處,狀態列沒有「有新版」提示

- **證據**:主機頁「主機服務」列右側版本(HostSubpages.swift:13);子頁版本與更新(HostServiceSection.swift);更新說明頁 HostServiceUpdateView.swift;通知頁 HostServicePushUpdateRow(HostPushSection.swift:266);自動詢問(HostOverviewView.swift:84-90)。
- **重現/推演**:使用者要更新時有時被導到說明頁、有時到安裝流程,入口不統一。
- **狀態**:已核實。分散處讀碼確認。
- **原建議(第一輪)**:主機頁狀態列加一個「有新版」提示,所有更新入口導向同一頁。
- **建議(依 HIG)**:主機服務的版本/更新資訊收成主機詳細頁一處;狀態列加一個「有新版」小提示即可,其餘進詳細頁。
- **HIG 依據**:Lists and tables、Disclosure controls(見第 9 節)
- **取捨**:優點:少處同步。代價:要保留 SSH 與 HTTPS 的不同指令。
- **工作包**:P6

#### D11 [低] Claude Code Hook 與 herdr 整合是兩套安裝,同在 Claude 詳細頁

- **證據**:HostAgentPages.swift:128-140;ClaudeHooksSection.swift:5-8 註解仍寫「主機首頁的 Claude Code hook 區塊」。
- **重現/推演**:使用者看到兩個「Claude Code 需要設定」類的區塊,不知道差別。
- **狀態**:已核實。HostAgentPages.swift:138-140 的 Hook 與 :131 的整合列同在 Claude 詳細頁。
- **原建議(第一輪)**:合併說明:整合=讓聊天讀得到;Hook=手機核准。
- **建議(依 HIG)**:Hook 與整合同放 Agent 詳細頁的「進階」區,各自一個說明列;兩者安裝同意仍分開(ADR-0020)。
- **HIG 依據**:Disclosure controls、Toggles(見第 9 節)
- **取捨**:優點:同一頁、預設收起。代價:兩套同意不能合併,畫面仍要分開說明。
- **工作包**:P4

### 不對的功能(8)

#### W1 [中] 聊天列表的 Context 小環不跟「已用/剩餘」設定走,與面板、頂列環相反

- **證據**:src/PurrdrFeatures/AgentProgressViews.swift:18-39(ContextMeter 永遠顯示已用百分比);ChatRowView.swift:114-115;對照 ContextRingCardContent.swift:24、UsageSummary.swift:37 都依 Display。
- **重現/推演**:設定「用量顯示」選「剩餘」:列表某聊天顯示 42%(已用),進聊天面板同一個 Context 卡顯示 58% left。
- **狀態**:已核實。AgentProgressViews.swift:18-39 ContextMeter 不讀 Display;ContextRingCardContent.swift:24、UsageSummary.swift:37 讀 Display。
- **原建議(第一輪)**:ContextMeter 讀 UsageDisplaySetting,或在列上標示「已用」。
- **建議(依 HIG)**:ContextMeter 讀同一個 Display 偏好(已用/剩餘),與面板、頂列環一致。
- **HIG 依據**:Gauges(見第 9 節)
- **取捨**:優點:同一偏好同一行為。代價:列表小環在「剩餘」時語意要確認(圖形方向)。
- **工作包**:P3

#### W2 [中] Agent 的整合狀態只在第 4 層、且只有「已啟用且已偵測」才出現;列表頁看不出誰需要設定

- **證據**:HostAgentPages.swift:70-84(列表列只顯示 On/Off);:128-135(整合列條件 row.isEnabled && detected && status 非 fine/unknown)。
- **重現/推演**:停用或未偵測到的 Agent 沒有任何地方能看到/安裝它的整合;而啟用開關要進到第 4 層才能切(設定 > 主機 > Agent > Claude Code)。
- **狀態**:已核實。整合狀態只在 HostAgentPages 第 4 層出現的條件由程式碼讀得(已啟用且已偵測)。
- **原建議(第一輪)**:列表頁直接放開關與「需要設定」徽章;整合列不依啟用狀態隱藏(改成停用態說明)。
- **建議(依 HIG)**:啟用開關放在 Agent 列表頁的列上;需要整合設定時,在列的副標顯示「需要設定」,點進去才是整合細節。
- **HIG 依據**:Toggles、Disclosure controls、Lists and tables(見第 9 節)
- **取捨**:優點:使用者在第 3 層就看得到誰需要設定。代價:列表列要有狀態(讀取成本、離線時的顯示)。
- **工作包**:P4

#### W3 [中] 「用量顯示:已用/剩餘」放在「聊天與輸入」,與輸入無關;聊天輸入列本身沒有餘額元件

- **證據**:GeneralSettingsPages.swift:153-165;DESIGN.md「用量顯示在聊天與輸入」;ComposerView.swift 無用量元件(只有 :111 行動數據警告)。
- **重現/推演**:使用者說的「聊天輸入有餘額顯示方式」即指此偏好:要進 設定 > 聊天與輸入 才找得到,而它影響 主機頁、所有主機用量、聊天面板、頂列環。
- **狀態**:已核實。GeneralSettingsPages.swift:153-165 在「聊天與輸入」;ComposerView 沒有用量元件(僅 :111 行動數據警告)。
- **原建議(第一輪)**:移到「用量」專屬位置(所有主機用量頁頂,或獨立的「用量」一般分類)。
- **建議(依 HIG)**:把「已用/剩餘」移到用到它的畫面:所有主機用量頁頂(或圓環卡上的就地選單),從設定 > 聊天與輸入移除;聊天輸入列維持不放餘額元件(用量環已在頂列)。
- **HIG 依據**:Settings、Toggles(見第 9 節)
- **取捨**:HIG:task-specific 選項優先放在畫面內。代價:AGENTS/DESIGN 對「用量顯示在聊天與輸入」的規範要修;UI 測試與字串識別碼會動;需 ADR。
- **工作包**:P3

#### W4 [低] 錯誤文案指向已不存在的「Hosts」入口

- **證據**:src/PurrdrAgentFeatures/HostErrorText.swift:110、:112、:124、:126、:128、:150、:152(In Hosts, open this host …)。 (第二輪補)HostErrorText.swift 另有 :116、:183、:185 共 10 條;設定根頁區塊標題「Hosts」仍存在(SettingsTab.swift:425)。
- **重現/推演**:主機 tab 已改設定 tab(ADR-0025),使用者照字面找不到「Hosts」。
- **狀態**:已更正。原主張「指向已不存在的『Hosts』入口」過強:設定根頁仍有名為「Hosts」的區塊標題(SettingsTab.swift:425、GeneralSettingsPages.swift:40),所以文字不是死路;真正問題是缺「設定 >」前綴,且舊 tab 名稱 Hosts 已不存在(ADR-0025)。另證據補齊:HostErrorText.swift 共 10 條(:110、:112、:116、:124、:126、:128、:150、:152、:183、:185),原只列 7 條。嚴重度中→低。
- **原建議(第一輪)**:改為「在 設定 > 主機 > 這台主機」。
- **建議(依 HIG)**:把「In Hosts, open this host…」改成「在 設定 > Hosts > 這台主機」(帶完整路徑),或只說「打開這台主機」。
- **HIG 依據**:Lists and tables(見第 9 節)
- **取捨**:已更正後降為低:文字不是死路,只是不完整。代價:10 條 zh-Hant 一併改。
- **工作包**:P6

#### W5 [低] 一般 > 通知列出所有主機,主機詳細頁卻在特定狀態隱藏「通知」列

- **證據**:GeneralSettingsPages.swift:33-38(ForEach hosts.hostPushes);HostHomeLayout.swift:59、:70-76(needsPairing/needsReconfirmation/herdrTooOld 不顯示通知列)。
- **重現/推演**:兩處入口顯示的主機集合不同;從一般進去的子頁對這些狀態顯示「先配對」(HostHomeSections.swift:99-106),可用但不一致。
- **狀態**:已核實。HostHomeLayout.swift:70-76 reachableForNotifications 為純函式:needsPairing/needsReconfirmation/herdrTooOld 不顯示通知列;GeneralSettingsPages.swift:33-38 無此過濾。
- **原建議(第一輪)**:統一由同一個判斷決定。
- **建議(依 HIG)**:一般 > 通知的主機清單與主機詳細頁使用同一個 HostHomeLayout 判斷,不可用的主機列出但停用並說原因(或不列)。
- **HIG 依據**:Managing notifications、Lists and tables(見第 9 節)
- **取捨**:優點:兩處一致、說明原因(Tab bars 的「explain why」精神)。代價:一般 > 通知頁要引入 HostHomeLayout 判斷。
- **工作包**:P5

#### W6 [低] 「所有主機用量」空狀態沒有指引去開啟用量讀取

- **證據**:CrossHostUsageView.swift:44-50(只寫「No plan usage yet. Pull down…」);開啟動作只在主機頁 HostUsageSection.swift:98-111。
- **重現/推演**:推演:所有 Agent 都沒開用量讀取時,頁面寫「再下拉」而下拉無效。
- **狀態**:已更正。空狀態文字與開啟入口位置(CrossHostUsageView.swift:44-50、HostUsageSection.swift:98-111)已核實;原寫「下拉無效」是推演,已降為「文字沒有指引、原因可能是尚未開啟用量讀取」,不再斷言下拉無效。
- **原建議(第一輪)**:空狀態加「到主機頁開啟用量」連結。
- **建議(依 HIG)**:空狀態改成說明原因並給入口:「尚未開啟用量讀取:到主機頁開啟」,附連結到該主機。
- **HIG 依據**:Tab bars、Toggles(見第 9 節)
- **取捨**:優點:有行動。代價:需知哪些主機/Agent 尚未開啟(model 已有 hasAnyPlanUsageSource)。
- **工作包**:P3

#### W7 [低] 詞彙:模型面板寫「quota」,與 GLOSSARY「用量(不是額度)」決定不一致

- **證據**:ModelCapsule.swift:268;GLOSSARY.md「畫面稱『用量』(取代先前『額度』的決定)」。
- **狀態**:已核實。字串位置讀碼確認,GLOSSARY 規定對照。
- **原建議(第一輪)**:改用 usage。
- **建議(依 HIG)**:字串「quota」改「用量」,依 GLOSSARY。
- **HIG 依據**:Gauges(見第 9 節)
- **取捨**:純文案。
- **工作包**:P7

#### W8 [低] 詞彙:流量頁英文文案用「data usage」,GLOSSARY 規定傳輸量稱「流量」、「用量」只指訂閱

- **證據**:DataUsageView.swift:203、:209;GLOSSARY.md 用量段。
- **狀態**:已核實。同上。
- **原建議(第一輪)**:英文改 traffic;型別名可不動。
- **建議(依 HIG)**:流量頁英文改用 traffic/data transfer 一類詞,「用量」只指訂閱。
- **HIG 依據**:Lists and tables(見第 9 節)
- **取捨**:純文案;zh-Hant 已是「流量」。
- **工作包**:P7

### 文件過時(4)

#### X1 [低] 文件說「主機服務區只有已配對的 HTTPS 主機」,程式碼已含 SSH 主機

- **證據**:HostsModel.swift:430-431(「SSH 主機也經橋接用主機服務…已存且已確認的主機都有『主機服務』區」);HostsModel.swift:1456(欄位註解仍寫已配對 HTTPS);AGENTS.md、DESIGN.md、GLOSSARY『主機首頁』。
- **狀態**:已核實。HostsModel.swift:430-431 與 :1456 註解互相矛盾;AGENTS 的說明落後。
- **原建議(第一輪)**:更新三份文件與欄位註解。
- **建議(依 HIG)**:更新 AGENTS/DESIGN/GLOSSARY 與 HostsModel.swift:1456 註解:主機服務區含 SSH 主機。
- **HIG 依據**:Settings(見第 9 節)
- **取捨**:純文件。
- **工作包**:P7

#### X2 [低] 多處註解/文件落後於實作

- **證據**:HostsModel.swift:1360-1367(「開主機 sheet」「帳號 sheet」「主機 tab」);PlusFeatures.swift:3、:71;ClaudeHooksSection.swift:5;AGENTS.md『主機首頁「主機通知」區(HostNotificationsSection)』實為導覽列加子頁(HostAgentPages.swift:6-58);AGENTS.md『引導接不了的路徑以 handoff 轉去編輯頁』在 src/ 沒有對應程式。
- **狀態**:已核實。各處過時註解讀碼確認。
- **原建議(第一輪)**:一次性清理。
- **建議(依 HIG)**:一次清過期註解與文件。
- **HIG 依據**:Settings(見第 9 節)
- **取捨**:純文件。
- **工作包**:P7

#### X3 [低] 「用量顯示」預設值:程式與註解不一致

- **證據**:SettingsModel.swift:79(註解:預設剩餘);PlanUsageModel.swift:192-195(沒存過是「已用」,#420)。
- **狀態**:已核實。SettingsModel.swift:79 註解寫預設剩餘,PlanUsageModel.swift:192-195 沒存過是已用(#420)。
- **原建議(第一輪)**:改註解。
- **建議(依 HIG)**:改註解為「預設已用」,或把預設改成剩餘(產品決定),兩者一致即可。
- **HIG 依據**:Settings(見第 9 節)
- **取捨**:純註解;若改預設會動既有使用者的畫面。
- **工作包**:P7

#### X4 [低] DESIGN/AGENTS 稱圓環卡週期為「7 天」,程式為 Weekly

- **證據**:PlanUsageText.swift:39-41;DESIGN.md、AGENTS.md「7 天」。
- **狀態**:已核實。DESIGN/AGENTS「7 天」對程式 Weekly 字串確認。
- **原建議(第一輪)**:擇一統一(見 D9)。
- **建議(依 HIG)**:文件改「每週」或程式改「7 天」,一次統一。
- **HIG 依據**:Gauges(見第 9 節)
- **取捨**:純文案。
- **工作包**:P7

## 9. Apple HIG 依據(第二輪)

讀取日期 2026-12-08。HTML 版頁面需 JavaScript 才有內文,改讀同一份內容的官方 JSON 端點(`developer.apple.com/tutorials/data/design/human-interface-guidelines/<頁名>.json`、`.../documentation/swiftui/<名稱>.json`)。`docs/research/apple-hig-drover-chat.md` 只當對照,不作為依據。

| 頁面 | 位址 | 實際讀到的原文 | 與本 repo 規範 |
|---|---|---|---|
| Tab bars | `developer.apple.com/design/human-interface-guidelines/tab-bars` | “Make sure the tab bar is visible when people navigate to different sections of your app. If you hide the tab bar, people can forget which area of the app they’re in. The exception is when a modal view covers the tab bar.” / “Don’t disable or hide tab bar buttons, even when their content is unavailable… If a section is empty, explain why its content is unavailable.” | 有衝突:聊天畫面隱藏 tab bar(Daily 的「對話隱藏 tab bar,返回後回來」)與設定的登入 Shell 隱藏(SettingsRoute.hidesTabBar:208,ADR-0025 明文允許)。HIG 的例外只有 modal 遮住時。建議維持(全螢幕閱讀與終端機是常見取捨),但在 DESIGN 記為「有意偏離 HIG」。 |
| Settings | `developer.apple.com/design/human-interface-guidelines/settings` | “Minimize the number of settings you offer.” / “Respect people’s systemwide settings and avoid including redundant versions of them… an app can detect whether people are currently using Dark Mode.” / “When possible, prefer letting people modify task-specific options without going to your settings area… showing or hiding parts of the current view…” / “Put general, infrequently changed settings in your custom settings area.” / “…standard Command-Comma (,) keyboard shortcut to open an app’s settings.” | 三處衝突:(1) 設定 > 一般 > 外觀的淺色/深色(AGENTS #246 AppearancePreference)是系統設定的重複版本;(2) 「用量顯示:已用/剩餘」放在設定,屬 task-specific、HIG 建議放在用到它的畫面(W3);(3) 設定快捷鍵用 Option-Command-,(AGENTS/DESIGN:Command-, 是 iPadOS 系統的「Settings…」),與 HIG 字面的 Command-Comma 不同——HIG 此句針對實體鍵盤的 app 設定,在 iPadOS 有系統佔用,屬合理偏離。 |
| Toolbars | `developer.apple.com/design/human-interface-guidelines/toolbars` | “Use the standard Back and Close buttons. People know that the standard Back button lets them retrace their steps through a hierarchy of information, and the standard Close button closes a modal view.” / “Provide a useful title for each window. A title helps people confirm their location as they navigate your app.” | 輕微衝突:AGENTS #739 讓頁面大標題收合後不留小標題(hidesCollapsedTitle)、聊天頂端沒有標題;HIG 認為標題幫助人確認所在位置。同名頁(D3)因此更難分辨。建議:同名頁用不同標題(D3),不必推翻 #739。 |
| Sheets | `developer.apple.com/design/human-interface-guidelines/sheets` | “The Back button lets people navigate to a previous step in a multi-step flow or to a parent view in a hierarchy. It isn’t intended to dismiss a sheet.” / “Display only one sheet at a time from the main interface… If closing a sheet takes people back to another sheet, they can lose track of where they are.” / “Avoid showing all three buttons — Cancel, Done, and Back — together.” | 有衝突:Plus 付費牆 sheet 內再 push 功能頁(TopNavigationView.swift:99-104,AGENTS #619「功能列往右推入對應的頁面」)在 sheet 內形成階層,與 HIG 與 Modality 的「sheet 內只有單一路徑」緊張;同時存在設定 tab 內的 .plus 路由(D2)。 |
| Modality | `developer.apple.com/design/human-interface-guidelines/modality` | “Present content modally only when there’s a clear benefit.” / “Take care to avoid creating a modal experience that feels like an app within your app. In particular, presenting a hierarchy of views within a modal task can make people forget how to retrace their steps. If a modal task must contain subviews, provide a single path through the hierarchy.” | 同 Sheets:Plus sheet 內的子頁(D2);其餘 sheet(新增主機引導、歡迎頁)是單一路徑,無衝突。 |
| Managing notifications | `developer.apple.com/design/human-interface-guidelines/managing-notifications` | “Make sure people can manage their notification settings within your app… you must also provide an in-app settings screen that lets people change their choice.” | 無衝突:app 內本來就有通知設定。含意:整併 D1/W5 的入口時,不能讓任何一種通知設定在 app 內失去可達的入口。 |
| Disclosure controls | `developer.apple.com/design/human-interface-guidelines/disclosure-controls` | “Use a disclosure control to hide details until they’re relevant. Place controls that people are most likely to use at the top of the disclosure hierarchy so they’re always visible, with more advanced functionality hidden by default.” / “Use no more than one disclosure button in a single view.” | 無衝突:與 AGENTS「進階資訊預設收起」一致。含意:Agent 頁把常用的「啟用」放最上層可見,Hook 與整合細節收進進階(D5/W2/D11);D7 的長說明同理。 |
| Lists and tables | `developer.apple.com/design/human-interface-guidelines/lists-and-tables` | “Keep item text succinct so row content is comfortable to read.” / “In general, a table that helps people navigate through a hierarchy persistently highlights the selected row to clarify the path people are taking.” / “If you need to let people drill into a list or table row’s subviews, use a disclosure indicator accessory control.” | 無衝突。含意:列的副標要簡短(D7 的長文案);同層列名要能分辨(D3、D6);要讓使用者「往下鑽」的用導覽列(chevron),不要用 info 鈕。 |
| Toggles | `developer.apple.com/design/human-interface-guidelines/toggles` | “Use a toggle to help people choose between two opposing values that affect the state of content or a view… if you need to support other types of actions — such as choosing from a list of items — use a different component.” / “Use the switch toggle style only in a list row.” | 無衝突。含意:Agent 啟用開關放在列表列上(W2)正確;「已用/剩餘」是兩個對立值,可用 toggle 或就地選單,不需要進設定頁(W3)。 |
| Gauges | `developer.apple.com/design/human-interface-guidelines/gauges` | “Write succinct labels that describe the current value and both endpoints of the range… VoiceOver reads the visible labels to help people understand the gauge without seeing the screen.” | 無衝突。含意:同一種「用量」環在不同畫面應用同一組標籤與週期名稱(W1、D9)。 |
| SwiftUI NavigationStack(開發者文件) | `developer.apple.com/documentation/swiftui/navigationstack` | “People can add views to the top of the stack… and remove views using built-in, platform-appropriate controls, like a Back button or a swipe gesture.” / “…your code can share control of the state by initializing the stack with a binding to a collection of data values… The stack adds items to the collection as it adds views to the stack and removes items when it removes views.” | 無衝突,是技術依據:path 就是返回的唯一真相;程式「換掉整條 path」(path = […])等於改寫使用者的返回歷史,只應用在使用者預期「跳到另一處」的入口。 |
| SwiftUI NavigationPath(開發者文件) | `developer.apple.com/documentation/swiftui/navigationpath` | “…use the path’s codable property to get a serializable representation of the path. Use that representation to save and restore the contents of the stack.” | 無衝突。含意:若要做 F5 的「跨 tab 入口記住來源」或狀態還原,應以 path 的可序列化形式為準,不另建平行的 parent 模型(F6)。 |

### 讀不到或未引用的頁面

- Navigation bars(`developer.apple.com/design/human-interface-guidelines/navigation-bars`):JSON 端點與頁面皆 404(此頁已併入 Toolbars),無法讀取;返回鈕與標題的規範改引 Toolbars。
- Going back(假設頁名)(`developer.apple.com/design/human-interface-guidelines/going-back`):404,頁面不存在,未引用。
- Navigation and search(`developer.apple.com/design/human-interface-guidelines/navigation-and-search`):只讀到索引頁(列出 Tab bars、Sidebars、Search fields 等連結與一句摘要),沒有內文規範,未作為依據。
- Charts / Notifications(個別頁)(`developer.apple.com/design/human-interface-guidelines/charts`):已取得但與本稽核無直接對應,未引用。

### HIG 與現有規範的衝突總表

| HIG | 本 repo | 建議 |
|---|---|---|
| Tab bars:不要隱藏 tab bar | 聊天畫面與登入 Shell 隱藏 tab bar(ADR-0025、DESIGN) | 維持,記為有意偏離 |
| Settings:避免重複系統設定 | 設定 > 一般 > 外觀的淺色/深色(AGENTS #246) | 建議檢討:改為跟隨系統,或在 DESIGN 說明保留理由 |
| Settings:task-specific 選項放在畫面內 | 「用量顯示:已用/剩餘」在設定(W3) | 建議搬到用量畫面(P3) |
| Settings:Command-Comma | Option-Command-, 開設定(iPadOS 系統佔用 Command-,) | 合理偏離,維持 |
| Sheets / Modality:單一路徑、不要 sheet 內階層 | Plus sheet 內 push 功能頁(#619) | 建議二擇一(P5/D2) |
| Toolbars:標題幫助確認位置 | 收合後不留小標題(#739) | 維持;以同名頁改名彌補(D3) |

## 10. 工作包(供 to-spec 切票)

### P1 返回目標正規化

- 涵蓋:F1、F3、F6、F7、F8、F9
- 範圍:SettingsFlow 的 finish/openPushDevices 改為「退回上一層」;刪 SettingsRoute.parent/title;自動更新詢問限最上層;destination 取不到時共用空狀態。
- 驗收:
  - 連線設定儲存、配對完成、改圖示後落在主機詳細頁(UI 測試按下 hostEditor.save 並斷言)
  - 通知 > 通知裝置 的 Back 回「通知」(SettingsFlowTests)
  - grep 無 parent/title 生產讀取;SettingsRouteTests 改測落點
  - 取不到主機的子頁顯示空狀態並退回(單元測試)
  - F8 先用模擬器驗證後再定是否保留
- 是否需要 ADR:否(在 ADR-0025 內);F6 若保留 parent 作麵包屑則補一句 ADR-0025 註記

### P2 外部入口與推播落點

- 涵蓋:F2、F4、F5、F10
- 範圍:PushDestination 落點表:hostPage→主機詳細頁、host_service→主機服務子頁、daily_limit_reached→今日用量所在處;跨 tab 返回語意;引導進行中的外部連結處理。
- 驗收:
  - PushRouteEventTests + TopNavigationModelTests 的落點斷言與實際一致(含修正測試名)
  - 點每種推播的返回鍵回設定根頁
  - 引導進行中開 purrdr://pair 會詢問(UI 測試)
  - DESIGN 有一張「入口 > 落點 > 返回」表
- 是否需要 ADR:是:新 ADR(或 ADR-0025 補遺)定義跨 tab 返回與外部入口落點原則

### P3 用量:單一來源、詞彙與呈現

- 涵蓋:D4、D8、D9、W1、W3、W6
- 範圍:「開啟用量讀取」與「用量顯示」分詞;偏好搬到所有主機用量頁;ContextMeter 跟偏好;今日上限一處顯示;週期名稱統一;空狀態給入口。
- 驗收:
  - 設定 > 聊天與輸入不再有已用/剩餘;所有主機用量頁頂可切換並即時反映到列表小環、面板、頂列環
  - 全 app 週期名稱只有一組,GLOSSARY 更新
  - 今日上限只出現一處,F4 落點對得上
  - 空狀態文字含下一步
- 是否需要 ADR:是:移動設定位置與詞彙,GLOSSARY 加註並寫 ADR(與 HIG Settings 的 task-specific 建議對齊)

### P4 Agent 設定單一呈現

- 涵蓋:D5、D11、W2
- 範圍:列表頁:啟用開關 + 需要設定狀態;詳細頁:整合與 Hook 在進階;文案集中。
- 驗收:
  - Agent 列表頁一眼看出哪個 Agent 需要設定
  - 整合安裝文案只有一份來源(3 個元件共用)
  - Hook 與整合同在進階區,同意流程不變(ADR-0020 測試維持綠)
  - AgentIntegrationUITests 與 Daily 步驟仍通過
- 是否需要 ADR:建議補一段 ADR 補遺(只動呈現,不動 ADR-0020 同意規則)

### P5 命名與重複入口

- 涵蓋:D1、D2、D3、D6、W5
- 範圍:通知裝置單一入口;Plus 單一路徑;同名頁改名;「裝置」清單用語;一般 > 通知與主機頁同一判斷。
- 驗收:
  - 通知裝置只剩帳號頁入口(一般 > 通知為說明文字)
  - purrdr://plus 只有一種呈現且 sheet 內不再 push 子頁
  - 每個層級沒有兩個同名標題(SourceScan 測試)
  - zh-Hant 字串齊全(strings.sh check)
- 是否需要 ADR:是:D2 改動 #619 與 ADR-0025 的 Plus 呈現,需 ADR

### P6 主機服務更新提示收斂

- 涵蓋:D7、D10、W4
- 範圍:文案集中產生;主機詳細頁一處呈現版本/更新;HostErrorText 補完整路徑。
- 驗收:
  - 「主機服務太舊」文案產生處只有一個
  - HostErrorText 十條字串帶完整路徑
  - 主機詳細頁以外只剩小提示
- 是否需要 ADR:否

### P7 文件與詞彙清理

- 涵蓋:X1、X2、X3、X4、W7、W8
- 範圍:AGENTS/DESIGN/GLOSSARY 與註解對齊程式;quota/data usage 詞彙。
- 驗收:
  - 文件與註解不再與程式矛盾(grep 驗收)
  - X3 預設值二選一且一致
  - StringCatalogTests 的 GLOSSARY 避用詞通過
- 是否需要 ADR:否

## 11. 建議整併方向(第一輪摘要,細節見第 10 節)

1. 返回:`finish()` 退到父層(F1);外部落點改用既有的 `pendingSettingsHost`、補主機服務落點(F2);通知裝置捷徑改 append(F3);決定 `parent` 去留(F6)。
2. 用量:新增「用量」一般分類或把偏好移到所有主機用量頁頂(W3);改名「開啟用量讀取」(D4);ContextMeter 跟設定(W1);今日上限只留一處(D8、F4)。
3. Agent:列表頁直接放開關與「需要設定」徽章,第 4 層留整合與 Hook(W2、D5、D11)。
4. 命名:主機層級的 Notifications/Appearance 加「主機」前綴(D3);修 HostErrorText 的「Hosts」(W4)。
5. 文件:X1–X4 一次清理。

## 12. 來源

- 程式碼:`src/PurrdrFeatures/SettingsRoute.swift`、`SettingsTab.swift`、`TopNavigationModel.swift`、`TopNavigationView.swift`、`TopLevelTabs.swift`、`HostOverviewView.swift`、`HostHomeLayout.swift`、`HostHomeSections.swift`、`HostSubpages.swift`、`HostAgentPages.swift`、`GeneralSettingsPages.swift`、`MemberView.swift`、`PlusFeatures.swift`、`PlusView.swift`、`HostUsageSection.swift`、`CrossHostUsageView.swift`、`ConversationUsageViews.swift`、`UsageSummary.swift`、`UsageRingCardContent.swift`、`ContextRingCardContent.swift`、`AgentIntegrationViews.swift`、`AddHostGuideView.swift`、`HostsModel.swift`;`src/PurrdrAgentFeatures/HostErrorText.swift`。
- 測試:`tests/PurrdrFeaturesTests/SettingsRouteTests.swift`、`SettingsFlowTests.swift`、`TopNavigationModelTests.swift`、`PushRouteEventTests.swift`;`tests/PurrdrUITests/HostsUITests.swift`、`HostMenuUITests.swift`。
- 文件:`docs/adr/0025-settings-tab-and-inline-buttons.md`、`DESIGN.md`、`GLOSSARY.md`、`AGENTS.md`、`docs/research/settings-ia-and-inline-buttons.md`。
