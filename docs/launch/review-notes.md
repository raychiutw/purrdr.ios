# App 審查備註(#36)

App Store Connect → 版本 → App 審查資訊 →「備註」(上限 4,000 字元)。下方英文段落直接貼上;中文是對照與依據。

**每次送審前核對**:內容必須和送審 build 的 Demo 一致(#36 驗收條件)。Demo 改了(`src/PurrdrDemo/`、`AGENTS.md`「Demo 主機」一節),這份要一起改;
核對方式是在模擬器以 Demo 模式手動走一遍，看畫面是否仍對得上下面每一項。最後核對:2026-11-29,對照 0.55.1(尚未在模擬器實走,見 `submission-0-55-1.md`)。

「登入資訊」:**不需要示範帳號**(勾「不需要登入」)。聊天、終端機與 Demo 不需要帳號;通知需要的會員用 Sign in with Apple 或 Google 自行建立(免費)。

## 貼到 App Store Connect 的備註(English)

0.55.1 起的版本(Purrdr Plus 編譯開關 Release = NO,第一版不附訂閱商品)。備註裡**不提訂閱、付費牆、主機同步**(上架版沒有這些畫面;提了會與實際不符)。

```
Purrdr is a client for herdr, an open-source tool that runs AI coding agents (such as Claude Code and Codex) on the user's own computer. The app connects directly to that computer over SSH (Tailscale SSH or OpenSSH), or over HTTPS inside the user's Tailscale network through the free, open-source Purrdr host service the user installs on that computer (https://raychiutw.github.io/purrdr/host-service/), to read agent conversations, answer agent questions, and open a terminal. It needs the user's own computer running herdr, so we built a Demo Mode into the app for review. Demo Mode is simulated entirely inside the app: it connects to nothing, and the same Demo Mode ships in the release build.

No sign-in or test account is needed to review the app. Everything in Demo Mode works without an account.

HOW TO OPEN DEMO MODE
There are two entry points. (1) On first launch a Welcome screen appears: tap the text link "Start Demo Mode" under "Add Host". (2) Otherwise: tap the account button at the top right, then turn on "Demo Mode" (first row under General) and confirm. While Demo Mode is on, only sample hosts are shown, and a "Demo Mode · End Demo" button sits above the tab bar on every tab; tap it and confirm to leave (the same switch in the account screen also ends it).

WHAT YOU CAN TRY IN DEMO MODE
1. Chats tab: three sample workspaces. "weather-app" (Claude Code) needs you, "notes" (Codex) is working, "ledger" (Claude Code) is done. Two more sample hosts appear: "Studio Mac" (same sample agents, labeled with its name) and "Build Box" (always offline, to show the offline state with Try Again).
2. Open "weather-app": the agent asks to run a command ("Do you want to proceed?"). Tap an answer; the agent becomes done.
3. Open "ledger" and send any message; the agent replies that this is Demo Mode. Scroll up to see a finished subagent card. The chat has no title bar; a usage ring at the top right opens the usage and context panel.
4. In "ledger", send "ask me" for two multiple-choice questions, "trust" for a folder trust prompt, or "!git status" for a shell output block. Type "/" for the command menu; "/model" and "/effort" open pickers.
5. Open "notes" to see the Codex agent writing live; stopping it (Esc) makes it done.
6. Terminal: in a chat, tap the "..." menu at the top right and choose "Pane Terminal" (an echo shell, prompt "demo@purrdr"). The Hosts tab > a host > Login Shell also works, and the Files tab browses sample folders.
7. Hosts tab: the sample host's page shows connection status and tools.
Things Demo Mode cannot do, by design: start new chats or create workspaces (it shows "The Demo host can't start new chats. Add your own host to try this."), and send notifications.

NOTIFICATIONS AND ACCOUNT (OPTIONAL, FREE)
Chat, the terminal, and Demo Mode never need an account. Push notifications (when an agent needs you) need a free member account: account button > sign in with Sign in with Apple (Google sign-in is also offered). The notification switch is on a real host's page in the Hosts tab ("Host Notifications"), because it installs a small plugin on that host, so it cannot be tried in Demo Mode. Without an account, that row shows "Sign-In Required". This version has no in-app purchases or subscriptions.
Account deletion: account button > "Delete Member" at the bottom of the account page.

WHY A REAL HOST IS NEEDED
Everything except Demo Mode talks to the user's own computer over SSH or the host service's HTTPS address in the user's tailnet; there is no Purrdr server in that path. Conversations and terminal sessions never pass through our servers, so we cannot provide a shared test computer.

Contact: lean.lean@gmail.com
```

## 中文對照與依據

| 備註內容 | 依據(送審前逐項確認) |
|---|---|
| 不需要登入或示範帳號 | 聊天、終端機、Demo 都不需帳號;只有通知需要會員(`HostAccountRequirement`:`.notifications` 要 `phase != .signedOut`) |
| Demo 入口只有兩處:導覽頁文字連結「Start Demo Mode」、帳號與設定「General」第一列「Demo Mode」開關(開啟前確認) | `WelcomeView`(`welcome.demo`)、`DemoModeSettingsSection`(`settings.demoMode`);`DemoModeUITests.testNoLegacyDemoEntryPoints`、`DailySmokeUITests.testWelcomeNoHostsGuideAndDemo` |
| Demo 中只有範例主機;每個 tab 都有「Demo Mode · End Demo」膠囊(tab 膠囊上方),確認後結束;沒有已存主機時結束回導覽頁 | `DemoExitAccessory`(`demo.exit`,`tabViewBottomAccessory`)、`HostsModel.isDemoMode`、`TopNavigationModel.endDemoMode`;`DemoModeUITests.testWelcomeLinkEntersDemoAndExitReturnsToWelcome`、`testExitWithRealHostReturnsToChatsAndBringsHostsBack` |
| 三個 workspace(weather-app 需要你、notes 工作中、ledger 完成);Studio Mac 與一律離線的 Build Box | `AGENTS.md`「Demo 主機」;`DemoCompanionHost`、`DemoUnreachableChannel` |
| weather-app 的 Bash 權限提示;送任何訊息得固定回覆;subagent 卡 | `DemoAnswers`、`DemoTranscripts` |
| 聊天沒有標題、右上用量環開用量與 Context 面板 | `DailySmokeUITests.testListAndChat`(「用量環與「⋯」」步驟:`conversation.usage` → `conversation.panel`、`usage.sheet.context`);CHANGELOG 0.55.1「聊天畫面頂端不再有標題」 |
| `ask me`、`trust`、`!git status`、`/`、`/model`、`/effort` | `DemoAnswers`、`DemoSlash`、`DemoTranscripts.reply` |
| notes 即時預覽,Esc 後完成 | `DemoAnswers`(`w3:p1`) |
| 終端機在聊天「⋯」→「Pane Terminal」;Login Shell 在主機首頁;Files 是 tab | `ConversationMoreMenuPlan.Item.terminal`(`terminal.open`)、`HostOverviewView`(「Login Shell」)、`TopLevelTab.files`;`DailySmokeUITests`「終端機」步驟 |
| Demo 主機首頁只有狀態、用量、工具,沒有通知區 | `HostHomeLayout.sections`(`overview.status == .demo` 只回 `.status`、`.usage`、`.tools`) |
| Demo 不能開新聊天、不能推播 | `NewChatModel`、`DemoHost.unsupportedMessage`、`HostPushSupport.demoHost` |
| 通知在主機 tab 的主機首頁(不在帳號頁);沒登入顯示「Sign-In Required」 | `HostNotificationsSection`、`HostHomeSections.swift`;`DailySmokeUITests.testStoreBuildAccount`(`account.notifications` 不存在) |
| 上架版沒有 Plus 卡、主機同步、付費牆、訂閱 | `PlusAvailability.assemble`(關閉時 `plus`、`hostSync` 為 `nil`);`scripts/plus-enabled.sh Release` 印 `NO`;CI `plus-flag`;`DailySmokeUITests.testStoreBuildAccount`(`-uiTestingPlusOff`) |
| Sign in with Apple 與 Google | `AccountEntryViews`、`MemberView`、`GoogleSignIn.swift`(Guideline 4.8:有提供 Sign in with Apple) |
| 刪除會員在帳號頁最下面 | `MemberView`(`member.delete`、「Delete Member」) |

## 送審前的前提(否則審查會卡在登入或訂閱)

- 後台已部署，`BackendConfiguration.baseURL`、Google client ID 已換成真值(`raychiutw/purrdr.server` 的 `README.md`「上線前要填的東西」)。否則 Sign in with Apple 會顯示連線錯誤，審查員無法測訂閱。
- **第一版不附訂閱商品**:版本頁不要勾選任何訂閱或 App 內購買(Release 的 Purrdr Plus 編譯開關 = NO,畫面沒有付費牆);訂閱商品、「付費 App」合約與 App Store Server Notifications 等到開放 Plus 時再處理(checklist 5.6)。
- 隱私權政策與支援頁已發佈到 `https://raychiutw.github.io/purrdr/`(已完成);聯絡信箱 lean.lean@gmail.com(網站與備註最後一行)。
- 選填：附一段真實主機的錄影(推播),放在「附件」;審查員無法自己架主機時有助於理解推播。
