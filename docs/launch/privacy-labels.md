# App Store 隱私標籤(#36)

App Store Connect → App → App 隱私權。每題附依據(程式位置)。改了資料處理就要同步這份、隱私權政策(`docs/site/purrdr/privacy/`)與 App Store Connect。

判斷基準(Apple「App privacy details」):資料「被蒐集」= 從裝置傳出、而且我們或第三方夥伴能在即時處理所需之外保存或存取。
所以：

- **只在裝置上**的資料不算(主機設定、祕密、金鑰、偏好)。
- **經 SSH 直接送到使用者自己電腦**的資料不算：我們與第三方都拿不到(對話、prompt、終端機、圖片)。
- **經中繼服務轉送但端對端加密**的資料不算:中繼與後台只拿到密文、沒有金鑰(對話、prompt、終端機);但連線的中繼資料(下方「中繼模式更新」)要如實說明。
- **只在轉送當下處理、不保存**的不算(推播經過後台的 workspace 名稱、狀態、pane id)。**即時動態例外**(0.59.0):後台會保存使用者選的項目與每個 Agent 的 workspace 名稱、Tab 名稱(`live_activity_agents.workspace`／`tab`)直到過期或配對、會員刪除,見下方「0.59.0 即時動態更新」。

## 第 1 題：你或第三方夥伴是否會從這個 App 蒐集資料?

**是。** 只有使用者登入 Purrdr 會員(開推播通知或訂閱 Purrdr Plus)時才會蒐集;不登入的話 App 不傳任何資料到我們的伺服器。

## 第 2 題：蒐集的資料類型

| 類別 → 類型 | 蒐集? | 內容 | 依據 |
|---|---|---|---|
| 聯絡資訊 → 電子郵件地址 | **是** | Apple／Google ID token 的 email(可能是 Apple 轉寄地址) | `raychiutw/purrdr.server` 的 `migrations/` 的 `identities.email`;`src/PurrdrFeatures/MemberView.swift`(Sign in with Apple `requestedScopes = [.email]`);`src/PurrdrFeatures/GoogleSignIn.swift`(scope `openid email`) |
| 聯絡資訊 → 姓名、電話、實體地址、其他 | 否 | Sign in with Apple 不要求 `.fullName` | `MemberView.swift` |
| 識別碼 → 使用者 ID | **是** | 會員 ID、Apple／Google 的 subject | `identities.subject`、`members.id`;`raychiutw/purrdr.server` 的 `README.md`「API」 |
| 識別碼 → 裝置 ID | **是** | APNs device token(推播配對) | `push_pairings.device_token`;`src/PurrdrFeatures/PushModel.swift`;`POST /v1/members/me/push-pairings` |
| 購買項目 → 購買記錄 | **是** | App Store 交易:original transaction ID、商品、購買／到期／退款時間、自動續訂狀態 | `entitlements` 表;`raychiutw/purrdr.server` 的 `src/subscriptions.ts`;`src/PurrdrFeatures/SubscriptionModel.swift` |
| 使用者內容 → 其他使用者內容 | **是** | (1) 主機同步(Plus)：主機名稱、位址與埠、使用者名稱、連線方式、host key 指紋、修改時間。(2) **0.55.0 起(ADR-0016、ADR-0017;不需要 Plus)**:開了通知的主機的電腦名稱(app 顯示名稱)與主機圖示(系統圖示代號加顏色)、每組推播配對開了哪些通知種類、開了「主機離線／主機已恢復」時該主機目前的在線狀態(只存最新狀態與最後回報時間，不存歷史、IP 或位址)、當日已送推播則數。**同屬「其他使用者內容」、連結到使用者、用途 App 功能,不新增類型**，但申報說明要涵蓋它們 | `synced_hosts` 表;`src/PurrdrCore/HostSync.swift`(`SyncedHost`、`HostSyncJournal`);`raychiutw/purrdr.server` 的 `README.md`「主機同步」 |
| 使用者內容 → 照片或影片 | 否 | 圖片經 SSH 直接上傳到使用者自己的主機 `~/.purrdr/uploads/`,不經我們 | `src/PurrdrCore/UploadedImages.swift`;`src/PurrdrFeatures/ComposerImageViews.swift` |
| 使用者內容 → 電子郵件或簡訊、遊戲內容、客戶支援、其他 | 否 | 對話與 prompt 只在裝置與使用者的主機之間(SSH) | `src/PurrdrCore/SSHHostChannel.swift`;`raychiutw/purrdr.server` 的 `README.md` 開頭「聊天與終端機不經過這裡」 |
| 診斷 → 當機資料、效能資料、其他診斷資料 | 否 | 沒有當機回報或分析 SDK(相依只有 swift-nio、swift-nio-ssh、swift-crypto、SwiftTerm);「拷貝診斷資訊」只到剪貼簿，由使用者自己決定是否寄出 | `Package.swift`;`src/PurrdrFeatures/SettingsModel.swift`(`diagnostics`) |
| 使用資料 → 產品互動、廣告資料、其他 | 否 | 沒有分析;評分提示計數只在 UserDefaults | `src/PurrdrFeatures/ReviewPrompt.swift` |
| 位置 | 否 | 不使用定位 | 全 repo 沒有 CoreLocation |
| 健康與健身、財務資訊、聯絡人、敏感資訊、瀏覽紀錄、搜尋紀錄 | 否 | — | — |
| 其他資料 | 否 | 推播的 workspace 名稱／狀態／pane id 只在轉送當下處理、不保存(見上方判斷基準;即時動態另有保存,見「0.59.0 即時動態更新」);「傳送測試通知」帶的電腦名稱同樣只用在該則通知標題、不保存，**不需新增申報**(2026-11-21 檢查：隱私標籤不變，隱私權政策第 5 節已補說明) | `raychiutw/purrdr.server` 的 `README.md`「推播」 |

> 需人工判斷的一點:後台開啟了 Cloudflare Workers Logs(`raychiutw/purrdr.server` 的 `wrangler.jsonc` 的 `observability.enabled`),Cloudflare 會短期保存請求紀錄(可能含 IP 位址)用於除錯。
> 這是服務供應商為提供服務而處理、只用於維運與除錯，沒有拿來推算位置、也不連結到會員，所以此處**不申報**「粗略位置」或「其他診斷資料」。
> 若之後把紀錄用於分析，或保存較久，要改申報「診斷 → 其他診斷資料」。

## 第 3 題：每種資料的用途、是否連結到使用者、是否用於追蹤

下表的每一列，在 App Store Connect 依序回答。

| 資料類型 | 用途 | 連結到使用者身分? | 用於追蹤? |
|---|---|---|---|
| 電子郵件地址 | App 功能(登入、在 App 顯示用哪個帳號登入) | 是 | 否 |
| 使用者 ID | App 功能(會員、訂閱權限) | 是 | 否 |
| 裝置 ID | App 功能(推播) | 是 | 否 |
| 購買記錄 | App 功能(判斷 Purrdr Plus 權限) | 是 | 否 |
| 其他使用者內容 | App 功能(主機同步;推播主機的名稱、圖示、通知種類與在線狀態) | 是 | 否 |

用途**都不勾**:第三方廣告、開發者的廣告或行銷、分析、產品個人化、其他用途。

## 追蹤

**沒有追蹤**:不使用 IDFA、沒有 `AppTrackingTransparency`、不與資料仲介分享、不跟其他公司的資料合併。所以也不需要 `NSUserTrackingUsageDescription` 與 ATT 提示。
依據：全 repo 沒有 `ATTrackingManager`、`advertisingIdentifier`、分析 SDK(`grep -rniE "analytics|crashlytics|sentry|telemetry|firebase|ATTrackingManager|advertisingIdentifier" src` 為空)。

## Privacy Manifest

`src/App/Purrdr/PrivacyInfo.xcprivacy`(#36 新增，app 的 buildable folder 自動打包):`NSPrivacyTracking = false`、
`NSPrivacyCollectedDataTypes` 與上表相同(五種、連結到使用者、不追蹤、用途 App 功能)、required reason API 只有
`NSPrivacyAccessedAPICategoryUserDefaults`(`CA92.1`:只讀寫這個 App 自己的資料)。**這句話在 0.55.1 稽核時發現不完整**:程式也用了開機時間與檔案時間戳 API,見文末「0.55.1 送審前稽核」。
相依的 swift-nio／swift-crypto／SwiftTerm 若用到 required reason API,第一次上傳 TestFlight 後 Apple 會寄 ITMS-91053 信，依信補上。

## 0.55.0 更新(#709;ADR-0016、ADR-0017)

- **App Store Connect 要做的事**:第 2 題與第 3 題的類型與勾選**都不變**(仍是電子郵件、使用者 ID、裝置 ID、購買記錄、其他使用者內容;都連結到使用者、用途 App 功能、不追蹤)。若 App Store Connect 的欄位有自由說明，補上「推播主機的電腦名稱與圖示、通知種類、主機在線狀態」。Privacy Manifest(`PrivacyInfo.xcprivacy`)的類型清單也不變。
- **需人工確認的判斷**:把「主機在線狀態」與「當日已送推播則數」歸入「其他使用者內容」是保守作法(也可能被視為「使用資料 → 產品互動」)。若使用者或審查認為該改申報「產品互動」，再加一列(用途 App 功能、連結到使用者、不追蹤)，並同步 Privacy Manifest。
- 推播從 0.55.0 起不需要 Plus,所以「蒐集」不再只限訂閱者:登入會員、開通知就會有以上資料。隱私權政策網頁已同步(生效日期 2026-11-28)。

## 0.55.1 送審前稽核(2026-11-29)

對照 0.55.0–0.55.1 的實際行為(CHANGELOG、`src/`、`PrivacyInfo.xcprivacy`)。詳細結論與待辦見 `submission-0-55-1.md`。

- **類型與勾選仍不變**(電子郵件、使用者 ID、裝置 ID、購買記錄、其他使用者內容;都連結到使用者、用途 App 功能、不追蹤)。0.55.0 補的「電腦名稱與圖示、通知種類、在線狀態、當日推播則數」已在上表與第 2 題說明。
- **上架版(Purrdr Plus 關閉)的差異**:上架版沒有訂閱與主機同步畫面(`PlusAvailability.assemble` 關閉時 `plus`、`hostSync` 為 `nil`),所以這個版本實際只會蒐集:電子郵件與使用者 ID(登入)、裝置 ID(推播)、其他使用者內容(推播主機的名稱與圖示、通知種類、在線狀態、當日推播則數)。**購買記錄與主機同步內容在這個版本不會送出**。⚠️ 需要決定:(a) 照原樣全部申報(建議:日後開 Plus 不必再改標籤,多申報不會被拒);(b) 這版先拿掉「購買記錄」,開 Plus 時再加回並同步 Privacy Manifest。
- **診斷記錄不算「蒐集」**:閃退、MetricKit 報告、卡頓、「操作記錄」(顯示給使用者的錯誤與連線事件)只存在本機檔案 `hitch-log.jsonl`、上限約 1 MB、不備份,由使用者自己選擇「Share Diagnostic Log」才離開裝置(`DiagnosticLogFile`、`HitchLogSection`);沒有任何程式把它上傳(`grep` 沒有上傳路徑)。Apple 的判斷基準是「資料傳出裝置、且我們或夥伴能保存」,所以**不申報「診斷」類型**。MetricKit 的報告是系統在下次啟動交給 app 的,同樣沒有轉送。**日後若加自動上傳,就要改申報「診斷 → 當機資料、效能資料」**。
- **只在本機或使用者自己的電腦之間**:HTTPS 主機的裝置權杖(Keychain)、App 鎖(系統驗證,只得成敗)、流量計量(30 天,本機)、通知用的主機名稱對應表(App Group,不含金鑰與位址)、QR code 掃描(相機,本機處理)。都不算蒐集。
- **隱私權政策已補**(`docs/site/purrdr/privacy/`):診斷記錄、HTTPS 主機與裝置權杖、App 鎖、流量計量、App Group 對應表、QR 掃描;第 4、6 節標明目前版本不提供訂閱與主機同步;刪除會員的路徑改成帳號鈕;生效日期暫填 2026-11-29(**發佈到網站那天要再核對**)。
- **Privacy Manifest 缺口(⚠️ 需要程式變更,這次只動文件、沒改)**:稽核程式碼用到的 required reason API,`PrivacyInfo.xcprivacy` 目前只宣告 UserDefaults `CA92.1`,漏了:
  1. **System boot time**(`NSPrivacyAccessedAPICategorySystemBootTime`,理由 `35F9.1`:量測 app 內事件之間經過的時間):`ProcessInfo.processInfo.systemUptime`(`ChatListView.swift`)與 `DispatchTime.now().uptimeNanoseconds`(`ChatListView.swift`、`ChatHitchMonitor.swift`)。
  2. **File timestamp**(`NSPrivacyAccessedAPICategoryFileTimestamp`,理由 `C617.1`:讀寫 app 自己容器內檔案的時間戳):`AttachmentStore.swift` 的 `contentModificationDateKey` 與 `setAttributes([.modificationDate: …])`。
  3. **UserDefaults 的 App Group**(同一個類別加理由 `1C8F.1`:存取同一個 App Group 的資料):app 與 Notification Service Extension 共用 `group.com.raychiu.purrdr` 的主機名稱對應表(`UserDefaultsPushHostNames`)。**Notification Service Extension 目前沒有自己的 `PrivacyInfo.xcprivacy`**,它讀 App Group 的 UserDefaults,也要有(`CA92.1` 或 `1C8F.1`)。
  沒有找到:磁碟空間(`volumeAvailableCapacity`、`systemFreeSize`)、啟用中的鍵盤(`activeInputModes`)。缺少宣告不一定擋審,但 Apple 可能在上傳後寄 ITMS-91053 警告信;建議在送審前以一個小 PR 補上。

## 0.56.0 更新(ADR-0018、0020、0021、0024;#785)

- **App Store Connect 類型與勾選不變**:對話、prompt、終端機、圖片仍只在裝置與使用者的電腦之間(經主機服務,HTTPS 或 SSH 橋接),不經我們的伺服器,不算蒐集。
- **事件日誌不存在**(ADR-0024 取代 ADR-0019):主機服務只讀 Agent 的對話紀錄、不另存;手機只快取看過的內容。隱私權政策第 1、2、7 節已明寫「不保存事件日誌或對話副本」。原驗收「涵蓋事件日誌」改為這項明確說明。
- **Claude Code hook**:隨主機服務安裝(同一次同意),寫在使用者電腦的 Claude Code 設定檔,內容只在電腦與裝置之間,不上傳。政策第 2 節「Claude Code hook」寫明裝在哪、做什麼、怎麼關。
- **CDN**:只有 HTML 預覽頁面引用外部資源時,才連 jsDelivr、cdnjs、unpkg、Google Fonts(`HTMLPreviewPolicy.allowedHosts`);CDN 看得到 IP 與請求路徑。Mermaid(內建 pele)、數學式(SwiftMath)、程式碼上色(highlight.js)都內建、不連網。這些 CDN 是使用者裝置直接連的第三方,不是我們蒐集;不新增申報類型。
- **即時動態**(#763):app 把即時動態推播權杖送後台(`MemberSession.registerLiveActivityToken`),後台另存每個 Agent 的識別碼、種類、狀態、核准請求識別碼與時間(`raychiutw/purrdr.server` 的 `migrations/0018_live_activity.sql`,過期即刪),不含標題與對話內容。權杖屬「識別碼 → 裝置 ID」,Agent 狀態併入「其他使用者內容」;類型與勾選不變。政策第 5 節已補。
- **小工具**:App Group 存 Agent 種類、狀態、主機名稱,只在裝置上;政策第 1 節已補,`src/App/PurrdrWidgets/PrivacyInfo.xcprivacy` 宣告 `1C8F.1`。
- ⚠️ 政策生效日期暫填 2026 年 12 月 4 日,發佈到網站那天再核對。

## 0.58.0 更新(通知帶內容;#961、#953、purrdr.server#70、purrdr.host#215)

- **新功能(選用、預設關、每台主機各自開)**:「通知帶內容」打開後,「完成」「需要你」的推播多帶 Agent 最後一則回覆的開頭(約 60 字、單行、去 Markdown;主機端送出前過機密偵測,疑似機密就不帶)。**這是對話內容,會經過 Purrdr 後台與 APNs**,是第一個讓對話內容離開「裝置與使用者電腦之間」的路徑;所以上方「經 SSH 直接送到使用者自己電腦的不算」的判斷對它不適用。
- **後台怎麼處理**:預覽不存 D1、不寫 log、不進錯誤訊息或死信紀錄;推播佇列開著時入佇列前以 AES-GCM 加密(密文綁配對雜湊),送 APNs 前才解開;只有配對旗標 `include_preview`(0／1)存在資料表。依 Apple 判斷基準(「只在轉送當下處理、不保存」不算蒐集),這筆資料**不屬於「被蒐集」**;但密文會短暫停在佇列,保守作法仍把它歸入既有的「使用者內容 → 其他使用者內容」說明。
- **App Store Connect 要做的事**:類型與勾選**不變**(其他使用者內容:連結到使用者、用途 App 功能、不追蹤)。若欄位有自由說明,補上「選用功能:通知可顯示 Agent 最後回覆的開頭,經我們的伺服器與 Apple 推播服務轉送,不保存」。Privacy Manifest 的類型清單不變。**由使用者在 App Store Connect 親自核對填寫**(`checklist.md` 1.11)。
- **需人工判斷**:若審查或使用者認為「轉送但不保存」仍應申報,改為「使用者內容 → 其他使用者內容」確實勾選(已勾,無須新增);**不得**改申報成「用於追蹤」或「第三方廣告」。
- **隱私權政策**(`docs/site/purrdr/privacy/`,生效日期 2026-12-06)第 5 節新增「通知帶內容」段,並把「對話內容不會經過後台或 APNs」改為「預設不會,例外是這個選用功能」。**網站要同步發佈**(`checklist.md` 4.5)。
- **畫面**:打開前有確認(白話:內容會經過 Purrdr 與 Apple、鎖定畫面可能被旁人看到);預設關;只對「完成」「需要你」兩種通知有意義。

## 0.61.0 中繼模式更正(purrdr.server ADR-0021、purrdr.host ADR-0032;取代下面「中繼模式更新」)

- 中繼部署在使用者自己的 Cloudflare 帳號,不需要會員,不經 Purrdr 後台;後台已刪除中繼的資料表與 API(purrdr.server `migrations/0027`、`0028`),不再保存中繼金鑰雜湊、主機名稱與用量。
- Cloudflare 權杖只存這支裝置的 Keychain,App 只拿它直接呼叫 Cloudflare。Purrdr 收不到,**不算蒐集**。
- 中繼(purrdr.server `relay/src/room.ts`)只保存 app 金鑰的雜湊、用途與配對金鑰第一次出現的時間;日誌只有 connect／close／reject 事件與代碼,存在使用者自己的帳號。
- **App Store Connect**:類型與勾選不變;若先前在說明欄填過「後台保存中繼配對金鑰的雜湊、主機顯示名稱與每日用量」,要拿掉。由使用者親自核對。
- **隱私權政策**第 1、2、7 節已改(中英);網站要同步發佈,生效日期由使用者決定。

## 中繼模式更新(#979、#1074;purrdr.server ADR-0018／0019、purrdr.host ADR-0027)(歷史,已由上一節取代)

維護者決定(2026-12-07):隱私文字**如實揭露**,類型與勾選不變。

- **內容**:對話、prompt、終端機輸入輸出經中繼服務轉送,但 app 與主機服務之間端對端加密(Noise NKpsk0 加 ML-KEM-768),金鑰只在裝置與使用者的電腦,中繼與後台只經手密文、不暫存訊息。依 Apple 判斷基準這些**不算蒐集**,不新增申報。
- **連線中繼資料(要如實揭露,依 purrdr.server ADR-0019 與 `MemberSession` 的中繼 API)**:
  - 後台:中繼配對金鑰的雜湊(`POST /v1/members/me/relay-pairings`)、使用者替主機取的顯示名稱、會員是否開通中繼與每日用量;領憑證(`POST /v1/members/me/relay-tickets`)時 app 帶推播裝置代號,後台用它與房間 id 算出裝置代號。
  - 中繼服務:只看到憑證裡的隨機匿名 id、隨機房間 id、角色、裝置代號與到期時間,依匿名 id 在記憶體計每日入站訊息數;日誌與監控只留聚合數字(連線數、關閉碼分佈、每日總訊息數),不記匿名 id、房間 id、裝置代號、IP 或內容。
  - 歸類:裝置代號屬既有「識別碼 → 裝置 ID」,主機名稱屬既有「使用者內容 → 其他使用者內容」,用量計數併入同一類(與 0.55.0 的當日推播則數同樣保守歸法);都連結到使用者、用途 App 功能、不追蹤。**類型清單與 Privacy Manifest 不變**。
- **App Store Connect 要做的事**:類型與勾選不變;若有自由說明欄,補「選用的中繼模式:內容端對端加密,中繼服務只轉送密文;後台保存中繼配對金鑰的雜湊、主機顯示名稱與每日用量」。**由使用者在 App Store Connect 親自核對填寫**(`checklist.md` 1.11)。
- **需人工判斷**:Cloudflare 對 Worker 請求的基礎設施層紀錄(可能含 IP)與上方 Workers Logs 的判斷相同,屬服務供應商為維運處理;中繼 Worker 的 observability 設定與保存期限無法從本 repo 確認,請在上線前對照 purrdr.server 的中繼 Worker 設定。
- **隱私權政策**(`docs/site/purrdr/privacy/`)第 1 節重點、第 2 節「中繼模式」小節、第 7 節已補(中英);**網站要同步發佈**(`checklist.md` 4.5),生效日期發佈時再核對。

## 0.59.0 即時動態更新(使用者選最多 3 筆,ADR-0032)

- 後台(`raychiutw/purrdr.server` 的 `migrations/0024_live_activity_names.sql`、`0025_live_activity_lists.sql`、`src/live-activity.ts`,2026-12-10 讀 master 確認)**會保存**:每個 Agent 的 workspace 名稱與 Tab 名稱(使用者自己取的名稱,每次回報覆蓋、不帶就清成空,不進 log)、這支裝置選的最多 3 筆項目(配對雜湊加 Agent 識別碼加順序);主機名稱取自推播配對的記錄(本來就有,見 ADR-0016)。保存期限:Agent 列過期即刪(完成 15 分鐘、執行中 2 小時、需要你 24 小時),項目清單與配對撤銷、關閉即時動態、會員刪除一併刪除。
- 不含對話內容與 session 標題。這些名稱併入「其他使用者內容」(連結到使用者、用途 App 功能),**類型與勾選不變**;隱私權政策第 5 節與 App Group 說明已補。

