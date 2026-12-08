# 設定畫面移除的說明文字(留存清單)

spec #1152、票 #1153(格式與守門)、#1154(逐頁清理)。設定畫面預設不放說明文字;被移除的文案在這裡留存,日後要找得回來。

## 格式

- 一條文案一列,四欄:原文(en)、原文(zh-Hant)、原位置、處置。
- **原文**照 String Catalog 的 key 與 zh-Hant 原樣抄(含格式符號 `%@`),不改寫。
- **原位置**寫「檔名:區塊或識別碼」,例如 `HostUsageSection.swift:用量區 footer`;行號會過期,不寫。
- **處置**只有兩種,`SettingsHelpCopyGuardTests` 會檢查格式:
  - `刪除`:移除、不進說明頁。
  - `進說明頁:<主題>`:改由「!」鈕開出,`<主題>` 是 `HelpTopic` 的 case 名稱(例如 `進說明頁:usageReading`),該主題必須存在。
- 準則 (b) 法規必須就地揭露、(c) 主機上要做的步驟 **原位保留**,不進這份清單,也不進說明頁。保留時在該行寫 `// help:exempt <原因>`。
- 移除文案的同一個 PR 要:把這裡補上、跑 `scripts/strings.sh sync` 清掉不再用的 String Catalog key、把 `SettingsHelpCopyGuardTests.baseline` 對應頁面的數字調低。

## 清單

#1154 逐頁掃描設定 tab、主機詳細頁與子頁、帳號、Plus 的 `footer:` 與灰色說明文字。下表是被移除的文案;**保留**的(狀態與錯誤文字、停用原因、(b) 法規揭露、(c) 主機上的步驟)不在表內,各在該行寫 `// help:exempt <原因>`,`SettingsHelpCopyGuardTests.baseline` 已清空。

「進說明頁」的主題內容把原文拆成一句一段(措辭小幅調整,見 `HelpTopic.swift`);其餘條目是照原樣刪除。

| 原文(en) | 原文(zh-Hant) | 原位置 | 處置 |
| --- | --- | --- | --- |
| To manage the devices that get notifications, open Account. | 要管理收通知的裝置，請到「帳號」。 | GeneralSettingsPages.swift:通知頁「主機」區 footer | 刪除 |
| Automatic follows your device’s Light or Dark setting. | 「自動」跟著裝置的深淺色設定。 | GeneralSettingsPages.swift:外觀頁 footer | 刪除 |
| After you send, the message waits this long so you can undo it. | 送出後訊息會先等這段時間，讓你可以撤回。 | GeneralSettingsPages.swift:聊天與輸入頁「Undo Send」footer | 刪除 |
| Turned-on Agents show their usage and can start new chats on this host. When you add a host, Purrdr finds the Agents on it. You can also turn on one it didn’t find. | 開啟的 Agent 會顯示用量，也能在這台主機開新聊天。新增主機時，Purrdr 會找出主機上的 Agent；沒找到的也可以自己打開。 | HostAgentPages.swift:Agent 清單頁 footer | 刪除 |
| Purrdr tests the connection before saving the host. | Purrdr 會先測試連線，再儲存主機。 | HostEditorView.swift:連線測試區 footer | 刪除 |
| Choose how Purrdr connects, then fill in the connection details. | 先選連線方式，再填連線資料。 | HostEditorView.swift:連線方式區 footer | 刪除 |
| Leave Session blank unless this host runs more than one herdr session. | 除非這台主機執行多個 herdr session，否則 Session 留空即可。 | HostEditorView.swift:進階區 footer | 刪除 |
| The key stays on this device and never leaves it. Follow the steps above to let this device in. | 金鑰只留在這支裝置，不會離開。照上面的步驟讓這支裝置登入。 | HostEditorView.swift:登入區 footer(裝置金鑰) | 刪除 |
| Paste the private key file you use to sign in to that host. Keys with a passphrase aren’t supported. The key stays on this device. | 貼上你用來登入那台主機的私鑰檔。不支援設了密碼的金鑰。金鑰只留在這支裝置。 | HostEditorView.swift:登入區 footer(匯入金鑰) | 刪除 |
| The password stays on this device. | 密碼只留在這支裝置。 | HostEditorView.swift:登入區 footer(密碼) | 刪除 |
| Leave blank to keep the saved key. | 留白即保留已儲存的金鑰。 | HostEditorView.swift:匯入金鑰欄位下方灰字 | 刪除 |
| Tailscale knows it’s you, so no password or key is needed. | Tailscale 認得你，不需要密碼或金鑰。 | HostEditorView.swift:連線詳細區 footer(Tailscale SSH) | 刪除 |
| On the host, install the Purrdr host service and run the command below. Then scan the QR code it shows. Login Shell and Files aren’t available this way. | 在主機上安裝主機服務，並執行下面的指令，再掃描它顯示的 QR code。這種連線方式沒有登入 Shell 與檔案。 | HostEditorView.swift:連線詳細區 footer(HTTPS);主機上的步驟保留,只拿掉最後一句「沒有登入 Shell 與檔案」 | 刪除 |
| Company devices may flag a long encrypted connection to another country. Ask your IT team first. | 公司裝置的監控可能標記這條長時間連到海外的加密連線，請先問 IT | HostEditorView.swift／RelayActivationSection.swift:中繼模式 footer(三處) | 進說明頁:relayMonitoring |
| Notifications show only the workspace name unless you turn on message preview. On Windows hosts, notifications may be delayed. | 除非開啟通知內容，否則通知只會顯示 Workspace 名稱。Windows 主機的通知可能會延遲。 | HostHomeSections.swift:主機通知區 footer | 進說明頁:notificationPrivacy |
| Finished and Needs You notifications show the start of the agent’s last reply. | 「完成」與「需要你」的通知會顯示 Agent 最後回覆的開頭。 | HostHomeSections.swift:通知顯示內容區 footer | 進說明頁:notificationPrivacy |
| Keep at least one. To get none, turn off notifications for this host. Devices that get notifications are managed in your account. | 至少要留一種。要完全不收通知,請關閉這台主機的通知。收通知的裝置在帳號頁管理。 | HostHomeSections.swift:通知種類區 footer | 刪除 |
| Includes the address and account. Passwords and keys are never shared. | 包含位址與帳號。絕不分享密碼與金鑰。 | HostShareView.swift:分享主機 QR code 區 footer | 進說明頁:hostSharing |
| You can remove it later from the host page. | 之後可以在主機頁移除。 | HostServiceInstallView.swift:主機服務安裝同意頁 footer | 刪除 |
| Your hosts’ names, addresses, accounts, and icons sync to your other devices through your Purrdr member account. Passwords and keys never leave this device. Requires Purrdr Plus. | 主機的名稱、位址、帳號與圖示會透過你的 Purrdr 會員同步到你的其他裝置。密碼與金鑰永遠不會離開這台裝置。需要 Purrdr Plus。 | MemberView.swift:帳號頁主機同步區 footer(`HostSyncRows.footer`) | 進說明頁:hostSync |
| Turn this on to see live status and approve requests from your phone for Codex chats you start in Purrdr. For now this only works on Mac hosts. | 開啟後，在 Purrdr 開的 Codex 聊天會顯示即時狀態，也能用手機核准。目前只有 Mac 主機有效。 | CodexPaneTitleSection.swift:Codex 標題設定區 footer(未開啟) | 刪除 |
| Codex chats you start in Purrdr show live status and can be approved from your phone. Restoring removes only what Purrdr added. For now this only works on Mac hosts. | 在 Purrdr 開的 Codex 聊天會顯示即時狀態，也能用手機核准。還原只會移除 Purrdr 加的項目。目前只有 Mac 主機有效。 | CodexPaneTitleSection.swift:Codex 標題設定區 footer(已開啟) | 刪除 |
| Turn this on to answer Claude Code’s questions and approve its requests from your phone. | 開啟後，就能用手機回答 Claude Code 的提問、核准它的要求。 | ClaudeHooksSection.swift:Claude Code hook 區 footer(未開啟) | 刪除 |
| Turn this on to approve or deny Antigravity’s commands from your phone. | 開啟後，可以在手機上允許或拒絕 Antigravity 的指令。 | AntigravityHooksSection.swift:手機核准區 footer(未開啟) | 刪除 |
| Chat, terminal, and host management don’t need a member account. | 聊天、終端機與主機管理不需要會員。 | AccountEntryViews.swift:登入或加入會員選擇頁 footer | 刪除 |
| If this email already belongs to a member, you’ll be signed in to that member. | 同一個 email 已經是會員時,會直接登入那個會員。 | AccountEntryViews.swift:加入會員頁底部灰字 | 刪除 |
| After you sign in, you go straight to Account. | 登入後直接回到帳號頁。 | AccountEntryViews.swift:登入頁底部灰字 | 刪除 |
| The key stays on this device and never leaves it. Add its public key to each host you sign in to. | 金鑰只留在這支裝置，不會離開。請把它的公鑰加到你要登入的每台主機。 | DevicePublicKeyView.swift:公開金鑰頁 footer | 刪除 |
| Chat, terminal, and the Demo host don’t need a subscription. | 聊天、終端機與 範例主機不需要訂閱。 | PlusView.swift:Plus 功能區 footer | 刪除 |
| You can remove it later. Other agents on this host are set up the same way without asking again. | 你之後可以移除。這台主機上的其他 Agent 會用同樣方式設定，不會再詢問。 | AgentIntegrationViews.swift:Agent 設定同意頁 footer | 刪除 |
| This is set on the host and can’t be changed here. | 這是在主機上設定的，無法在這裡更改。 | PermissionModeSection.swift:核准政策區 footer | 刪除 |
| Email addresses stay on this device. The same account on several hosts is shown once. | 電子郵件只留在這支裝置上。同一個帳號在多台主機上只列一次。 | CrossHostUsageView.swift:顯示電子郵件區 footer | 刪除 |
| Uses no tokens or data · Refreshes automatically while open | 不耗 token 與傳輸 · 畫面開著時自動重整 | HostUsageSection.swift:用量區 footer(查詢方式,自動更新) | 進說明頁:usageReading |
| Uses data, not tokens · Pull down to check again | 需要傳輸、不耗 token · 下拉才重新查詢 | HostUsageSection.swift:用量區 footer(查詢方式,下拉更新) | 進說明頁:usageReading |
| Tap a device to rename it or turn off its notifications without signing it out. Turning off a device stops its notifications from every host, even if it’s lost. | 點一下裝置可以重新命名,或只關閉它的通知(不會登出)。關閉後,那支裝置不再收到任何主機的通知,遺失的裝置也一樣。 | PushDevicesSection.swift:通知裝置頁 footer | 進說明頁:pushDevices |
| Chat and terminal don’t need a member account or subscription. | 聊天與終端機不需要會員或訂閱。 | MemberView.swift:帳號頁 Purrdr Plus 區 footer | 刪除 |
| Signing out another device means it has to sign in again. To sign out this device, use Sign Out on the account page. | 登出其他裝置後,它需要重新登入。要登出這支裝置,請用帳號頁的「登出」。 | MemberView.swift:登入裝置頁 footer | 刪除 |
| Keep at least one sign-in method. Adding or removing one asks you to confirm it’s you. | 請至少保留一種登入方式。新增或移除都會要求確認是你本人。 | MemberView.swift:登入方式頁 footer | 刪除 |
| You’ll confirm it’s you before the members are combined. | 合併前會先確認是你本人。 | MemberView.swift:合併會員頁 footer | 刪除 |
