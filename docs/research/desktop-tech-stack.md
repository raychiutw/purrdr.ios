# Purrdr 桌面版技術棧:macOS(Intel 與 Apple 晶片)、Windows、Linux

研究日期:2026-12-22。唯讀研究:沒有改程式碼、沒有跑 build 或測試、**沒有實測任何 UI 框架**。版本與 issue 狀態都是當天查到的。

標記:

- 【一手】官方文件、官方 repo 原始碼、release notes、issue tracker。issue 內容是回報者的描述,不等於維護者已確認。
- 【repo】本專案原始碼或文件,格式 `repo/路徑:行號`;`ios/` 是 `purrdr.ios` 的 `master` @ `b519559c`,`host/` 是 `purrdr.host` 的 `master` @ `8883c51`。
- 【推論】由前兩者推得,沒有直接證據。
- 【查不到】查過但沒有可引用的來源,或這次沒有查。

## 結論

**推薦:全 Rust,UI 用 GPUI 加 gpui-kit,先通過下面的動工前驗證再定案。**

- 主機服務本來就是 Rust,協定型別、中繼與加密可以直接共用;UI 也用 Rust 就不必再維護一種語言的協定型別。
- 有一個很接近的先例:Sheprd 用 GPUI 做出 Herdr 的桌面 client,三個平台都出貨,macOS 是含 Intel 的 universal 版,含聊天、終端機、Mermaid 與數學式[S1][S2][S3]。
- 最大弱點也很明確:GPUI 還在 1.0 之前,IME 與無障礙都有開放中的問題[G1][G4]。Sheprd 有一個開放中的回報,正是 Windows 注音組字不顯示[S4]。

**備案:Electron 加同一份 Rust 核心。** 注音、文字選取、無障礙或 Linux 的驗證沒過時改用它。同類產品 Paseo、T3 Code、Orca 都用 Electron[P1][T1][O1]。代價是安裝檔與記憶體較大,並要多維護 TypeScript 介面與協定型別。

**不推薦:**

| 選項 | 一句理由 |
| --- | --- |
| Tauri 2 | 它在 macOS 與 Linux 用系統 WebKit;Paseo 與 OpenCode 都因 WebKit 的渲染差異等原因離開,CJK 輸入法與 Linux 顯示仍有開放中的問題 |
| Dioxus desktop | 同樣建在系統 WebView 上,有 Tauri 的 WebView 風險,周邊工具較少【推論】 |
| Slint | 長對話需要的富文字與跨段選取沒有找到現成元件;免費授權要求顯示署名 |
| egui | 官方自述介面仍會變動、每個版本都可能不相容,也說很長的捲動區會慢 |
| Iced | 官方自述是實驗性軟體;螢幕閱讀器支援的 issue 仍開放 |
| 各平台原生 UI 加 Rust 核心 | 品質上限最高,但等於維護三套聊天與終端機畫面 |
| Flutter、Compose Multiplatform | UI 不是 Rust;Flutter 正在淘汰 Intel Mac,Compose 桌面在 Linux 不支援無障礙 |
| 把現有 SwiftUI app 移到 Mac 當桌面版 | 只涵蓋 Mac,Windows 與 Linux 還是要另做一套 |
| Rune | OpenCode 剛換上的 Rust UI,repo 只有兩個月、仍是 pre-release;適合觀察 |

**什麼會改變結論:**

- 注音在 Windows 或 Linux 過不了驗證,而且不是自己的元件能修的 → 改 Electron。
- 螢幕閱讀器必須在首發就完整可用 → 傾向 Electron;GPUI 的可編輯文字欄位與裁切狀態仍有缺口[G4]。
- 只要先出 Mac,Windows 與 Linux 不急 → 改評估現有 SwiftUI 的原生 macOS 版,但 Intel 只能涵蓋四款機型(見「Intel Mac」)。
- 桌面版要和網頁版共用畫面 → 傾向 Electron。GPUI 雖能編成 WASM[G1],這次沒有評估它的網頁品質。
- 其實只需要 Herdr 的桌面 client,不需要 Purrdr 自己的體驗 → 先決定要不要做,因為 Sheprd 已經存在。

## 先釐清:桌面版有兩個角色

| 角色 | 怎麼連 | 對技術棧的影響 |
| --- | --- | --- |
| A. 連遠端主機的 client | HTTPS(可能是自簽憑證)、SSH 橋接、中繼 | 要能自訂 TLS 驗證、跑 Noise 握手、開 SSH 子程序 |
| B. 直接連同一台電腦的主機服務 | `127.0.0.1:47820` | 傳輸最簡單,但要處理安裝、啟動、更新主機服務 |

- 主機服務固定聽 `127.0.0.1`(預設 47820);執行 `purrdr https set` 後才另開對外的 TLS 埠(預設 47821),用自簽憑證並由 app 釘住公鑰指紋。【repo】`host/docs/adr/0036-host-service-tls-listener.md:7`
- SSH 的做法是在 SSH exec 裡跑 `purrdr-host-service bridge`,把 stdin、stdout 接到本機的主機服務,上面仍是同一份 WebSocket 協定。【repo】`host/host-service/service/src/host_bridge.rs:1-2`
- 所有主機都必須有主機服務。【repo】`ios/docs/adr/0018-host-service-required-for-all-connections.md`

**使用者決定(2026-12-22):桌面版是純 client,定位與手機 app 相同,只做角色 A。** 它會單獨安裝在沒有主機服務的電腦上,不偵測、不安裝、不更新本機的主機服務。角色 B 不做,下面保留分析供對照。

**使用者決定(2026-12-22):第一種實作的連線方式是中繼。** HTTPS 與 SSH 排在後面。

**使用者決定(2026-12-22):對象是現有的 Purrdr 手機使用者。** 不以搶 Sheprd 的使用者為目標,但可以參考 Sheprd 的做法。

**使用者決定(2026-12-22):功能以手機 app 為準,全部都要。** 包含新增主機(含部署中繼服務與主機設定)與新增連線方式,不要求使用者先用手機設定好。

**使用者決定(2026-12-22,第二輪):**

- 分批做、先給測試者,功能到齊才出正式版。順序:中繼連線、部署中繼與新增主機 → 聊天核心 → 終端機、檔案、用量、模型切換、主機設定 → HTTPS、SSH、新增連線方式、自動備援、登入 Shell。
- 會員只做登入,目的是推播通知;不做 Plus 與主機同步。
- 桌面版的通知與手機各自獨立。
- 掃 QR code 改為貼上配對連結;即時動態與桌面小工具改為系統匣圖示;不做 App 鎖。
- 可參考 Sheprd 並沿用片段(標註授權),但不以它的專案為基礎;畫面以 iPad 雙欄為底。
- 平台順序為 macOS(Apple 晶片與 Intel)、Windows、Linux;注音驗證一開始就三平台都做。
- 測試版可列出無障礙的已知缺口,正式版前再決定標準。
- 新開 `purrdr.desktop` repo,共用 crate 留在 `purrdr.host`。

**使用者決定(2026-12-22,第三輪):**

- 桌面版是獨立的通知裝置,有自己的每台主機開關與通知種類;手機與電腦各自通知,一邊處理完不會收掉另一邊。
- 關閉視窗縮到系統匣繼續收通知,選「結束」才真的關閉;登入電腦時自動啟動預設關,開通知時再問。
- 登入用 Apple 或 Google,經系統瀏覽器;不登入也能使用,只是收不到推播。登入與推播排在聊天核心之後的第 3 批。
- 帳號頁只有登入、登出、通知裝置清單、刪除會員。
- 從 GitHub Releases 發佈並內建自動更新,不上商店。Windows 測試版不簽章,正式版前再處理。
- 最舊支援的 macOS 先訂 14,以 Intel 實機確認。
- 推播管道:見第四輪,先不做。

**使用者決定(2026-12-22,第四輪):**

- **推播先不做**,後台網域也不換。程式執行中的通知仍由主機連線直接產生。登入原本只為了推播,所以登入與帳號頁也不做(使用者同日確認),桌面版完全不需要後台;第二、三輪與登入、通知裝置相關的決定因此作廢。
- 中繼被網路擋住時,先說明原因並建議換網路;HTTPS 與 SSH 完成後才有替代路徑。
- Intel 驗證用使用者的 iMac19,1(Core i5-8500,macOS 15.8.3)。它驗證的是 macOS 15,不是最低版本 macOS 14。
- 技術決策記在 [ADR-0039](../adr/0039-desktop-client-in-rust.md),狀態為提議。

### 推播管道與網路阻擋(2026-12-22 評估,只查文件與原始碼,未實測;目前不做,留作日後參考)

後台現況:只送 APNs(`server/src/push.ts:76`),登入的 `platform` 只收 ios、android(`server/src/tokens.ts:58-63`),topic 固定是 iOS 的 bundle id(`server/src/apns.ts:53`)。任何方案都要改後台。

| 管道 | 網路需求 | 平台 | 評估 |
| --- | --- | --- | --- |
| APNs | 連 Apple 的 TCP 5223,不通時退回 443;443 可經代理,但代理不能解密[N1] | 只有 macOS | 完全結束 app 也能收 |
| WNS | 連 `*.wns.windows.com` 的 443;微軟寫明**可能不支援代理**,建議直接連線[N2] | 只有 Windows | 還要 Azure App Registration;self-contained 發佈可能不支援[N3] |
| 後台 WebSocket | 443,與中繼相同的協定;WebSocket 設計上可走 80／443 與代理[N4],但實際代理仍可能擋下或切斷【推論】 | 三平台 | 建議主要管道 |
| 後台一般 HTTPS 定期查詢 | 443,普通請求 | 三平台 | 最不容易被擋【推論】;較慢 |
| 主機連線直接帶事件 | 沿用已連上的主機連線 | 三平台 | 不經後台,但要保持連線 |

- 後台與中繼服務目前都是 Cloudflare Workers,後台設定只有 `workers.dev`、沒有自訂網域(`server/wrangler.jsonc` 的 `workers_dev`)。網路若整個擋掉 `workers.dev`,兩者會一起斷。【推論】
- 中繼服務已經在用 Durable Objects 的可休眠 WebSocket 與自動 ping／pong(`server/relay/src/room.ts:41,107`),後台可用同樣做法;休眠期間不計執行時間費用[N5]。
- 後台對每個 IP 限 60 秒 60 次(`server/wrangler.jsonc` 的 `IP_RATE_LIMITER`)。同一公司共用對外 IP 時,定期查詢會共用這個額度,要另訂限制。
- 建議:WebSocket 為主,連不上自動改定期查詢;讀系統代理設定;同一事件從兩條路來只通知一次;畫面說明目前是即時、較慢或收不到。

來源:[N1] https://support.apple.com/en-us/102266 ;[N2] https://learn.microsoft.com/en-us/windows/apps/develop/notifications/push-notifications/firewall-allowlist-config ;[N3] https://learn.microsoft.com/en-us/windows/apps/develop/notifications/push-notifications/ ;[N4] https://www.rfc-editor.org/rfc/rfc6455.txt ;[N5] https://developers.cloudflare.com/durable-objects/best-practices/websockets/

所以 A 與 B 是**同一個 client、不同的傳輸**,不需要兩種技術棧。B 只多出主機服務的生命週期管理。【推論】

對話紀錄與終端機畫面的判讀都在主機端,client 只讀結構化欄位。【repo】`ios/docs/adr/0037-terminal-screen-interpretation-belongs-to-host.md:12`。桌面版因此不必重寫任何 Agent 解析器,工作集中在連線、狀態與畫面。

網路應該放在 Rust 端,不放在 WebView 的 JavaScript:瀏覽器的 WebSocket API 沒有釘選自簽憑證指紋的方法。【推論】因此選 Electron 或 Tauri 時,也需要 Rust 核心(或 Node 端的等價實作)。

## 比較表

「✅」是有來源的正面證據,「⚠️」是有已知問題或要自己補,「❌」是有來源的重大缺口,「?」是這次沒有查到。結論欄以外的細節與來源在下一節。

| 項目 | GPUI + gpui-kit | Electron | Tauri 2 | Slint | egui | Iced | 原生 UI ×3 + Rust 核心 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1. CJK IME | ⚠️ 三平台有實作,有開放中的問題 | ⚠️ Chromium 成熟【推論】;xterm.js 仍有 IME 問題 | ⚠️ 三平台都有開放中的問題 | ⚠️ 有開放中的問題 | ⚠️ Windows 調整視窗會中斷組字 | ⚠️ 有開放中的問題 | ✅ 系統文字元件【推論】;終端機要自做 |
| 2. 長對話與 Markdown | ✅ 不等高虛擬列表、Markdown、上色、表格;數學式與 Mermaid 要接外掛 | ✅ Web 生態最完整 | ✅ 同 Web 生態,效能看系統 WebKit | ⚠️ 沒找到現成元件 | ⚠️ 很長的捲動區會慢 | ? | ⚠️ 三套各自做 |
| 3. 內嵌終端機 | ⚠️ 不內建;有多個先例 | ✅ xterm.js 6.0 | ✅ xterm.js,WebKit 上有 IME 問題 | ? 要自做 | ? 要自做 | ? 要自做 | ⚠️ 三套各自做 |
| 4. 選取與複製 | ✅ 跨元件選取、可複製 Markdown 原文 | ✅ 瀏覽器內建 | ✅ 瀏覽器內建 | ? | ✅ 標籤可選取 | ? | ✅【推論】 |
| 5. 無障礙 | ⚠️ 三平台都有 AccessKit,正確性仍在補 | ✅ Chromium 內建【推論】 | ⚠️ 依系統 WebView,追蹤 issue 開放 | ⚠️ 有開放中的缺口 | ⚠️ 只有主視窗有無障礙樹 | ❌ 螢幕閱讀器 issue 仍開放 | ✅【推論】 |
| 6. 系統整合 | ⚠️ 通知、網址、憑證內建;系統匣要外加 | ✅ | ✅ 官方外掛 | ⚠️ 自己組 crate | ⚠️ 自己組 crate | ⚠️ 自己組 crate | ✅【推論】 |
| 7. 更新與打包 | ⚠️ 自己組 | ✅ | ✅ 官方 bundler 與 updater | ⚠️ 自己組 | ⚠️ 自己組 | ⚠️ 自己組 | ⚠️ 三套流程 |
| 8. 大小、記憶體、啟動 | 見下方可追溯數字 | 見下方 | 見下方 | ? | ? | ? | ? |
| 9. WebView 差異風險 | ✅ 主畫面不用 WebView | ✅ 自帶 Chromium | ❌ Linux 最嚴重 | ✅ 不用 | ✅ 不用 | ✅ 不用 | ✅ 不用 |
| 10. 成熟度與授權 | ⚠️ GPUI 0.3 未到 1.0;Apache-2.0 | ✅ MIT | ✅ 2.x 穩定;Apache-2.0/MIT | ⚠️ 1.x 穩定;免費授權要署名 | ⚠️ 0.38,會有不相容變更 | ⚠️ 0.14,自述實驗性 | ⚠️ 看平台 |
| 11. 與主機服務共用 | ✅ 全部可用 Rust | ⚠️ 核心可共用,UI 要 TypeScript 型別 | ⚠️ 同左 | ✅ | ✅ | ✅ | ⚠️ 核心可共用,要 FFI |
| 12. 小團隊維護、重用 | ⚠️ 一套 UI、一種語言;要跟 GPUI 改版 | ✅ 人才與元件多;可重用到 Web | ⚠️ 一套 UI、三種引擎 | ⚠️ | ⚠️ | ⚠️ | ❌ 三套 UI |

對照組:

| | Flutter | Compose Multiplatform | 現有 SwiftUI 移到 Mac |
| --- | --- | --- | --- |
| 三平台 | ✅ | ✅ | ❌ 只有 Mac |
| Intel Mac | ⚠️ 官方正在淘汰[X1] | 【查不到】 | ⚠️ 只有能跑 macOS 26 的四款 |
| 無障礙 | 【查不到】 | macOS 支援、Windows 經 Java Access Bridge(預設關)、**Linux 不支援**[X2] | ✅【推論】 |
| 與 Rust 共用 | 要 FFI | 要 FFI(UniFFI 可產 Kotlin) | 現有 Swift 核心可用 |

## 關鍵能力

### 1. 中文輸入(注音)

這是所有選項共同的最高風險,沒有任何一個能不測就相信。

**GPUI**

- 開放中:Windows 上輸入框失焦時,沒有 API 能取消進行中的組字(#218);X11 上輸入法連線出錯一次後,要重開 app 才能再打中文(#124)[G2][G3]。【一手】
- gpui-kit 也有對應的 Windows 失焦問題(#4181)[K4]。【一手】
- Sheprd #2572(2026-12-21 開,開放中):Windows 11 微軟注音在某幾種 Pane 裡**組字時什麼都不顯示**,按 Enter 才出現文字;但**同一個視窗裡另一種 Pane 正常**[S4]。【一手,回報者描述】
- 由後半句推論:GPUI 在 Windows 可以正確顯示注音組字,出錯的是該 app 的某條終端機路徑。這表示終端機元件的組字一定要自己測,不能只測輸入框。【推論】

**Web 系**

- xterm.js 開放中的 IME 問題:Safari/WKWebView 的韓文(#6284)、WebKitGTK 加 IBus 重送文字(#6325)、Linux Wayland 的中日韓標點(#6431)、中文輸入法多項問題(#4486)、微軟拼音(#6049)[W1]。前兩項只影響 WebKit,也就是 Tauri 的 Mac 與 Linux,不影響 Electron。
- Tauri 開放中:macOS 第三方輸入法掉第一個鍵(#15924)、Linux 候選窗位置(#11412)、WebView2 輸入法凍結(#15436)[A3]。

**其他 Rust UI**:egui 在 Windows 調整視窗大小會中斷組字(#9319、#9308);Slint(#14963、#10861、#14292)與 Iced(#3189)也有開放中的 IME issue[R1][R2][R3]。

**中文字型**:GPUI 的 fallback 字型有粗細與斜體的開放中問題(#418、#111)[G5]。egui 要自己載入字型檔才能顯示中文[R1]。其他框架沒有查。

### 2. 長對話

GPUI 這邊,gpui-kit 1.1.0(2026-12-21)提供[K1][K2]:

- 不等高的虛擬列表;`MessageScroller` 能跟隨最新、往上插入歷史時保住閱讀位置。
- `TextView` 直接渲染 Markdown:清單、表格、程式碼區塊、連結、圖片,可選取與複製。
- 數學式:文法預設會解析,但**渲染要自己接外掛**;維護者在 #2424 回答由 app 自己實作[K3]。
- Mermaid:沒有內建。

Sheprd 示範了怎麼補:數學式用 RaTeX(MIT),Mermaid 用 Moonframe 的圖表 crate(MIT)[S2][S5]。另一個 Mermaid 選擇是 `merman`(MIT/Apache-2.0)[L1]。這些 crate 的渲染品質都沒有實測。

HTML 預覽不要放進對話列表:

- `gpui-webview` 自述為實驗性。Windows 上 WebView 會蓋住 GPUI 的彈出選單,Linux 只支援 X11 與 XWayland[K5]。
- Sheprd 在 Wayland 上也是退回「用瀏覽器打開」的按鈕[S1]。
- 建議:對話裡只放卡片,點了開獨立視窗;Wayland 直接開系統瀏覽器。【推論】

現有 app 的 HTML 預覽只放行固定幾個 CDN 並與 app 資料隔離(`ios/AGENTS.md`「HTML 預覽 CDN 允許清單」);桌面版開系統瀏覽器時做不到同樣限制,要另外決定。

### 3. 內嵌終端機

- gpui-kit 明確表示不做終端機元件(#2978),請使用者看社群的 `gpui-ghostty`[K6]。後者是 Apache-2.0,但釘住舊的 GPUI commit 與 Ghostty 1.2.3[L2],不能直接搭配 GPUI 0.3.0。【推論】
- Zed 的 `terminal` crate 是 **GPL-3.0-or-later**[G6],不能拿來用(見「授權」)。
- 終端機狀態有兩個可用的核心:`alacritty_terminal` 0.26(Apache-2.0),主機服務已在用(`host/host-service/service/Cargo.toml:10`);`libghostty-vt`,官方說功能穩定,但 **API 仍會變**[L3]。
- 建議用 `alacritty_terminal`:團隊已經熟悉,Sheprd 的終端機也用它[S2]。自己要寫的是 GPUI 上的繪製、選取、捲動與組字。【推論】

Electron 有 xterm.js 6.0.0;Paseo 與 Orca 都在用[P1][O1]。

### 4. 選取與複製

gpui-kit 有視窗層級的選取,能跨多個元件拖曳、Shift 點擊延伸、自動捲動,並可選擇複製文字或 Markdown 原文[K2]。已知限制:從表格某一格開始拖曳時,選取停在那一格。

### 5. 無障礙

- GPUI 以 AccessKit 接 macOS、Windows UIA、Linux AT-SPI[G7]。
- 但官方追蹤單 #679(2026-12-16 開)列出還沒做對的部分:快取畫面會丟掉無障礙子樹、被裁掉的元素仍回報可見(#204)、X11 座標、**可編輯欄位沒有提供內容與選取範圍**(#274)[G4]。最後一項直接影響聊天輸入框。
- Sheprd 的文件寫 Windows 上 Narrator 與 NVDA 可讀終端機文字與主視窗控制項,部分對話框還沒命名[S1]。沒有找到它對 VoiceOver 與 Orca 的說明。
- Iced 的無障礙 issue #552 仍開放[R3]。Slint 捲出畫面的項目對輔助工具隱藏(#15532)[R2]。egui 只有主視窗有無障礙樹(#9342)[R1]。

### 6. 系統整合

| 能力 | GPUI | Electron | Tauri 2 |
| --- | --- | --- | --- |
| 通知 | 內建[G8] | 內建 | 官方外掛;桌面版的點擊動作是 Paseo 離開的理由之一[P2] |
| 系統匣 | 原始碼找不到 API;要接 `tray-icon`(MIT/Apache-2.0),能否共用事件迴圈未驗證 | 內建 | 內建 |
| `purrdr://` | 內建 `register_url_scheme`[G8] | 內建 | 官方外掛;Linux AppImage 需要額外的 launcher[A4] |
| 開機啟動 | `auto-launch`(MIT) | 內建 | 官方外掛 |
| 祕密 | 內建憑證 API,或 `keyring` 4.2 | `@napi-rs/keyring`(T3 Code 的做法)[T1] | 可在 Rust 端用 `keyring` |

- `purrdr://` 在 Windows 與 Linux 是以命令列參數啟動新程序[A4](Tauri 文件的說明),所以任何框架都要做單一執行個體。【推論】
- Linux 沒有 Secret Service(例如沒有登入金鑰圈的環境)時,要明講無法保存,不要默默存成明文檔。【推論】

**桌面版不能直接沿用 APNs 推播。** 程式開著時可以由連線中的事件產生本機通知;程式關閉時的通知需要另外設計,這次沒有研究。【推論】

### 7. 更新、簽章與 CI

| 平台 | 需要什麼 |
| --- | --- |
| macOS | Developer ID 簽章加公證。主機服務的流程已經在做(`host/.github/workflows/host-service-release.yml:205-254`),可以沿用 |
| Windows | Authenticode。主機服務目前**不簽章**(同檔 `:36`),桌面版若照做會遇到 SmartScreen 提示。微軟有託管的 Artifact Signing[B4];申請資格這次沒有查 |
| Linux | `.deb`、`.rpm`、AppImage 或 tarball。glibc 版本由建置機決定 |

- 自動更新:Tauri 有官方 updater,強制驗證更新簽章[A5]。Electron 有 electron-updater(三個同類產品都用)。GPUI 要自己組:`velopack`(MIT,1.2)與 `cargo-packager-updater`(0.2.3,2025-07 後沒有新版)都是候選[L4],沒有實測;Sheprd 是自己寫 updater,以 Ed25519 驗證更新清單[S2]。
- GitHub Actions 同時有 `macos-26`(arm64)與 `macos-26-intel` 映像[B3],Intel 版可以在真的 x64 環境測。

### 8. 大小、記憶體、啟動

只列能追溯的數字。各產品功能不同,**不能當成框架之間的公平比較**。

| 產品 | 框架 | 安裝檔(MB) | 來源 |
| --- | --- | --- | --- |
| OpenCode v2.5.0 | Electron 44 | mac arm64 331、Windows x64 264、Linux deb 249 | GitHub release 檔案大小[C1] |
| OpenCode v2.6.0 | Rune(原生 Rust) | 170、159、148 | 同上[C2] |
| Sheprd 20261220.350 | GPUI | mac universal 231、Windows x64 158、Linux x64 deb 283 | 同上[S3] |

- OpenCode 的數字含它自己的 CLI,Sheprd 含 herdr-core 等多個執行檔。原生 Rust 不代表安裝檔一定小。
- OpenCode 官方宣稱換成原生後在 Windows 工作管理員低到 40 MB(CPU)與 90 MB(GPU)[C2];這是廠商自己的數字,沒有測法說明。
- Tauri 官方說最小的 app 可小於 600 KB,但 AppImage 會從 2～6 MB 變成 70 MB 以上[A1][A6]。
- 啟動時間:沒有找到可引用的公平數字。【查不到】

### 9. WebView 差異

- Tauri 在 Windows 用 WebView2(Chromium,會自動更新),在 macOS 與 Linux 用 WebKit;舊版 macOS 拿不到新的 WebKit[A2]。
- Linux 開放中的問題:Nvidia 視窗失敗(#9304)、Arch 空白畫面(#13885)、Wayland 啟動失敗(#16226)、遷移到 GTK4 與 WebKitGTK 6.0 還沒完成(#14684)[A3]。
- **OpenCode** 從 Tauri 換到 Electron(2026-05-05,PR #25822)。開發者的說明是 WebKit 渲染自家 app 的效能較差、樣式有小差異、隨附 CLI 啟動較慢;同一篇也說這不代表 Tauri 本質較差[C3]。
- **Paseo** 也從 Tauri 換到 Electron,理由是 WebKitGTK 差異、通知動作與 sidecar 維護[P2]。
- Tauri 3 alpha 有選用 CEF(自帶 Chromium)的方向,只從搜尋摘要與分支名稱看到,沒有查到穩定時程。【查不到】它穩定後,Tauri 值得重新評估。

### 10. 成熟度與授權

| 套件 | 版本(日期) | 授權 | 備註 |
| --- | --- | --- | --- |
| GPUI | 0.3.0(2026-12-09) | Apache-2.0 | 官方寫明 1.0 前可能有不相容變更,Rust 版本只保證跟最新穩定版[G1] |
| gpui-kit | 1.1.0(2026-12-21) | Apache-2.0 | 1.0 才發布一週;鎖定 `gpui =0.3.0`;程式碼高度集中在一位主要維護者 |
| Tauri | 2.13.1(2026-12-12) | Apache-2.0/MIT | |
| Electron | 45.8.2 | MIT | |
| Slint | 1.19.1(2026-11-24) | 三選一:免費授權、GPLv3、商業 | 免費授權適用桌面專有軟體,條件是顯示 `AboutSlint` 或網頁徽章[R2] |
| egui | 0.38.1(2026-12-15) | MIT/Apache-2.0 | 自述介面仍在變動[R1] |
| Iced | 0.14.0(2025-12-07) | MIT | 一年沒有新的穩定版;自述實驗性[R3] |
| Dioxus | 0.7.10 | MIT/Apache-2.0 | 0.8 仍是 alpha |
| Rune | pre-release | MIT | 2026-10-22 建立,不收外部 PR[C4] |

**與 Purrdr 的相容性**:`purrdr.ios` 與 `purrdr.host` 的 repo 是公開的,但根目錄沒有 LICENSE,`host/host-service/Cargo.toml:11` 寫 `UNLICENSED`。在這個狀態下不能併入 GPL 程式碼。【推論,非法律意見】因此:

- GPUI、gpui-kit、`alacritty_terminal`、Sheprd(Apache-2.0)可以用,要保留授權與 NOTICE。
- Zed 本體(GPL)只能看,不能複製。Slint 要走免費授權,不能走 GPLv3。
- 桌面版要有自己的第三方授權清單,延續 iOS 的 `licenses.json` 做法。

### 11. 能和主機服務共用多少

| 項目 | 現況 | 要做什麼 |
| --- | --- | --- |
| 協定型別 | `protocol.rs` 只用 serde,`ClientMessage` 同時可序列化與反序列化(`host/host-service/service/src/protocol.rs:3,24-26`) | 移成獨立 crate |
| 協定共用案例 | `host/protocol/` 有 24 份頂層 JSON,含 schema 與共用案例 | 桌面版直接拿來做一致性測試 |
| 中繼訊息框、接回 | `relay/frame.rs`、`resume.rs`、`pairing_wire.rs` 幾乎是純邏輯 | 移成獨立 crate |
| 中繼握手 | **只有主機端(responder)**(`relay/handshake.rs:220`) | 新寫 client 端(initiator),格式見 `host/docs/adr/0027-relay-handshake-hybrid-pq.md` |
| 自簽憑證釘選 | 主機端已用 rustls(`service/Cargo.toml:55`) | 新寫 client 端的指紋驗證 |
| 終端機模型 | `terminal_model.rs` 為主機重播而寫 | 只共用 `alacritty_terminal`,不共用這一層 |
| TypeScript、Kotlin 型別 | codegen 只產 Rust 與 Swift(`host/host-service/codegen/src/main.rs:1`) | 選 Electron 或 Tauri 才需要加 TypeScript |

主機服務目前是單一大 crate(`host/host-service/Cargo.toml:6` 只有 service、codegen、plugin-tests),**沒有現成的 client 函式庫**。這項抽取不管選哪個 UI 都要做。

**現有 Swift 核心能不能用在 Windows 與 Linux?** 不建議。核心雖然設計成可攜,但 Linux 的 URLSession WebSocket 連不上測試用的主機服務,HTTPS 只在 macOS 驗證過(`ios/AGENTS.md`「HTTPS 主機連線」);Windows 沒有建置證據。

### 12. 維護與日後重用

- GPUI:一套 UI、一種語言。成本是跟著 1.0 前的 GPUI 改版,並自己維護終端機、更新與打包。
- Electron:元件最多,可和網頁版共用。成本是多一種語言,以及跟著 Electron 的改版週期。
- Android:ADR-0006 的方向是 Swift 核心加 Compose(`ios/docs/adr/0006-portable-swift-core-for-android.md:3`)。有了 Rust client 核心後,Android 可改用 UniFFI 產生 Kotlin 介面。Sheprd 也有給 iOS 與 Android 共用的 Rust 函式庫[S2]。這會改變既有決定,要另開 ADR。【推論】
- iOS 不需要為了桌面版改寫。

## Mac 直接用現有的 SwiftUI app?

技術上可行,但**不適合當這次的主線**。

- 現在專案明確關閉 Mac:`SUPPORTS_MACCATALYST = NO`、`SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO`(`ios/src/App/Purrdr.xcodeproj/project.pbxproj:550-551`)。
- 核心已宣告支援 macOS 26(`ios/Package.swift:25`),model 測試也在 macOS 上跑;但畫面層大量使用 UIKit,聊天列表、訊息文字與終端機輸入都是。
- 這條路只解決 Mac,Windows 與 Linux 仍要另做一套,之後每個功能寫兩次。
- 最便宜的中間選項是在 Apple 晶片 Mac 上直接執行 iPad 版。它可以當過渡,但不支援 Intel。【推論,未實測】

### Intel Mac

| 事實 | 來源 |
| --- | --- |
| macOS 27 的相容清單沒有任何 Intel 機型 | Apple[M1] |
| macOS 26 只支援四款 Intel:MacBook Pro 16 吋 2019、MacBook Pro 13 吋 2020(四個 Thunderbolt 3)、iMac 27 吋 2020、Mac Pro 2019 | Apple[M2] |
| Xcode 27 只能在 Apple 晶片上執行,但仍可建置能回溯到 macOS 12 的 universal app | Apple[M3] |
| Rosetta 可用到 macOS 27;macOS 28 起只留給部分舊遊戲 | Apple[M4] |

- 所以 Intel 使用者最高停在 macOS 26,四款以外的 Intel Mac 只能用更舊的版本。**要真的支援 Intel,最低版本就必須低於 macOS 26**,現有 SwiftUI 程式碼的門檻做不到。【推論】
- Rosetta 是讓 Intel app 跑在 Apple 晶片上,不能反過來。兩種架構都要各自建置。
- Rust 官方平台表把 `x86_64-apple-darwin` 列在第二級(Tier 2 with Host Tools),`aarch64-apple-darwin` 是第一級[B5];主機服務目前仍每次發行都建置 Intel 版(`host/.github/workflows/host-service-release.yml:110`)。第二級保證能建置,不保證官方跑過測試,所以要在 Intel 實機自己測。

## 同類產品

| 產品 | 現在的桌面技術 | 值得注意 |
| --- | --- | --- |
| Sheprd(Apache-2.0) | GPUI 0.3.0 + gpui-kit、`alacritty_terminal`、AccessKit、分層 crate | **同樣是 Herdr 的 client**,三平台加 iOS、Android[S1][S2] |
| OpenCode(MIT) | Tauri → Electron(2026-05)→ Rune(v2.6.0,2026-12-17) | 兩次都離開前一個技術;原生版剛上線五天,還看不出長期結果[C2][C3] |
| Paseo | Tauri → Electron 44 | xterm.js、虛擬列表、自建 Mermaid[P1][P2] |
| T3 Code(MIT) | Electron 44 | 終端機用 Ghostty 的 WASM[T1] |
| Orca(MIT) | Electron 45 | xterm.js、react-markdown[O1] |
| Zed(本體 GPL) | GPUI | GPUI 的來源,支援 Intel 與 Apple 晶片、macOS 12 起[G9] |

**Sheprd 對這個決定的意義**

- 正面:證明 GPUI 0.3.0 做得出同類功能,而且可以閱讀與引用它的 Apache-2.0 程式碼。
- 反面:它的主要貢獻者有一萬多次 commit,三個月內的規模不是小團隊的參考值。
- 產品面:它和 Purrdr 桌面版高度重疊,但直接連 Herdr,不是連 Purrdr 的主機服務。介面語言有英、韓、日與簡中檔案,**沒有繁體中文**[S6]。Purrdr 桌面版要先說清楚差異在哪。

## 建議架構

```text
purrdr.host(同一個 Cargo workspace,先抽出前三個 crate)
  purrdr-protocol       codegen 產生的協定型別;只依賴 serde
  purrdr-relay-wire     訊息框、接回、配對、Noise 握手兩端;不做 I/O
  purrdr-client         WSS、指紋釘選、中繼、SSH 橋接、重連、裝置權杖介面
  service               既有主機服務,改用前兩個

桌面版(repo 位置待決定)
  purrdr-desktop-core   主機清單、聊天、終端機、核准的狀態;不依賴 GPUI
  purrdr-terminal       alacritty_terminal 包裝、按鍵編碼;不依賴 GPUI
  purrdr-platform       祕密、通知、系統匣、開機啟動、網址、更新的介面與實作
  purrdr-desktop        GPUI 畫面,只有這一層能依賴 GPUI
```

- **程序**:一個 GUI 程序;網路跑在背景執行緒的 async runtime。主機服務維持獨立常駐程式,桌面版不內嵌它,關掉視窗不影響 Agent。
- **UI 與核心的邊界**:UI 送出型別化的指令,核心回傳狀態快照與變更。UI 不碰 WebSocket、協定 JSON 或祕密。
- **換 UI 的退路**:邊界守住時,改用 Electron 只需重寫 `purrdr-desktop`,並替核心加一層 sidecar 或 Node 綁定。這也是先做核心、再押注 GPUI 的理由。
- **不共用**:iOS 的 Swift 核心維持原樣,兩端以同一份 schema 與共用案例保持一致。
- **SSH**:呼叫系統的 `ssh` 可沿用使用者的設定與金鑰,但不能假設每台電腦都有;內建 Rust 的 SSH client 則不依賴環境。兩者要在動工前比較,這次沒有評估 SSH crate。【推論】
- **獨立安裝**:安裝檔要自帶所需的一切,不假設電腦上有主機服務、herdr 或 Agent;第一次開啟就是新增主機的引導。
- **版本鎖定**:GPUI 與 gpui-kit 用 `=` 鎖定,一起升級;升級時重跑下面的驗證。

以上整段是設計建議,沒有實作。【推論】

## 最低 OS 與建置矩陣

| 目標 | 建議最低版本 | 依據 |
| --- | --- | --- |
| macOS arm64 與 x86_64 | 先訂 macOS 14,以實機結果決定能否往下 | Sheprd 要求 14.2[S1];Zed 支援到 12[G9];GPUI 文件沒有承諾最低版本 |
| Windows x64 | Windows 10 或 11 | Sheprd 的範圍[S1];Zed 要求 10 1903 以上[G9] |
| Windows arm64 | 第二階段 | 主機服務目前沒有 arm64 版(`host-service-release.yml:109-113`);桌面版只連遠端時可先出 |
| Linux x64、arm64 | 以 Ubuntu 24.04(glibc 2.39)為起點 | Sheprd 的下限[S1];要支援更舊的發行版就要在更舊的系統上建置。需要 Vulkan 驅動 |

| CI runner | 產出 |
| --- | --- |
| `macos-26` 與 `macos-26-intel` | 兩種架構,合成 universal 的 `.dmg`;各自在原生架構跑測試 |
| `windows-2025` | x64 安裝檔;日後加 `windows-11-arm` |
| `ubuntu-24.04` 與 `ubuntu-24.04-arm` | `.deb`、`.rpm`、AppImage 或 tarball |

runner 名稱來自官方清單[B3]。

選 Electron 時:macOS 13 起(Intel 與 Apple 晶片)、Windows 10 起(x64、arm64)、Linux x64 與 arm64[E1]。

## 風險

| 風險 | 為什麼 | 怎麼降低 |
| --- | --- | --- |
| 注音在終端機或輸入框不能用 | Sheprd #2572、GPUI #218、#124 | 第一個驗證;過不了就換備案 |
| GPUI 改版造成大量修改 | 官方明說 1.0 前會有不相容變更 | 鎖版本;GPUI 只出現在一個 crate |
| gpui-kit 依賴少數維護者 | commit 高度集中,1.0 剛發布一週 | Apache-2.0 可自行 fork;避免用冷門元件 |
| 無障礙達不到 iOS 版的標準 | #679 列出的缺口 | 先驗證輸入框與對話列表;必要時送 PR |
| Linux 顯示環境差異 | 需要 Vulkan;Wayland 與 NVIDIA 有開放中的問題[G5] | 明列支援的發行版與桌面環境 |
| 新寫的中繼握手有安全錯誤 | client 端是新程式 | 用既有共用案例的測試向量,並和 iOS 對接同一台主機 |
| 桌面版與 iOS 行為分岔 | 兩份 client 實作 | 共用 schema 與案例;規則盡量放主機端 |

## 動工前的小型驗證

做一個拋棄式 app,只有一個輸入框、一段長對話、一個終端機。任一「必過」項目失敗,而且查明不是自己的程式能修的,就改做 Electron 的同一組驗證。

| # | 驗證 | 通過標準 | 必過 |
| --- | --- | --- | --- |
| 1 | 注音:macOS 內建注音、Windows 11 微軟注音、Linux 的 Fcitx5 與 IBus(Wayland、X11 各一) | 輸入框**和**終端機都顯示組字中的注音;候選窗在游標旁;選字後才送出;組字中按 Enter 不會送出訊息;切換焦點不留下或遺失文字 | 是 |
| 2 | 長對話:1 萬則、含表格與程式碼,一邊捲動一邊接收新內容 | 往上讀時畫面不跳;貼底時會跟隨最新;沒有明顯掉格(用工具記錄每格時間) | 是 |
| 3 | 終端機:回放主機服務錄下的資料,執行全螢幕程式 | 中文寬字對齊、顏色正確、可選取複製、改變大小不亂 | 是 |
| 4 | 螢幕閱讀器:VoiceOver、Narrator、Orca | 能讀出新訊息、輸入框內容與按鈕名稱;焦點順序合理 | 是(可接受列出已知缺口) |
| 5 | Intel Mac 實機 | 能啟動、捲動順暢、注音可用;記下最低可用的 macOS | 是 |
| 6 | Linux:GNOME 與 KDE、Wayland 與 X11、Intel/AMD 與 NVIDIA | 每種組合都能啟動、輸入、複製貼上 | 是(NVIDIA 可列為已知限制) |
| 7 | 連線(在沒有主機服務的電腦上測):HTTPS 指紋釘選、SSH、中繼 | 能連上並讀到聊天;指紋不符時一定擋下;中繼通過共用案例 | 是 |
| 8 | 系統整合:系統匣、通知點擊、`purrdr://`、祕密 | 三平台各成功一次;系統匣與 GPUI 的事件迴圈不互相卡住 | 否 |
| 9 | 打包與更新:簽章、公證、從舊版更新到新版 | 乾淨的電腦能安裝;竄改的更新檔被拒絕 | 否 |
| 10 | Mermaid 與數學式:取現有 Demo 的範例 | 結果可讀;失敗時顯示原始碼而不是空白 | 否 |

## 要使用者決定的問題

研究當時列的九題已在 2026-12-22 回答,結果見前面「使用者決定」各段。還沒決定的只剩:

- **`purrdr.desktop` 用什麼授權?** 目前兩個公開 repo 都沒有 LICENSE。沿用 Apache-2.0 片段時要保留授權與聲明。
- **正式版的無障礙標準。** 測試版可以列出已知缺口。

## 沒有查到或不確定

- 沒有任何框架的實機測試;特別是注音在 GPUI 0.3.0 的實際表現。
- Sheprd #2572 的根因;它的終端機程式碼有實作組字介面[S7],問題出在哪裡沒有追。
- GPUI 和 `tray-icon` 能不能共用事件迴圈。
- 各框架公平比較的記憶體與啟動時間。
- Tauri 3 的 CEF 選項何時穩定。
- Flutter 桌面版的 IME 與無障礙現況;Compose 桌面版是否支援 Intel Mac。
- Slint、Iced 的文字選取能力只查到「沒找到現成元件」,不等於做不到。
- Windows 簽章服務的申請資格與費用。
- Rust 會把 Intel Mac 維持在第二級多久。

## 來源

除非註明,都在 2026-12-22 打開過(GitHub 內容多半經 API 讀取)。

**GPUI、Zed**

- [G1] <https://github.com/zed-industries/gpui>(README、releases、授權)
- [G2] <https://github.com/zed-industries/gpui/issues/218>
- [G3] <https://github.com/zed-industries/gpui/issues/124>
- [G4] <https://github.com/zed-industries/gpui/issues/679>、[#274](https://github.com/zed-industries/gpui/issues/274)、[#204](https://github.com/zed-industries/gpui/issues/204)
- [G5] [#418](https://github.com/zed-industries/gpui/issues/418)、[#111](https://github.com/zed-industries/gpui/issues/111)、[#237](https://github.com/zed-industries/gpui/issues/237)、[#103](https://github.com/zed-industries/gpui/issues/103)(只看標題)
- [G6] <https://github.com/zed-industries/zed>(`crates/terminal/Cargo.toml` 的授權)
- [G7] <https://github.com/zed-industries/gpui> 的 `docs/src/app/accessibility.md`
- [G8] 同 repo 的原始碼(憑證、網址、通知 API)
- [G9] <https://github.com/zed-industries/zed/blob/main/docs/src/installation.md>

**gpui-kit**

- [K1] <https://github.com/longbridge/gpui-kit>(README、`Cargo.toml`)
- [K2] 同 repo 的 `website/base/text-view.md`、`website/base/text-selection.md`
- [K3] <https://github.com/longbridge/gpui-kit/issues/2424>
- [K4] <https://github.com/longbridge/gpui-kit/issues/4181>
- [K5] 同 repo 的 `crates/webview/README.md`
- [K6] <https://github.com/longbridge/gpui-kit/issues/2978>

**Sheprd**

- [S1] <https://github.com/sheprd-labs/sheprd> 的 `website/docs/platforms.md`、`install.md`、`windows.md`
- [S2] 同 repo 的 `Cargo.toml`、`docs/crate-map.md`、`docs/updating.md`
- [S3] <https://github.com/sheprd-labs/sheprd/releases/tag/v20261220.350>
- [S4] <https://github.com/sheprd-labs/sheprd/issues/2572>
- [S5] <https://github.com/erweixin/RaTeX>、<https://github.com/moonframehq/moonframe>(只查授權與說明)
- [S6] 同 repo 的 `crates/sheprd-gpui/locales/`
- [S7] 同 repo 的 `crates/sheprd-gpui/src/core_terminals/view.rs:821-864`

**Tauri**

- [A1] <https://v2.tauri.app/start/>
- [A2] <https://v2.tauri.app/reference/webview-versions/>
- [A3] <https://github.com/tauri-apps/tauri/issues>(各編號見內文)
- [A4] <https://v2.tauri.app/plugin/deep-linking/>
- [A5] <https://v2.tauri.app/plugin/updater/>
- [A6] <https://v2.tauri.app/distribute/appimage/>

**其他 UI 框架與對照組**

- [R1] <https://github.com/emilk/egui>(README 與 issue)
- [R2] <https://github.com/slint-ui/slint/blob/master/LICENSE.md>、<https://github.com/slint-ui/slint/issues>
- [R3] <https://github.com/iced-rs/iced>(README)、[#552](https://github.com/iced-rs/iced/issues/552)、[#3189](https://github.com/iced-rs/iced/issues/3189)
- [E1] <https://github.com/electron/electron>(README「Platform support」)
- [X1] <https://github.com/flutter/website> 的 `sites/docs/src/content/reference/supported-platforms.md`
- [X2] <https://kotlinlang.org/docs/multiplatform/compose-desktop-accessibility.html>
- [W1] <https://github.com/xtermjs/xterm.js/issues>(各編號見內文)

**元件**

- [L1] <https://github.com/Latias94/merman>(只查 crates.io 資料)
- [L2] <https://github.com/Xuanwo/gpui-ghostty>
- [L3] <https://github.com/ghostty-org/ghostty>(README 的 libghostty 段落)
- [L4] <https://crates.io/crates/velopack>、<https://crates.io/crates/cargo-packager-updater>、<https://crates.io/crates/tray-icon>、<https://crates.io/crates/auto-launch>、<https://crates.io/crates/keyring>(版本與授權經 crates.io API 讀取)

**同類產品**

- [C1] <https://github.com/anomalyco/opencode/releases/tag/v2.5.0>
- [C2] <https://github.com/anomalyco/opencode/releases/tag/v2.6.0>
- [C3] <https://dev.to/brendonovich/moving-opencode-desktop-to-electron-4hip>(開發者本人的文章)、<https://github.com/anomalyco/opencode/pull/25822>
- [C4] <https://github.com/anomalyco/rune>
- [P1] <https://github.com/getpaseo/paseo> 的 `packages/desktop/package.json`
- [P2] <https://dev.to/moboudra/i-was-wrong-about-electron-1e9g>(作者本人的文章)
- [T1] <https://github.com/pingdotgg/t3code> 的 `apps/desktop/package.json`
- [O1] <https://github.com/stablyai/orca> 的 `package.json`

**Apple、Microsoft、GitHub**

- [M1] <https://support.apple.com/en-us/127255>
- [M2] <https://support.apple.com/en-us/122867>
- [M3] <https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes>
- [M4] <https://support.apple.com/en-us/102527>
- [B3] <https://github.com/actions/runner-images>
- [B5] <https://github.com/rust-lang/rust/blob/master/src/doc/rustc/src/platform-support.md>
- [B4] <https://learn.microsoft.com/en-us/azure/artifact-signing/overview>
