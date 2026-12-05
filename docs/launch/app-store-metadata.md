# App Store 中繼資料(#36)

App Store Connect → App → App Store 頁(各語言)。字數以字元計，限制依 App Store Connect 的欄位上限;字數都以 Python `len()` 實際算過。
**2026-11-29 起對照 0.55.1(第一版不附訂閱商品,Purrdr Plus 編譯開關 Release = NO)**:描述不再提訂閱,改寫成免費的通知;重新核對見 `submission-0-55-1.md`。

共通設定：

| 欄位 | 值 | 備註 |
|---|---|---|
| Bundle ID | `com.raychiu.purrdr` | |
| SKU | 建議 `purrdr-ios-20261116` | 建立後不能改 |
| 主要語言 | English (U.S.) | 開發語言是英文;另加繁體中文 |
| 主要類別 | 開發者工具(Developer Tools) | 與 Info.plist 的 `LSApplicationCategoryType = public.app-category.developer-tools` 一致 |
| 次要類別 | 生產力工具(Productivity) | |
| 隱私權政策網址 | `https://raychiutw.github.io/purrdr/privacy/` | 與 `PurrdrLinks.privacyPolicy` 相同 |
| 支援網址 | `https://raychiutw.github.io/purrdr/support/` | 與 `PurrdrLinks.support` 相同 |
| 行銷網址(選填) | `https://raychiutw.github.io/purrdr/` | |
| 授權合約 | Apple 標準 EULA | 與 `PurrdrLinks.termsOfUse` 一致;描述最後也放連結(自動續訂訂閱的要求) |
| 版權 | `2026 <要顯示的名稱>` | 由人工決定 |
| 供應地區 | 147 個地區：**排除歐盟 27 國與中國大陸**(2026-11-16 已在 App Store Connect 設定) | 歐盟：數位服務法(DSA)要求公開貿易商(trader)身分與聯絡資料，個人開發者暫不申報;中國大陸：上架需 ICP 備案(工信部)。之後要開放時重新評估 |

關鍵字不重複名稱與副標已有的字(Apple 會一起索引):agent、chat、coding、SSH、HTTPS。
**不放其他公司的商標**(審查規範 2.3.7):關鍵字不用 Claude、Codex、Tailscale;描述中以「相容」的方式提及。

---

## English (U.S.)

**Name**(18/30)

```
Purrdr: Agent Chat
```

**Subtitle**(30/30)

```
Coding agents via SSH or HTTPS
```

**Promotional Text**(167/170,之後可隨時改、不用送審)

```
Your coding agents, in your pocket. See which agents need you, answer questions, and open a terminal — straight to the host service on your computer over SSH or HTTPS.
```

**Keywords**(97/100)

```
herdr,terminal,ai,remote,developer,cli,prompt,shell,tmux,pane,workspace,llm,devtools,server,linux
```

**Description**

```
Purrdr lets you read, answer, and steer the coding agents that herdr runs on your computer — and open a terminal into it — from your iPhone or iPad.

SEE EVERY AGENT AT A GLANCE
One list for all your hosts and workspaces: which agents are working, which are done, and which are waiting for you.

ANSWER WITHOUT GOING BACK TO YOUR DESK
Reply to questions and permission prompts right in the chat. Send prompts, slash commands, ! shell commands, and photos. Follow subagents and long-running work as it happens.

A REAL TERMINAL WHEN YOU NEED ONE
Open a full terminal into any pane, or a login shell on the host.

YOUR COMPUTER, YOUR CONNECTION
Purrdr connects straight to your computer over SSH or HTTPS, through the free, open-source Purrdr host service you install there (over SSH, the app can install it after you agree). Conversations, terminal sessions, and images never pass through our servers. SSH keys are created in your device’s Secure Enclave and never leave it. No account needed for chat and the terminal.

WORKS WITH YOUR SETUP
macOS, Linux, and Windows hosts. Works with Claude Code, Codex, and other agents running in herdr 0.9.5 or later.

TRY IT FIRST
No host yet? The built-in Demo Mode has sample hosts and conversations, so you can try every screen before connecting your own computer.

NOTIFICATIONS (OPTIONAL, FREE)
Get a notification when an agent needs you or finishes. Sign in with Apple or Google to turn it on for each host. Chat, the terminal, and Demo Mode never need an account.

Privacy Policy: https://raychiutw.github.io/purrdr/privacy/
Terms of Use: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/

Purrdr is an independent app and is not affiliated with herdr, Anthropic, OpenAI, or Tailscale.
```

---

## 繁體中文

**名稱**(18/30)

```
Purrdr: Agent Chat
```

**副標題**(21/30)

```
隨身回覆電腦上的 coding agent
```

**推廣文字**(104/170)

```
把電腦上的 coding agent 帶在身上：一眼看出哪個 Agent 在等你，直接回答提問、送 prompt,或開終端機進電腦。經 SSH 或 HTTPS 直連你電腦上的主機服務，對話不經過我們的伺服器。
```

**關鍵字**(67/100)

```
herdr,終端機,AI,遠端,開發者,程式設計,指令,提示詞,伺服器,推播,工作區,命令列,shell,linux,mac,開發工具
```

**描述**

```
Purrdr 讓你在 iPhone 與 iPad 上，看、回覆、操作電腦上由 herdr 管理的 coding agent,也能直接開終端機進那台電腦。

所有 Agent 一目瞭然
所有主機與 workspace 一個列表：哪個 Agent 在工作、哪個做完了、哪個在等你。

不用回到電腦前也能回答
在聊天裡直接回答 Agent 的提問與權限確認。送 prompt、slash 指令、! shell 指令與照片;subagent 與長時間的工作也能即時追蹤。

需要時就有真正的終端機
任何 Pane 都能開完整的終端機，也能開主機的登入 shell。

你的電腦、你的連線
Purrdr 經 SSH 或 HTTPS 直接連到你的電腦;電腦要裝免費、開源的 Purrdr 主機服務(經 SSH 加入時，App 會在你同意後代為安裝)。對話、終端機與圖片都不經過我們的伺服器。SSH 金鑰在裝置的 Secure Enclave 產生，永不離開裝置。聊天與終端機不需要帳號。

配合你現有的環境
支援 macOS、Linux 與 Windows 主機。相容在 herdr 0.9.5 以上執行的 Claude Code、Codex 等 Agent。

先試再說
還沒有主機?內建的 Demo 模式有範例主機與範例對話，接上自己的電腦前就能試遍每個畫面。

通知(選用，免費)
Agent 需要你或完成時收到通知。用 Sign in with Apple 或 Google 登入後，可以逐台主機開啟。聊天、終端機與 Demo 模式不需要帳號。

隱私權政策:https://raychiutw.github.io/purrdr/privacy/
使用條款:https://www.apple.com/legal/internet-services/itunes/dev/stdeula/

Purrdr 是獨立開發的 App,與 herdr、Anthropic、OpenAI、Tailscale 沒有關係。
```

---

## What's New(0.56.0)

App Store Connect → 版本 → 「此版本的新功能」(上限 4,000 字元)。白話、每則一行,不寫內部實作與 issue 編號。整理自 `CHANGELOG.md` 的 0.56.0。

### English (U.S.)

```
• Before you update: every host now needs the free Purrdr host service. The app asks you once per host and can install it for you.
• A new chat view: no jumping while you scroll back, selectable text, highlighted code, math, diagrams, HTML previews, and video.
• Approve Claude Code requests and answer its questions from your phone.
• Read and search chats you've seen while offline, and queue messages to send later.
• Usage across all your hosts, a Live Activity, and a Home Screen widget.
• The Hosts tab is now Settings, with your account, hosts, and app settings in one place.
```

### 繁體中文

```
• 更新前請注意:每台主機都要有免費的 Purrdr 主機服務。App 會逐台問你一次,並可代為安裝。
• 全新聊天畫面:往上讀不再跳動、文字可選取,直接顯示程式碼上色、數學式、圖表、HTML 預覽與影片。
• 在手機核准 Claude Code 的請求、回答提問。
• 離線可讀、可搜尋看過的聊天,訊息可以排隊稍後送出。
• 跨主機用量、即時動態與桌面小工具。
• 「主機」分頁改成「設定」,帳號、主機與 App 設定都在這裡。
```

## 截圖(1.12)

截圖在模擬器以 **Demo 模式**手動拍(#374 起 UI 測試不再拍截圖;模擬器一律用「iPhone 17」會是 6.3 吋,**要用 6.9 吋機型與 13 吋 iPad 的模擬器各拍一組**,不要自己縮放)。
需要的尺寸(Universal app,兩組都必填;其他尺寸由這兩組縮放;**上傳時以 App Store Connect 欄位提示的尺寸為準**):

| 裝置 | 尺寸(像素) | 張數 |
|---|---|---|
| iPhone 6.9 吋 | 1320 × 2868(也接受 1290 × 2796) | 1–10 張,每個語言(English、繁中)各一組 |
| iPad 13 吋 | 2064 × 2752(也接受 2048 × 2732) | 1–10 張,每個語言各一組 |

建議畫面(依 0.56.0 的 UI,Demo 模式;順序即上架順序,前三張最重要):

1. 聊天列表:三個範例 Agent,有「需要你」區段(第一張)。
2. weather-app 的權限提問卡(「Do you want to proceed?」)。
3. ledger 的對話:subagent 卡與回覆,右上角用量環。
4. 點用量環開出的用量與 Context 面板。
5. 輸入「/」的指令選單(或 `/model` 的選擇器)。
6. Pane 終端機(聊天「⋯」→「Pane Terminal」)。
7. 設定分頁的範例主機頁(連線狀態與工具)。
8. 聊天列表的多主機狀態(Studio Mac 與離線的 Build Box,列表下方「Build Box: …」)。
9. 導覽頁(Welcome:準備事項、Add Host、Start Demo Mode)。
10. (選填,要真實主機並登入帳號)主機頁的「Host Notifications」通知設定;Demo 模式的主機頁沒有這一區,只能在真實主機上拍。
iPad:同一組畫面,聊天分頁在寬視窗是三欄(列表、對話、面板),至少拍一張三欄;拍完檢查 Demo 結束膠囊沒有擋到內容(膠囊在浮動 tab 膠囊上方,**拍截圖時它會入鏡**,不想入鏡的畫面可改拍導覽頁)。

## 審查用的訂閱截圖

**第一版不附訂閱商品,略過。**日後開放 Purrdr Plus(checklist 5.6)時,每個訂閱商品送審要附一張付費牆截圖(App Store Connect → 訂閱 → 審查資訊);用 `PlusUITests` 打開的付費牆即可(UI 測試的替身商品與正式商品的名稱、價格、試用相同)。
