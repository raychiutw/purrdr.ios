# 點推播開 app、沿用登入、直接開網頁:可行性研究

日期:2026-12-11。只研究、不改程式。

## 對問題的解讀

原話「雙版本允許 推撥開 app 帶入登入後在直接開網頁嗎」。「雙版本」原意不明,可能的解讀:

1. app 與網站兩個版本(同一個會員,在 app 與網頁兩邊都要登入)。
2. iPhone 與 iPad(Universal)兩個裝置版本。
3. beta(TestFlight)與正式版雙裝。

依協調者更正,**不採 3,不討論雙版本並存**。本報告採用解讀 1 的精神:單一 app,點推播開 app、沿用已登入狀態、再直接開某個網頁,並把登入狀態帶過去。解讀 2 只在「同一會員在多裝置」意義上與此無關,不另討論。

## 來源可信度說明

- repo 內容:已逐檔核對,附路徑(行號從略處以符號名指認)。
- Apple 官方文件:我嘗試用 WebFetch 抓取 UserNotifications、Keychain 共享、ASWebAuthenticationSession 三頁,**工具只取回標題、沒有內文**,所以下面標「Apple 文件(未於本次驗證)」的敘述來自既有知識,網址是正確的文件入口,但內文沒有逐句核對,請實作前人工讀一次。

## 1. 點推播開 app

repo 現況(已證實):

- 點通知由 `src/App/Purrdr/PushAppDelegate.swift` 的 `userNotificationCenter(_:didReceive:withCompletionHandler:)` 接,只處理 `UNNotificationDefaultActionIdentifier`,用 `PushRoute(userInfo:)` 解析,交給 `PushNotificationRouter.receive(_:requestID:)`(`src/PurrdrFeatures/PushModel.swift` 約 1328 行,以 request id 去重,設 `pending`)。
- `PushRoute` 只帶 `keyHash`、`paneID`、`event`、`agent`(PushModel.swift 約 1287 行);`event` 分流在 `HostsModel.open`,導覽統一走 `TopNavigationModel.openPushDestination`(AGENTS.md「點擊路由依根層 event 分流」)。
- 從外部來的導航一律經 `AppLock.whenUnlocked`(AGENTS.md「App 鎖」)。
- 通知不會帶登入資訊:payload 只有路由資訊,登入權杖不在其中,也不應該放(見第 4 節)。
- 單一 bundle id `com.raychiu.purrdr`(`project.pbxproj` 517 行);beta 與正式同 bundle id、同 App Store Connect app(`docs/adr/0026-beta-and-production-builds.md`)。因此「推播開哪個 app」沒有歧義:device token 是該 app 註冊取得,APNs topic 是該 bundle id(Apple 文件,未於本次驗證:https://developer.apple.com/documentation/usernotifications/setting-up-a-remote-notification-server)。

結論:點推播開 app 本來就能做,且已實作;要加的只是 `PushRoute` 多一種「開網頁」的目的地。

## 2. app 開啟後沿用已登入狀態

repo 現況(已證實):

- 會員權杖由 `MemberSession`(`src/PurrdrCore/MemberSession.swift`)管,存 `TokenStore`;iOS 實作 `KeychainTokenStore`(`src/PurrdrFeatures/KeychainTokenStore.swift`):service `com.raychiu.purrdr`,三個項目(更新權杖、存取權杖含到期、會員快照),`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`(第 80 行),**沒有設 `kSecAttrAccessGroup`**,不同步 iCloud。
- 因為是 AfterFirstUnlock,推播喚醒、背景或鎖定後第一次解鎖後都讀得到;app 啟動或點通知進來時 `MemberSession` 讀得到權杖,不需要重新登入。401 會自動換權杖,只有 `invalid_refresh_token` 才登出(AGENTS.md「Purrdr 後台」)。
- entitlements(`src/App/Purrdr.entitlements`):只有 App Group `group.com.raychiu.purrdr`、Sign in with Apple、time-sensitive、push;**沒有 `keychain-access-groups`**,代表 Keychain 項目只屬於 app 預設 group。Notification Service Extension 與小工具也只共用 App Group(不是 Keychain),且刻意不帶核心。
- Keychain 共享(Apple 文件,未於本次驗證:https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps):同一 Team 的 app 加 Keychain Sharing 並用同一 access group 即可共享;不同 Team 不行。單一 app 的情境用不到。
- 另一個位置:App Group 的 UserDefaults/容器 extension 讀得到,但**不要把權杖放進去**(extension 沒必要有權杖,且 repo 的設計是讓 NSE 保持無依賴)。

結論:單一 app 內「點推播後仍是登入狀態」現在就成立,不需任何新機制。

## 3. 登入後直接開網頁,並把登入狀態帶過去

先釐清:app 內的登入(Sign in with Apple / Google,後台發的存取與更新權杖)與網頁的登入是**兩個不同的 session**。網頁不會自動知道 app 的權杖。

repo 現況(已證實):

- 查無 Universal Link:`src`、`docs/site` 內沒有 `associated-domains`/`applinks`(grep 無結果);app 只註冊自訂 scheme `purrdr`(`TopNavigationModel.urlScheme`)。
- 已用到的網頁相關元件:Google 登入用 `ASWebAuthenticationSession`,`preferredBrowserSession: .ephemeral`、自訂 scheme 回呼(`src/PurrdrFeatures/MemberView.swift` 約 197-209 行,`GoogleSignIn.swift`);HTML 預覽用 `WKWebView` 且 `WKWebsiteDataStore.nonPersistent()`、不加 script message handler(`HTMLPreviewWebView.swift`,ADR-0021 的允許清單);外部連結經 `PlatformServices`/`SystemPlatformServices` 交給系統開啟。
- repo 內**沒有**「用會員權杖換網頁 session」的後台端點(purrdr.server 的 API 不在本 repo,未證實有無;若要做需後台新增)。

可行做法(依推薦順序):

A. **只開公開頁面,不帶登入**(最簡單、最安全)。推播 payload 帶網址(或 event + id,由 app 組網址),`PushRoute` 對應動作用 `SFSafariViewController` 或交給 Safari 開。不需任何登入狀態。適用於說明、更新、方案頁等。

B. **開需要登入的網頁:一次性票證(one-time ticket)**。app 帶著現有存取權杖呼叫後台 `POST …/web-sessions`(新端點,需 purrdr.server 實作),後台回一次性、短效(例如 60 秒)、綁定會員與目標路徑、只能用一次的 ticket;app 用 `ASWebAuthenticationSession` 或 `SFSafariViewController` 開 `https://<網站>/auth/ticket?t=…`,網站驗證後設自己的 session cookie 並導向目標頁。權杖本身不進網址。這跟 repo 現有的 `relayTicket`(2 分鐘憑證,`MemberSession.relayTicket`)概念一致,可比照。
   - `ASWebAuthenticationSession`:Apple 文件(未於本次驗證:https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession)說明它預設與 Safari 共享 cookie,`prefersEphemeralWebBrowserSession = true`(iOS 的 `.ephemeral`)則不共享;它設計用於「登入並回到 app」,不是用來長時間瀏覽網站,頁面關閉即結束。要用在「登入完直接瀏覽網頁」不合適。
   - `SFSafariViewController`:Apple 文件(未於本次驗證:https://developer.apple.com/documentation/safariservices/sfsafariviewcontroller)說明 iOS 11 起它**不與 Safari 共享 cookie 與網站資料**(各 app 隔離),所以它開的頁面要靠上述 ticket 在該容器內建立 session,不能指望 Safari 已登入。
   - `WKWebView`:可自行放 cookie(`WKHTTPCookieStore`)並完全受 app 控制,但 App Store 與 Apple 登入政策對「在 app 內嵌網頁做登入」較敏感,且不得讓網頁取得 app 權杖。repo 目前的 WKWebView 是封閉的預覽用途,**不應**重用於登入網頁。
   - 交給 Safari(`UIApplication.open`):離開 app,與 Safari 的 cookie 一致,但 ticket 一樣要走網址。

C. **Universal Link 開網頁回 app**:需要網站的 `apple-app-site-association` 與 app 加 `com.apple.developer.associated-domains`(目前沒有)。方向是「網址開到 app」,對「app 開網頁」沒有幫助;若要讓網站上的連結能打開 app 到對應頁才需要。非本需求必要。

不建議的做法:
- 把存取或更新權杖放在網址參數、`purrdr://` 回呼、或推播 payload;網址會進瀏覽歷史、log、Referer,推播內容會經後台與 APNs。
- 把 App Group 或 Keychain 共享當成網頁登入的橋:網頁不是 app,讀不到這些。
- 用 `WKWebView` 帶 app 的權杖 cookie 載入第三方網頁。

## 4. 安全注意事項

1. ticket 一次性、短效(秒到分鐘級)、綁會員與目標路徑、伺服器端記錄已使用;只能以 POST 取得,不放在可被推送的內容裡。
2. 推播 payload 只放路由資訊(類型、id),不放 ticket 與權杖。payload 是明文經 APNs,且通知可在鎖定畫面看到(AGENTS.md 另有「通知帶內容」的隱私揭露)。
3. 目標網址要白名單(固定網域,只允許 https),不接受 payload 內任意網址,避免被偽造推播導向釣魚頁(與 `HTMLPreviewPolicy` 的允許清單思路一致)。
4. 與 App 鎖整合:經 `AppLock.whenUnlocked` 之後才開網頁(既有規則)。
5. 隔離:網頁 session 與 app 權杖分開;網頁登出不等於 app 登出,反之亦然,要在設計上說清楚。
6. 隱私文件:若新增網頁與後台新端點,要同步隱私權政策與 `docs/launch/privacy-labels.md`;Sign in with Apple 的帳號刪除與撤銷要涵蓋網站 session。
7. 回呼:若用 `ASWebAuthenticationSession` 自訂 scheme(如現有 Google 登入),其他 app 可註冊同 scheme,需 PKCE/state 驗證(現有 `GoogleSignIn` 已做 PKCE);iOS 17.4 起可用 https 回呼(Apple 文件,未於本次驗證),較不易被冒充,但需 associated domains。

## 5. 與 purrdr 現況的差異與建議

| 項目 | 現況 | 若要做需要 |
|---|---|---|
| 點推播路由 | `PushNotificationRouter` → `HostsModel.open` → `TopNavigationModel.openPushDestination`,`PushRoute` 只有聊天、主機頁、用量等 | 新增 `event` 與 `PushDestination.web(…)`(只帶識別,網址由 app 組並過白名單);舊 app 遇不認得的 event 只開 app(既有行為) |
| 登入狀態 | Keychain 單一 app、AfterFirstUnlock、無 access group | 不用改 |
| 網頁登入 | 無;Google 登入是 ephemeral `ASWebAuthenticationSession` | 後台新增 web-session ticket 端點(purrdr.server)+ 網站驗證頁 |
| 深層連結 | 只有 `purrdr://`(`TopNavigationModel.open`),沒有 Universal Link | 非必要;若網站要打開 app 再加 associated domains |
| 網頁容器 | 外部連結交系統;HTML 預覽是封閉 WKWebView | 公開頁用 `SFSafariViewController`;需登入頁用 ticket |

建議:先做方案 A(公開頁、推播帶 event 開 `SFSafariViewController`,不碰登入),需要「已登入的網頁」時再做方案 B 並先在 purrdr.server 設計 ticket 端點。

## 未證實清單

- Apple 三份文件的內文本次未取得,上述 Apple 行為來自既有知識。
- purrdr.server 是否已有任何網站 session 或 ticket 端點:本 repo 看不到,未證實。
- `SFSafariViewController` 在最新 iOS 26/27 的 cookie 隔離細節是否有變:未證實。

## 6. 補充:「雙版本」指 iOS 與 Android 兩個平台時的商店政策

這一節採解讀「iOS / Android 兩個平台」。purrdr 目前只有 iOS(ADR-0006 保留 Android 可能,CI 的 Android 交叉編譯已拿掉),所以 Google 部分是預先評估。條文引文來自本次實際抓到的官方頁面;沒抓到的標「未證實」。

### 6.1 Apple App Store Review Guidelines(https://developer.apple.com/app-store/review/guidelines/ ,已抓取)

「點推播開 app、沿用登入、開網頁」本身沒有任何條款禁止。相關條款:

- **3.1.1 In-App Purchase**:「If you want to unlock features or functionality within your app (by way of example: subscriptions, ... access to premium content ...), you must use in-app purchase. Apps may not use their own mechanisms to unlock content or functionality, such as license keys, ... QR codes ...」。意義:網頁**不能是購買 Plus 的另一條路**,也不能用網頁的付款結果去解鎖 app 內功能(除非符合例外)。
- **3.1.1(a) Link to Other Purchase Methods**:「Developers may apply for entitlements to provide a link in their app to a permitted destination in order to purchase digital content or services. These entitlements are not required for developers to include buttons, external links, or other calls to action in their United States storefront apps.」意義:除美國 storefront 外,app 內放通往網頁購買的連結要申請 entitlement。
- **3.1.3 Other Purchase Methods**:這類 app「cannot, within the app, encourage users to use a purchasing method other than in-app purchase, except for apps on the United States storefront and as set forth in 3.1.1(a) and 3.1.3(a)」;可在 app 外(例如 email)告知其他購買方式。
- **3.1.3(a) Reader Apps**:限雜誌、報紙、書、音訊、音樂、影片;purrdr 不屬於此類,**不適用**。
- **5.1.1(v)**:「If your app supports account creation, you must also offer account deletion within the app.」意義:網頁若也能建帳號或管帳號,app 內仍要有刪除帳號(purrdr 已有會員刪除與 Apple 權杖撤銷,見 `MemberSession`)。
- **4.8 Login Services**:使用第三方或社群登入(Google)作為主要帳號,必須同時提供等價的隱私登入選項(如 Sign in with Apple)。意義:網頁端若新增 Google 登入,也要有等價選項;purrdr 現有 Apple 與 Google 並列。
- **2.5.2**:「may not download, install, or execute code which introduces or changes features or functionality of the app」。意義:網頁只能是內容或獨立服務頁,**不能用網頁(尤其 WKWebView)動態改變 app 的功能**;purrdr 的 WKWebView 預覽是封閉用途(ADR-0021)。
- **2.3.1(a)**:新功能必須在審查備註具體說明。意義:新增「推播開網頁、登入票證」要寫進 Notes for Review。
- **1.6 Data Security**:要有適當措施防止使用者資料被未授權使用、揭露或存取。意義:第 4 節的 ticket 設計(不把權杖放網址、一次性)是這條的具體做法。
- 未抓到 4.0 條文(該頁沒有 4.0 這一條,設計章節從 4.1 起);5.1 其他細項與 4.0 標「未證實」。該頁約 14,000 字元(結尾)本次沒讀,其中可能有補充條文,未證實。

**Plus 訂閱特別標示(Apple)**:
- 網頁若提供 Plus 購買或升級:在非美國 storefront,3.1.1 與 3.1.3 禁止 app 內引導到 IAP 以外的購買方式,除非取得 3.1.1(a) 的 entitlement;美國 storefront 可放連結。purrdr 目前以 StoreKit 2 賣 Plus(`StoreKitPlusStore`),所以**推播或 app 內不要開向網頁付款頁**。
- 「登入狀態帶到網頁」若是為了讓網頁顯示 Plus 狀態、帳單管理、取消訂閱,屬帳號管理,風險較低,但頁面上不能出現引導 app 使用者走網頁付款的文案與按鈕(非美國)。Plus 是以 Apple 訂閱為準(`appAccountToken` = 會員 ID,後台驗證 JWS),網頁不應自行授予 Plus。
- 既有 `purrdr://plus` 是 app 內頁,不受影響。

### 6.2 Google Play 政策

- **Payments 政策**(https://support.google.com/googleplay/android-developer/answer/10281818 ,已抓取):「Google Play's billing system is required for developers offering in-app purchases of digital goods and services」;app 內「may not lead users to a payment method other than Google Play's billing system」,除非有例外。可在 app 外以 email 等管道告知其他購買方式。僅消費型(app 內不能買)的 app 可口頭提及網站購買而不放直接連結。例外為 User Choice Billing / Alternative Billing(印度、韓國、EEA、美國等特定計畫)與 External Offers(EEA、美國特定計畫),需加入計畫。意義:對 Android 版 Plus,與 Apple 同理,**網頁付款連結要避免,除非加入計畫**。
- **Deceptive Behavior 政策**(https://support.google.com/googleplay/android-developer/answer/9888077 ,已抓取):
  - 「Apps must provide an accurate disclosure, description and images/video of their functionality in all parts of the metadata.」
  - 3.1:要提供準確的功能揭露。常見違規含「Apps that mimic other apps or websites to trick users into disclosing personal or authentication information」,所以登入網頁必須是自家網域、不仿冒、說清楚。
  - 5. Behavior Transparency:「don't include any hidden, dormant, or undocumented features」與「Don't dynamically download and execute code from a remote source」。意義:網頁不要變成遠端動態功能載體。
  - 該頁**不含** WebView、Custom Tabs、帶登入資訊到網頁的具體條文。
- **User Data 政策、Device and Network Abuse 政策、WebView/Custom Tabs 專門規範、Data safety 表單義務**:本次沒有抓取,**未證實**。已知必須做的事(Data safety 要揭露資料蒐集與分享)來自既有知識,實作前需讀官方頁:https://support.google.com/googleplay/android-developer/answer/10144311 (User Data)。
- Android 技術面(未證實,既有知識):Custom Tabs 與 Chrome 共享 cookie(與 iOS SFSafariViewController 相反),所以 Android 上 ticket 登入的行為與 iOS 不同,設計時要分開驗證;App Links 對應 iOS Universal Link。

### 6.3 兩個平台的共同結論

1. 推播開 app、沿用登入、開網頁**不違反**兩家政策。
2. 風險集中在**付費**:網頁不可成為購買 Plus 的替代入口(Apple 3.1.1/3.1.3;Google Payments),也不可用網頁結果解鎖功能。
3. 帳號:app 內要保留帳號刪除(Apple 5.1.1(v));有第三方登入要有等價隱私登入(Apple 4.8)。
4. 揭露:審查備註(Apple 2.3.1)與中繼資料/Data safety(Google Deceptive Behavior、User Data)要如實說明有開網頁與登入票證。
5. 登入狀態傳遞:用一次性票證(第 3 節方案 B),不放權杖到網址;符合 Apple 1.6 的精神與 Google 對偽冒登入的限制(登入頁要是自家網域)。
