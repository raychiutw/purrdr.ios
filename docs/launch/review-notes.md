# App 審查備註(#36)

App Store Connect → 版本 → App 審查資訊 →「備註」(上限 4,000 字元)。下方英文段落直接貼上;中文是對照與依據。

**每次送審前核對**:內容必須和送審 build 的 Demo 一致(#36 驗收條件)。Demo 改了(`src/PurrdrDemo/`、`src/PurrdrDemo/DemoHost.swift`),這份要一起改;
核對方式是在模擬器以 Demo 模式手動走一遍，看畫面是否仍對得上下面每一項。最後核對:2026-12-05,0.56.0 整合分支在 iPhone 17 模擬器以暫時的 XCUITest 照備註逐步走過(推播、即時動態、小工具與 Apple 登入不在 Demo,未走)。

「登入資訊」:**不需要示範帳號**(勾「不需要登入」)。聊天、終端機與 Demo 不需要帳號;通知需要的會員用 Sign in with Apple 或 Google 自行建立(免費)。

## 貼到 App Store Connect 的備註(English)

0.55.1 起的版本(Purrdr Plus 編譯開關 Release = NO,第一版不附訂閱商品)。備註裡**不提訂閱、付費牆、主機同步**(上架版沒有這些畫面;提了會與實際不符)。

```
Purrdr is a client for herdr, an open-source tool that runs AI coding agents (such as Claude Code and Codex) on the user's own computer. The user installs the free, open-source Purrdr host service on that computer (https://raychiutw.github.io/purrdr/host-service/); the app reaches it over HTTPS inside the user's Tailscale network or over SSH (and can install it over SSH after the user agrees), to read agent conversations, answer approvals and questions, and open a terminal. Because this needs the user's own computer, we built a Demo Mode for review. It is simulated entirely inside the app, connects to nothing, and ships in the release build.

No sign-in or test account is needed to review the app.

HOW TO OPEN DEMO MODE
(1) On first launch, tap "Start Demo Mode" under "Add Host" on the Welcome screen. (2) Otherwise: Settings tab > Demo Mode, turn it on and confirm. While on, only sample hosts are shown and a "Demo Mode · End Demo" button sits above the tab bar; tap it and confirm to leave.

WHAT YOU CAN TRY IN DEMO MODE
1. Chats tab: three sample workspaces. "weather-app" (Claude Code) needs you, "notes" (Codex) is working, "ledger" (Claude Code) is done. Two more sample hosts appear: "Studio Mac" and "Build Box" (always offline).
2. Open "weather-app": it has a finished subagent card (tap to expand) and an approval card for a command. Tap "Allow Once" or "Deny".
3. Open "ledger" and send "show preview": the reply shows a table, highlighted code, math, a Mermaid diagram, and an HTML block you can preview. Scroll up and down; select text across paragraphs.
4. In "ledger", send "ask one" (one question), "ask many" (several, with multiple choice), or "ask race" (the computer answers first). Also try "!git status" (shell output), "/" (command menu), "/model" and "/effort". The ring at the top right opens usage and context. Last, send "trust" and then any other message: the app says the agent is waiting and shows the folder trust prompt.
5. Open "notes" to see the Codex agent writing live; tap "Stop Codex" to stop it (it becomes idle).
6. Terminal: in a chat, tap the terminal button at the top right (an echo shell). Settings tab > a host > Login Shell also works. The Files tab browses sample folders.
7. Settings tab: the sample host "Demo", and "Usage on All Hosts" (sample usage, one row per account).
Not possible in Demo Mode: creating a new workspace (the app says so), and notifications.

NOTIFICATIONS AND ACCOUNT (OPTIONAL, FREE)
Chat, the terminal, and Demo Mode never need an account. Push notifications, the Live Activity and the widget updates sent while the app is closed need a free member account: Settings tab > account card > Sign in with Apple (Google is also offered). Notifications are turned on per host (Settings tab > a real host > Host Notifications), so they cannot be tried in Demo Mode. This version has no in-app purchases or subscriptions.
Optional message preview: in Settings tab > a real host > Host Notifications, "Show Message Preview" (off by default, asks for confirmation) makes the Finished and Needs You notifications show the start of the agent's last reply. That text goes through the Purrdr server and Apple's push service and is not stored. It needs a real host, so it cannot be tried in Demo Mode.
Account deletion: Settings tab > account card > "Delete Member" at the bottom.

PRIVACY
Conversations and terminal sessions go only between the device and the user's computer; there is no Purrdr server in that path, so we cannot provide a shared test computer. The one exception is an optional "Relay Mode" connection method that is hidden unless we enable it for a member account (so it does not appear for reviewers): content then passes through our relay service, but it is end-to-end encrypted between the app and the host service, so the relay and our backend only carry ciphertext and cannot read it. The relay sees only connection metadata (an anonymous member ID, a random room ID, a device code, and per-day message counts); our backend also keeps the relay pairing key's hash and the host's display name. The host service keeps no copy of conversations. Only an HTML preview that references them loads from jsDelivr, cdnjs, unpkg or Google Fonts.

Contact: lean.lean@gmail.com
```

## 中文對照與依據

| 備註內容 | 依據(送審前逐項確認) |
|---|---|
| 每台主機都要主機服務;SSH 可代裝(要同意) | ADR-0018;`HostServiceInstallView` |
| 不需要登入或示範帳號 | 只有通知需要會員(`HostAccountRequirement`) |
| Demo 入口:導覽頁「Start Demo Mode」、設定 tab →「Demo Mode」 | `WelcomeView`(`welcome.demo`)、`DemoModeSettingsSection`;`DemoModeUITests`、`DailySmokeUITests.testWelcomeNoHostsGuideAndDemo` |
| 「Demo Mode · End Demo」膠囊 | `DemoExitAccessory`(`demo.exit`);`DemoModeUITests` |
| 三個 workspace、Studio Mac、Build Box | `src/PurrdrDemo/`(`DemoHost`、`DemoCompanionHost`) |
| weather-app 的 subagent 卡與核准卡(Allow Once／Deny) | `DemoAgentRequests`;`DailySmokeUITests.testListAndChat`、`DemoAgentRequestsTests` |
| `show preview` 的表格、上色、數學式、Mermaid、HTML | `DemoTranscripts.previewReply`;`DemoRichContentTests`。畫面呈現 2026-12-05 走查過(沒有常駐 UI 測試) |
| `ask one`／`ask many`／`ask race` | `DemoAgentRequests.openScenario`;`DemoAgentRequestsTests` |
| `!git status`、`/`;`trust` 後再送一則才出現提示;`/model`、`/effort` 開模型控制項 sheet | `DemoAnswers`、`DemoTranscripts.reply`;`DemoAnswerTests`、`ConversationModelCommandTests` |
| notes 即時預覽,按停止後變閒置 | `DemoAnswers`(`w3:p1`) |
| 聊天右上終端機按鈕;主機頁 Login Shell;Files tab | `PaneTerminalButton`、`HostOverviewView`;`DailySmokeUITests` |
| 所有主機用量(範例) | `SettingsTab`(`hosts.allUsage`)、`CrossHostUsageModel.demoSamples` |
| Demo 不能建新 Workspace(既有 Workspace 可加 Tab)、不能推播 | `NewChatModel`、`HostPushSupport.demoHost` |
| 通知在主機詳細頁;即時動態與小工具只放 Agent 種類、狀態、主機名稱 | `HostNotificationsSection`、`LiveActivity.swift` |
| 上架版沒有訂閱與主機同步 | `PlusAvailability.assemble`;`scripts/plus-enabled.sh Release` 印 `NO` |
| 刪除會員在帳號頁最下面 | `MemberView`(`member.delete`) |
| CDN 只有 HTML 預覽引用時 | `HTMLPreviewPolicy.allowedHosts` |
| 中繼模式只有已綁定自己 Cloudflare 帳號的會員看得到(審查員預設看不到);內容端對端加密、中繼只經手密文;中繼資料如實揭露 | `MemberModel.relayModeAvailable`(`GET /v1/members/me/relay-binding`);purrdr.server ADR-0021;`privacy-labels.md`「中繼模式更新」 |

## 送審前的前提(否則審查會卡在登入或訂閱)

- 後台已部署，`BackendConfiguration.baseURL`、Google client ID 已換成真值(`raychiutw/purrdr.server` 的 `README.md`「上線前要填的東西」)。否則 Sign in with Apple 會顯示連線錯誤，審查員無法測訂閱。
- **第一版不附訂閱商品**:版本頁不要勾選任何訂閱或 App 內購買(Release 的 Purrdr Plus 編譯開關 = NO,畫面沒有付費牆);訂閱商品、「付費 App」合約與 App Store Server Notifications 等到開放 Plus 時再處理(checklist 5.6)。
- 隱私權政策與支援頁已發佈到 `https://raychiutw.github.io/purrdr/`(已完成);聯絡信箱 lean.lean@gmail.com(網站與備註最後一行)。
- 選填：附一段真實主機的錄影(推播),放在「附件」;審查員無法自己架主機時有助於理解推播。
