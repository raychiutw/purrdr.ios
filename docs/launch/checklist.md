# 上架前人工步驟(#36)

「誰做」:**主 session** = 有帳號權限的人／agent(Apple Developer、App Store Connect、GitHub、Cloudflare);**本 repo** = 已在 repo 內完成的程式與文件。
狀態:✅ 完成、⬜ 待做、⚠️ 需要決定。最後更新:2026-12-01(0.55.2 已通過審查、App Store 上架,見 3D)。

後台金鑰與網址的細項見 `raychiutw/purrdr.server` 的 `README.md`「上線前要填的東西」;訂閱見 `subscriptions.md`;中繼資料見 `app-store-metadata.md`。

## 1. Apple Developer 與 App Store Connect

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 1.1 | 註冊 App ID `com.raychiu.purrdr`,勾 Push Notifications、Time Sensitive Notifications、Sign in with Apple、In-App Purchase | 主 session | ✅ |
| 1.2 | App Store Connect 建立 app「Purrdr: Agent Chat」,主要語言 English (U.S.);Apple ID `6835416115` | 主 session | ✅ |
| 1.3 | App Store id 填進 app(`PurrdrLinks.appStoreID`)與後台(`APP_STORE_APP_APPLE_ID`);評分連結 `https://apps.apple.com/app/id6835416115?action=write-review` 由 `AppStoreLinkTests` 核對 | 本 repo | ✅ |
| 1.4 | 建立 Admin 角色的 App Store Connect team API key(或沿用 my-money.ios 的那把);`.p8` 不進 repo | 主 session | ✅ |
| 1.5 | 「付費 App」合約、稅務、銀行資料生效(賣訂閱與 sandbox 測試的前提) | 主 session | ⬜ |
| 1.6 | 建立訂閱群組「Purrdr Plus」與兩個商品(參考名稱「Purrdr Plus 月繳」「Purrdr Plus 年繳」,同為等級 1)、2 週試用、在地化(`subscriptions.md`) | 主 session | ✅(審查截圖隨送審附上) |
| 1.7 | 建立 Offer Code「早期測試 1 個月免費」:月繳、限新訂閱者、不與 2 週試用疊加(`subscriptions.md`) | 主 session | ✅ |
| 1.7a | 產生一次性代碼 100 組(**訂閱商品審查通過後**才能產生);到期日 | 主 session | ⬜ ⚠️ 到期日待定 |
| 1.8 | App Store Server Notifications:Production 與 Sandbox 都填 `https://purrdr-backend.lean-lean.workers.dev/v1/app-store/notifications`,Version 2 | 使用者 | ✅ 2026-11-19 |
| 1.9 | App 資訊：類別(開發者工具／生產力工具)、隱私權政策網址、授權合約用 Apple 標準 EULA | 主 session | ⬜ |
| 1.10 | 年齡分級問卷 | 主 session | ⬜ ⚠️ Agent 與終端機會顯示主機上任意文字，依問卷如實回答 |
| 1.11 | App 隱私：照 `privacy-labels.md` 逐題填。**0.55.0 起(#709、ADR-0016／0017)**:類型與勾選不變，但「其他使用者內容」的說明要涵蓋推播主機的電腦名稱與圖示、通知種類、主機在線狀態(只存最新)與當日推播則數(不需要 Plus 也會蒐集);改過的隱私權政策要同步發佈(4.5),App Store Connect 的隱私答案在 0.55.0 送審前核對一次。**0.58.0 起(#961)**:新增選用的「通知帶內容」(對話內容經後台與 APNs 轉送、不保存),類型與勾選不變,但說明要補上,逐項見 `privacy-labels.md`「0.58.0 更新」,**使用者親自在 App Store Connect 填寫** | 主 session | ⬜ |
| 1.12 | 中繼資料(英文、繁中)、截圖(6.9 吋 iPhone、13 吋 iPad,在模擬器以 Demo 主機手動拍) | 主 session | ⬜ |
| 1.15 | 供應地區：排除歐盟 27 國(DSA 貿易商狀態)與中國大陸(ICP 備案),共 147 個地區(`app-store-metadata.md`) | 主 session | ✅ |
| 1.13 | 審查資訊：備註貼 `review-notes.md` 的英文段落、勾「不需要登入」、聯絡資訊 | 主 session | ⬜ |
| 1.14 | 出口合規(2026-11-16 決定 A 案):`ITSAppUsesNonExemptEncryption = NO` 維持。理由：app **只用作業系統提供的加密**——CryptoKit(swift-crypto 在 Apple 平台轉呼叫 CryptoKit;swift-nio-ssh 的金鑰交換、AES-GCM、簽章都走它)、CommonCrypto、系統 TLS(URLSession)。已移除自寫的 bcrypt／Blowfish 與 `_CryptoExtras`(AES-CTR);有 passphrase 的 OpenSSH 私鑰改成明確錯誤，請使用者先 `ssh-keygen -p -N "" -f <私鑰>` 移除 passphrase。**2026-12-07 中繼模式(#979)已決定(維護者)**:原語仍全是系統的(CryptoKit 的 X25519、ChaChaPoly、SHA-256、HMAC,以及 iOS 26 CryptoKit 的 ML-KEM-768),沒有 `_CryptoExtras` 或第三方加密;Noise NKpsk0 是 app 內以這些系統原語組成的握手協定、不是自寫的密碼演算法,所以**維持 `ITSAppUsesNonExemptEncryption = NO`、不另申報,`project.pbxproj` 不動**。**日後不可再引入非系統加密**(自寫演算法、`_CryptoExtras`、OpenSSL／libsodium 等),否則要重新評估出口合規 | 本 repo | ✅ |
| 1.16 | App Group `group.com.raychiu.purrdr`(Certificates, Identifiers & Profiles → Identifiers → App Groups → 新增;主機名稱對應表給 Notification Service Extension 讀,#431) | 使用者(Apple Developer 網站) | ✅ 2026-11-22(由 Claude 在使用者的瀏覽器登入狀態下操作) |
| 1.17 | App ID `com.raychiu.purrdr` 的 App Groups capability 勾選並設定 `group.com.raychiu.purrdr`(App ID 一旦改了 capability,要讓雲端管理簽章重新產生描述檔) | 使用者 | ✅ 2026-11-22(由 Claude 在使用者的瀏覽器登入狀態下操作) |
| 1.18 | Notification Service Extension 的 App ID `com.raychiu.purrdr.notification-service`:匯出時雲端管理簽章用 API key 會自動註冊;若沒自動建立,手動新增並勾 App Groups = `group.com.raychiu.purrdr`(不需要 Push Notifications capability) | 使用者 | ✅ 2026-11-22(由 Claude 在使用者的瀏覽器登入狀態下操作) |
| 1.19 | 第一次含 extension 的 build 上傳前,看 testflight-beta.yml(與正式的 testflight-production.yml)的「匯出的 entitlements」檢查是否通過(App 與 extension 都要有 App Group);失敗訊息會指出缺哪一個 | 使用者 | ⬜ |
| 1.20 | 真機驗證一次:鎖定畫面與通知中心分組(同主機同 workspace 疊成一組、副標題是主機名稱、改主機名稱後新通知跟著變) | 使用者 | ⬜ |

| 1.21 | 小工具與即時動態 Extension 的 App ID `com.raychiu.purrdr.widgets`(#763):匯出時雲端管理簽章用 API key 會自動註冊;若沒自動建立,手動新增並勾 App Groups = `group.com.raychiu.purrdr`;testflight-beta.yml 的 entitlements 檢查要看到 `widgets-app-group` | 使用者 | ⬜ |
| 1.22 | 真機＋真後台驗證一次(#763):登入後有 Agent 在忙時鎖定畫面出現即時動態(最多 5 列、需要你排最前)、App 在背景時由後台推播更新、點「需要你」那列開到核准卡、桌面小工具同步、過期的列消失、登出後即時動態與小工具清空;確認後台的 `agentId` 與 app 的 pane id 一致;設定 > 即時動態(#987):顯示中時狀態是「顯示中」、滑掉後變「已關閉」且不會自動重開、按「重新顯示」立刻再出現;到 iPhone 設定關掉即時動態後狀態是「已關閉(系統設定)」、按鈕停用、出現兩步說明,「打開設定」跳到 Purrdr 的系統設定頁;沒有 Agent 在忙時按「重新顯示」狀態是「目前沒有需要顯示的 Agent」;登出後顯示「登入後才能使用」 | 使用者 | ⬜ |
| 1.22b | 真機＋真後台驗證一次(#1227、ADR-0032;需 purrdr.server#91、#93 已部署,且 purrdr.host 已送 `workspace`、`tab`):鎖定畫面每列是 Tab 名稱(主)與「主機 · Workspace · Agent 短名」(輔)加狀態,只有一台主機時沒有主機名稱;最多 3 列,順序需要你 → 進行中 → 完成;**每一列各自點得開到那個聊天**(需要你且有核准卡的列開到核准卡),點「N need you」標題與卡片空白處開聊天列表(確認 `Link` 在鎖定畫面的點擊目標真的各自生效,不是整張共用 `widgetURL`);動態島展開(最多 3 列)與壓縮、最小樣式正常;後台或主機還沒送名稱時退回「Claude Code / 主機名稱」舊顯示、不空白;桌面小工具中尺寸以上每列也各自能點(小尺寸仍整張開第一列) | 使用者 | ⬜ |
| 1.22c | 真機＋真後台驗證一次(#1228、ADR-0032;需 purrdr.server#92、#93 已部署到 production):升級後第一次開聊天列表出現一次性說明、按「Got It」或選了一筆後不再出現;長按聊天列選「在即時動態顯示」(最多 3 筆),鎖定畫面只出現選的那幾個、順序需要你 → 進行中 → 完成;一個都沒選時鎖定畫面沒有卡片(確認後台對沒送過清單的舊裝置不會又自動挑選:升級後第一次啟動 app 會送一次空清單);選滿 3 筆再選第 4 筆出現「換掉哪一個」,換完鎖定畫面跟著變;**App 在背景時**後台推播也只更新選的那幾個;關掉被選的聊天(或刪除那台主機)後,回到前景選擇自動拿掉、鎖定畫面少一列;沒有開通知的主機上的聊天也能選,但只有 app 在前景時才會更新(後台不認得它的配對);設定 > 即時動態列出選的聊天、可移除、顯示「已選 N 個」;連到還沒部署清單介面的 production 後台時退回自動挑選、沒有錯誤提示;登出後清單被後台清掉 | 使用者 | ⬜ |
| 1.22d | 真機驗證(#1593):開啟震動,核准、拒絕、回答提問送出成功時各有一次成功震動,按「取消」「先討論」沒有;開啟 VoiceOver 重做一次,卡片收掉後聽得到完整的「已送出回覆」(不被焦點移動打斷、有念完),取消與先討論不念 | 使用者 | ⬜ |
| 1.23 | 真機＋真後台驗證一次(#1016,需 purrdr.server#85 已部署):新裝置用核准配對碼連線 → 已核准的裝置收到「新裝置要加入」推播(time-sensitive、副標題是主機名稱);點它在鎖定中先解鎖、解鎖後開出核准畫面(按過「稍後」的請求也會重新出現);App 在背景、冷啟動各點一次;唯讀裝置點了只開 app;主機首頁「主機通知」區的種類裡沒有「新裝置」開關 | 使用者 | ⬜ |
| 1.24 | 真機驗證(#1564):小工具(淺、深、桌面著色模式、增加對比)、鎖定畫面即時動態、動態島(精簡、最小、展開)的狀態色與頭像色和 App 聊天列一致且看得清 | 使用者 | 待驗 |
| 1.25 | 真機驗證(#1564):桌面著色模式下,小工具與即時動態頭像的 Workspace 縮寫沒有和圓形底融在一起(系統把頭像底與白字染成同一色就要改) | 使用者 | 待驗 |

## 2. TestFlight CI

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 2.1 | `.github/workflows/testflight-beta.yml`、`.github/ExportOptions.plist`、`scripts/wait-for-testflight.rb`(合併進 `master` 自動出 **beta build**:連 stage 後台、不看版號有沒有變、不建 GitHub Release,#910;正式 build 改走 2B 的 `testflight-production.yml`) | 本 repo | ✅ |
| 2.2 | GitHub environment `testflight`,部署分支限定 `master` | 主 session | ✅ |
| 2.3 | environment 變數 `APPLE_TEAM_ID` = `8Z6WVFJ574`;secret `ASC_KEY_ID`、`ASC_ISSUER_ID`、`ASC_PRIVATE_KEY`(`.p8` 全文;與 my-money.ios 相同) | 主 session | ✅ |
| 2.4 | 發版前遞增 `MARKETING_VERSION`(專案 6 處:app、Notification Service Extension、UI 測試 × Debug/Release;每次上傳都要比上一版大) | 主 session | ⬜ |
| 2.5 | 第一次上傳後：確認 Apple 沒寄 ITMS-91053(privacy manifest 缺 required reason API)等警告信;有就補 `src/App/Purrdr/PrivacyInfo.xcprivacy`(0.55.2 已補開機時間 35F9.1、檔案時間戳 C617.1、UserDefaults CA92.1／1C8F.1,extension 有自己的 `PrivacyInfo.xcprivacy`;`PrivacyManifestTests` 掃 `src/` 守門,**新增用到這類 API 的程式要同步宣告**) | 主 session | ⬜ |
| 2.6 | TestFlight 內部群組「內部測試」,開啟自動分發，加入測試者 | 主 session | ✅ |
| 2.8 | beta build(#910):合併進 `master` 後 Actions 的「TestFlight（beta build）」會自動跑。**stage 後台建好之前(#912)不要依賴 beta build**:stage 網址不在 repo,來自 GitHub Actions 變數 `PURRDR_STAGE_BACKEND_URL`(Settings > Secrets and variables > Actions > Variables,值是 stage 後台的 https 網址,沒設 beta build 會直接失敗;#958),第一次 beta build 要在 TestFlight 安裝後實機確認:設定頁版本文字帶 `beta`、帳號頁能連到 stage 後台;不通就先修網址。beta 的版本號是 max(最近正式 tag 的 x.y.(z+N), 專案 `MARKETING_VERSION`)(`scripts/beta-version.sh`,#1207):兩個正式版之間每次合併遞增(例如 `v0.58.0` 之後第 7 次合併是 `0.58.7`);發版 PR 把專案版本遞增後、正式 tag 還沒打時就是新版本號(專案 0.59.0、tag 仍是 v0.58.0 → `0.59.0`,同版本多個 beta 以 build 號區分)。第一次這樣的 beta build 要在 TestFlight 確認版本號是預期值;build 號是 `GITHUB_RUN_ID`。正式版號必須大於或等於當時的 beta 版號(preflight 會擋較低的)。 | 使用者 | ⬜ |
| 2.7 | 驗收:TestFlight 能從 CI 收到 build(`wait-for-testflight.rb` 回報 ready for internal testing) | 主 session | ⬜ |

## 2B. 正式 build 與送審前的 TestFlight 驗證(#911、ADR-0026)

上架的 build 另外建置、連 production 後台,**不拿 beta build 送審**(beta 連 stage)。正式 build 只在使用者下令時手動觸發:`gh workflow run testflight-production.yml --ref master`(Actions 頁的 Run workflow 也可以)。

流程(每次送審前照做,順序固定):

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 2B.1 | 遞增 `MARKETING_VERSION`(12 處(含 Beta 設定))並在 `CHANGELOG.md` 寫 `## <版本號>` 段落,PR 合併進 `master` | 本 repo(發版 PR) | 每次 |
| 2B.2 | **使用者下令**後觸發 `testflight-production.yml`。它先跑 `scripts/production-preflight.sh`(Release 是 production、版本號一致、CHANGELOG 有該版段落、GitHub Release `v<版號>` 尚未存在),再 archive | 使用者 | 每次 |
| 2B.3 | archive 後 `scripts/scan-archive-for-stage.sh` 確認環境是 production、整個 app 不含 stage 網址;失敗就停,不匯出、不上傳(修好再重新觸發,**不要重跑同一次 run**,見下方 build 號) | CI | 每次 |
| 2B.4 | 上傳成功後 `github-release` job 以 CHANGELOG 該段建立 GitHub Release `v<版號>` | CI | 每次 |
| 2B.5 | 在**正式 App** 的 TestFlight 內部測試安裝這個**正式 build**(不是 Purrdr Beta),連 production 後台實測一輪:登入、主機清單、聊天送出、推播(關鍵路徑與本版改動);確認 app 不顯示 beta 字樣、主機的更新頻道不出現「加入 beta」 | 使用者 | 每次 |
| 2B.6 | 2B.5 通過後,才在 App Store Connect 選這個 build 送審 | 使用者 | 每次 |

build 號:同一個 App Store Connect app,build 號全域遞增(同一個版本號底下不可重複、之後的要比之前的大)。beta 與正式 workflow 都用 `GITHUB_RUN_ID`——它是整個 repo 的 workflow run 共用的單調遞增數字,所以兩條流程交錯上傳也不會撞號、順序就是時間順序。唯一的限制:**重跑(Re-run)同一次 run 會沿用同一個 run id**,已上傳的 build 號不能再傳,失敗後要重新觸發新的 run,不要用 Re-run。

## 2C. Beta App(ADR-0035、spec #1319)

測試版是另一顆 App **Purrdr Beta**(`com.raychiu.purrdr.beta`,連 stage 後台,只發它自己的 TestFlight,**永不送審**)。與正式 Purrdr 可同時安裝,Keychain、主機清單、裝置權杖、推播註冊完全分開,所以主機要各自配對一次。

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 2C.1 | Apple 帳號端設定(票 #1325):App ID `com.raychiu.purrdr.beta`、`.beta.notification-service`、`.beta.widgets`;App Group `group.com.raychiu.purrdr.beta`(三個 App ID 都要勾);推播、Sign in with Apple、App Group、Time Sensitive Notifications 與正式 App 對照;App Store Connect 新增 App「Purrdr Beta」與內部測試群組(自動分發);`testflight` environment 的 ASC API key 能同時上傳兩顆 App | 使用者 | ⬜ |
| 2C.2 | stage 後台(purrdr.server,票 #1326):Sign in with Apple 受眾加入 Beta bundle id、APNs topic 接受 `com.raychiu.purrdr.beta` 與 `.beta.notification-service`、推播裝置註冊接受 Beta | 使用者轉給後台 session | ⬜ |
| 2C.3 | 主機服務(purrdr.host,票 #1326):beta 頻道的配對連結與 QR code 產生 `purrdr-beta://pair…`;確認推播安裝不依賴 bundle id。主機端改完前,Beta 用 App 內掃描或手動輸入配對;改完後可收緊 `AppIdentity.acceptedLinkSchemes`(Beta 過渡期接受 `purrdr` 與 `purrdr-beta`) | 使用者轉給主機端 session | ⬜ |
| 2C.4 | 第一次 Beta 上傳:合併 master 後看 Actions「TestFlight(beta build)」:`-scheme "Purrdr Beta" -configuration Beta` 的 archive 能成功、擴充檔名、核對 bundle id 與 URL scheme、匯出的 entitlements(三個 target 的 Beta App Group)、`wait-for-testflight.rb` 以 Beta bundle id 找得到 Beta App。失敗訊息會指出缺哪一項 | 使用者 | ⬜ |
| 2C.5 | 真機同時安裝 Purrdr 與 Purrdr Beta:桌面圖示看得出差異(Beta 有左上橘色 BETA 緞帶;確認 tinted、深色外觀與圓角遮罩下緞帶清楚)、顯示名稱 Purrdr Beta | 使用者 | ⬜ |
| 2C.6 | Beta 實測一輪(stage):登入、重新配對一台主機、聊天送出、推播(含通知擴充與小工具、鎖定畫面分組)、深層連結 `purrdr-beta://` 只開 Beta 且 `purrdr://` 仍開正式 | 使用者 | ⬜ |
| 2C.6a | Beta 推播驗證(每次換 Stage Key 或改 stage 後台都要重做):Purrdr Beta 登入 stage → 新增或開啟一台主機 → 開啟該主機的通知 → 按「傳送測試通知」,手機要收到測試通知。收不到時依序查:(1) Stage Key 的 Primary App ID 是 Beta bundle id `com.raychiu.purrdr.beta`、(2) stage 後台已部署且接受 Beta、(3) 手機的通知權限。新增主機引導最後一頁的通知開關下方應有白話說明 | 使用者 | ⬜ |
| 2C.7 | 發版 PR 遞增版本現在要改 `MARKETING_VERSION` 12 處(含 Beta 設定);正式 build 的 `scan-archive-for-stage.sh` 會擋含 Beta 識別的 archive;下一次正式 build 第一次實跑 entitlements 的 `$(PURRDR_APP_GROUP)` 展開步驟,要看 workflow 是否通過 | 使用者 | 每次發版 |

## 3. 後台(Cloudflare)

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 3.1 | D1 建立與 migration、Worker 部署(`https://purrdr-backend.lean-lean.workers.dev`) | 主 session | ✅ 2026-11-19 |
| 3.2 | Sign in with Apple key、APNs key、存取權杖密鑰、Apple Root CA - G3、Google OAuth client(`raychiutw/purrdr.server` 的 `README.md`) | 主 session | ✅ 2026-11-19 |
| 3.3 | app 的 `BackendConfiguration.baseURL`、`googleClientID` 換成真值(`src/App/Purrdr/BackendConfiguration.swift`) | 主 session | ✅ 2026-11-19 |
| 3.4 | 主機外掛的公開來源：已併入公開 repo `raychiutw/purrdr.host` 的 `host-plugin/`(app 以 `herdr plugin install raychiutw/purrdr.host/host-plugin` 安裝),不另開 repo | 主 session | ✅ 2026-11-19 |

## 3B. 會員架構重做上線(#402、#414)

上線順序固定:**後台遷移 → 後台部署 → 新版 app 發版**。遷移與部署由使用者本人執行;app 端不對線上後台做任何遷移或寫入。細節見 `raychiutw/purrdr.server` 的 `README.md`「0009 遷移」。

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 3B.1 | 套用前記下 D1 bookmark:`npx wrangler d1 time-travel info purrdr`(回滾用) | 使用者 | ⬜ |
| 3B.2 | 後台套用遷移 0009:`npx wrangler d1 migrations apply purrdr --remote`;緊接著 `npx wrangler deploy`(兩步連續做,中間舊版 Worker 讀不了新表) | 使用者 | ⬜ |
| 3B.3 | 驗證遷移結果:會員數、有效訂閱數與遷移前一致;`pending_review` 的訂閱有哪些 | 使用者 | ⬜ |
| 3B.4 | 通知網址:App Store Server Notifications Production 與 Sandbox 皆為 `https://purrdr-backend.lean-lean.workers.dev/v1/app-store/notifications`、Version 2;Google Play RTDN 等 Android 上線前再設 | 使用者 | ✅(見 1.8)|
| 3B.5 | app 版本:遞增 `MARKETING_VERSION`(4 處)、`CHANGELOG.md` 寫「登入需要重新登入一次」 | 本 repo(發版 PR) | ⬜ |
| 3B.6 | **使用者本人同意後才發版**(合併進 `master` 觸發 TestFlight) | 使用者 | ⬜ |
| 3B.7 | TestFlight 內部測試以舊版升級:開 app 看到「Signed Out」提示、重新登入一次、通知與主機同步為未開啟、(有兩個訂閱者)帳號頁有待處理提示 | 使用者 | ⬜ |

app 端行為(升級時,#414):
- 啟動先清掉舊的全域通知與同步狀態(`MemberLocalState.removeLegacyGlobalState`:`push.pairings`、`push.registeredTokens`、`push.kinds`、`hostSync.enabled`、`hostSync.journal`;新格式已依會員分區,不受影響)。
- 舊的更新權杖被後台拒絕(401 `invalid_refresh_token`)才登出並提示重新登入;連不上後台時不登出、不清權杖(`MemberUpgradeTests`)。重新登入後通知與同步從「未開啟」開始。
- 兩個訂閱合併後,沒保留的那筆 `pendingReview`,帳號頁提示到商店取消。

**回滾**:D1 migration 不能 down。出問題時 `npx wrangler d1 time-travel restore purrdr --bookmark=<3B.1 的 bookmark>`,再 `npx wrangler rollback` 退回上一版 Worker;還原會丟掉套用後新登入與新訂閱,要在新版 app 發版前決定。新版 app 發出後不能只退後台(舊版 app 讀不了新契約)。

## 3C. 0.55.0 上線順序(#704、#710;ADR-0016、ADR-0017)

0.55.0 的通知種類由後台清單決定(`GET /v1/push-kinds`),主機服務與外掛要送新欄位,所以**預定順序**是:**後台 → 主機服務與外掛 → app**。後台先上,舊版 app 才不會遇到新契約;app 最後發,新版才讀得到種類清單與新事件。遷移與部署由使用者本人執行,app 端不對線上後台做任何寫入。以下驗證指令都不含金鑰:`<存取權杖>` 是登入後的會員存取權杖,自己從登入回應取得,不要寫進文件或留言。

**實際發生的順序(如實記錄,不是預定順序):** 0.55.0 的 app 比後台與主機服務**先**上了 TestFlight。使用者 2026-11-29 回報後台與主機服務現已上線;這份清單的作者無法獨立驗證(沒有後台與主機的存取權),所以下面第 1、2 步的「使用者回報」欄只是轉述,**不是驗證結果**。在後台與主機服務上線之前,TestFlight 上的 0.55.0 讀不到種類清單、主機服務與外掛的新事件也送不出來,那段期間的行為沒有人驗過。之後發版要照預定順序,先確認前一步驗證通過再做下一步。

| # | 步驟 | 驗證方式 | 誰做 | 狀態 |
|---|---|---|---|---|
| 3C.1 | **後台**:套用 0.55.0 的 D1 migration(`npx wrangler d1 migrations apply purrdr --remote`,先記下 `npx wrangler d1 time-travel info purrdr` 的 bookmark 供回滾)再 `npx wrangler deploy`(`raychiutw/purrdr.server`) | `npx wrangler d1 migrations list purrdr --remote` 列出的都已套用;`curl -s -H 'Authorization: Bearer <存取權杖>' https://purrdr-backend.lean-lean.workers.dev/v1/push-kinds` 回 200,JSON 的 `kinds` 含 `blocked`、`done`、`queue_paused`、`daily_limit_reached`,每項有 `name`、`description`、`transports`、`minServiceVersion`、`order`;不帶權杖回 401 | 使用者 | 使用者 2026-11-29 回報已上線(未獨立驗證) |
| 3C.2 | **主機服務與外掛**:purrdr.host 的主機服務 0.16.0 起支援新種類(發行時已到 0.17.0,目前最新是 0.18.0);主機外掛 0.3.0(完成帶工作秒數、方案用量 80%/95% 推播)。在每台測試主機更新主機服務(`purrdr-host-service update`),外掛由 app 的通知開關重新安裝 | 主機服務:`gh release view host-service-v0.17.0 --repo raychiutw/purrdr.host` 與 `gh release list --repo raychiutw/purrdr.host --limit 3` 確認 Release 存在且標 Latest;app 主機清單列顯示的主機服務版本不低於 0.16.0(沒有更新提示)。外掛:`curl -s https://raw.githubusercontent.com/raychiutw/purrdr.host/master/host-plugin/herdr-plugin.toml \| grep '^version'` 印 `version = "0.3.0"`(來源版本);主機上實際裝的版本以 app 通知頁該主機的種類是否可開(外掛太舊會停用並說明)判斷 | 使用者 | 使用者 2026-11-29 回報已上線(未獨立驗證) |
| 3C.3 | **app**:0.55.0(遞增版本號與 CHANGELOG 的發版 PR,合併進 `master` 觸發 TestFlight) | TestFlight 內部測試登入後,主機 tab 首頁(0.55.1 起;0.55.0 在帳號頁「通知」)的「主機通知」→「Notification Types」列出後台清單的全部種類(名稱與說明來自後台);SSH 主機上只給 HTTPS 的種類(`queue_paused`)停用並顯示原因;「通知裝置」頁列出這支裝置。UI 日常組 `DailySmokeUITests.testPlusMemberAccount` 以假後台涵蓋同一條路徑(#710) | 使用者 | 已上 TestFlight(順序早於 3C.1、3C.2,見上) |

**回滾**:後台照 3B 的回滾(`d1 time-travel restore` 與 `wrangler rollback`)。app 已發出後不要只退後台(舊版 app 讀不了新契約)。主機服務與外掛的回滾方式在 purrdr.host 的說明,這裡沒有驗證過。

## 3D. 0.55.1 送審(第一版,不附訂閱商品)

**結果:實際送審並上架的是 0.55.2(補 Privacy Manifest),2026-12-01 App Store 可搜尋到(App Store id 6835416115)。以下 3D.1–3D.7 全部完成。**

詳細稽核、依據與使用者要做的清單在 `submission-0-55-1.md`。這裡只列順序;送審本身要使用者同意才送。

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 3D.1 | 決定:要送的 build、Privacy Manifest 補不補、「購買記錄」申報、年齡分級兩題、供應地區(`submission-0-55-1.md` 第八節) | 使用者 | ✅ |
| 3D.2 | (建議)補 `PrivacyInfo.xcprivacy` 缺口(開機時間 `35F9.1`、檔案時間戳 `C617.1`、App Group `1C8F.1`;Notification Service Extension 補一份),合併後以新 build 送審 | 本 repo(小 PR,需同意) | ✅ |
| 3D.3 | 同步 `docs/site/purrdr/` 到網站(4.5)、核對生效日期(4.4) | 使用者同意後由主 session | ✅ |
| 3D.4 | 模擬器實走 Demo、對照 `review-notes.md`、拍截圖(5.2、1.12) | 使用者 | ✅ |
| 3D.5 | ASC 填完:App 資訊(1.9)、App 隱私(1.11)、年齡分級(1.10)、中繼資料與截圖(1.12)、審查資訊(1.13)、選 build、確認沒有勾訂閱(5.4 略過) | 使用者 | ✅ |
| 3D.6 | 看有沒有 ITMS-91053(2.5)、真機驗通知分組(1.20) | 使用者 | ✅ 2026-12-01 商店版實機驗證完成 |
| 3D.7 | **使用者同意後**提交審查 | 使用者 | ✅ |

## 3E. 推播欄位統一的真機驗證(#1229、ADR-0032;purrdr.server#91、PR #93)

後台(stage 已部署、production 未部署)與 purrdr.host 的新欄位要先到位,本 repo 只能在單元測試驗規則;顯示結果的項目只有真機看得到。後台沒帶新欄位時(舊後台、`agent` 缺)要維持現行顯示。

| # | 步驟 | 驗證方式 | 誰做 | 狀態 |
|---|---|---|---|---|
| 3E.1 | 「需要你」「完成」推播(後台帶新欄位):標題是 Tab 名稱,副標題是「主機 · Workspace」(主機超過 8 個字縮成 7 字加「…」),內文是「Claude 需要你。」之類(Agent 短名,不是小寫的 claude) | 真機收一則通知,對照聊天列的第二行縮寫是否一致 | 主 session | ⬜ |
| 3E.2 | 內文由 Notification Service Extension 依 `loc-key` 與 `loc-args` 自行組出(不依賴系統給的 `body`):確認顯示「Claude 需要你。」而非小寫 claude;繁中與英文系統語言各看一次,同時看 Console 裡 NSE 沒有逾時 | 真機 | 主 session | ⬜ |
| 3E.3 | 開啟「通知顯示內容」後:內文是預覽,標題與副標題不變 | 真機 | 主 session | ⬜ |
| 3E.4 | 改過主機名稱後的推播:副標題沿用後台記的名稱(縮寫),不會變成「新名 · 舊名」;單段副標題(缺 Tab 或後台沒有主機名稱)原樣顯示,不由本機補 | 真機,改名後觸發一則通知 | 主 session | ⬜ |
| 3E.5 | 後台沒帶新欄位(舊 loc-key「有 Agent 需要你。」):顯示照舊 | 對 production 後台(尚未部署新版)收一則 | 主 session | ⬜ |
| 3E.6 | 點推播開到那個聊天,聊天列表上的「目前主機」篩選不變(開到另一台主機的聊天時也一樣) | 真機 | 主 session | ⬜ |

## 3F. 自動備援的合併前人工驗證(#1271、ADR-0033)

備援引擎的規則在單元測試驗過,下面兩項要真主機或真後台才看得到,合併進 0.59.0 整合分支前各跑一次。

| # | 步驟 | 驗證方式 | 誰做 | 狀態 |
|---|---|---|---|---|
| 3F.1 | SSH 橋接上主機服務出示的 `host_identity` 簽章,與 HTTPS 驗到的是同一個指紋(備援開著時 SSH 橋接也驗並記下身分) | 真主機:一台主機存 SSH 加 HTTPS 兩組、開自動備援;先連第一組(SSH)一次,確認主機設定記下了身分;再讓第一組連不上、換到 HTTPS,確認沒有誤報身分不符 | 主 session | ⬜ |
| 3F.2 | 中繼備援的額度行為:額度用完或裝置已滿時當下跳下一組、狀態卡說明、`retryDelay` 到了才再列入 | 真後台:一台主機存 SSH、中繼兩組並同意備援到中繼;用盡當日額度後讓 SSH 連不上,確認不會一直嘗試中繼、狀態卡有說明 | 主 session | ⬜ |

## 3A. 主機服務發行(#198)

主機服務與它的 Release workflow 已搬到公開 repo `raychiutw/purrdr.host`(`host-service-release.yml`,GitHub environment `release`);以下步驟都在那個 repo 做。目前 macOS 執行檔只以 Developer ID 簽章、**不公證**(environment `release` 沒有 App Store Connect API key 時只簽章)。

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 3A.1 | Account Holder 在 Apple Developer 建立 **Developer ID Application** 憑證，匯出 `.p12`(含私鑰) | 主 session | ✅ 2026-11-19,G2 Sub-CA,到期 2027-12-18;私鑰與 `.p12` 在使用者本機 `~/.config/purrdr-developer-id/` |
| 3A.2 | purrdr.host 的 GitHub environment `release`(部署分支限定 `master`)加變數 `APPLE_TEAM_ID`、secret `DEVELOPER_ID_P12`(`base64 -i cert.p12` 的內容)、`DEVELOPER_ID_P12_PASSWORD`;要公證再加 `ASC_KEY_ID`／`ASC_ISSUER_ID`／`ASC_PRIVATE_KEY`(三個都有才公證，目前沒有、只簽章) | 主 session | ✅ 2026-11-19 已在 purrdr.host 設定 `release`(變數與兩個 Developer ID secret);ASC 三個 secret 尚未設定，所以只簽章。`host-service-v0.2.0` 已從 purrdr.host 發佈 |
| 3A.3 | 第一次發行：在 purrdr.host `gh workflow run host-service-release.yml --ref master`(之後在那裡遞增 `host-service/service/Cargo.toml` 的 version 並合併就自動發行;app 不用跟著改版號，更新提示從 GitHub Release 取最新版,#362);確認 Release `host-service-v<版本>` 有 5 個壓縮檔、`SHA256SUMS`、`install.sh`、`install.ps1`,且標為 Latest | 主 session | ⬜ |
| 3A.4 | 驗收：乾淨的 macOS(從瀏覽器下載壓縮檔，有 quarantine;沒公證時 Gatekeeper 的反應也記下來，一行安裝以 curl 下載不帶 quarantine;`codesign -dv --verbose=4`、`spctl -a -vv -t install` 的結果記下來)、Linux、Windows 各跑一次一行安裝 → `pair` → app 掃 QR 連上;再跑一次一行安裝確認是更新、配對保留 | 主 session | ⬜ |
| 3A.5 | 網站加上 `host-service/` 頁(見 4.5) | 主 session | ⬜ |

## 4. 網站(`raychiutw.github.io/purrdr/`)

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 4.1 | 網頁草稿 `docs/site/purrdr/`(首頁、`privacy/`、`support/`、`style.css`),純靜態、無外部資源 | 本 repo | ✅ |
| 4.2 | 把 `REPLACE_ME@example.com`(隱私權政策、支援頁、`review-notes.md`)換成正式聯絡信箱 | 主 session | ✅ lean.lean@gmail.com |
| 4.3 | 複製到 `raychiutw/raychiutw.github.io` 的 `purrdr/` 資料夾並發佈;確認 `https://raychiutw.github.io/purrdr/privacy/` 與 `/support/` 打得開(app 的 `PurrdrLinks` 已指向這兩個網址) | 主 session | ✅ 已上線 https://raychiutw.github.io/purrdr/ |
| 4.5 | 本 repo 的 `docs/site/purrdr/` 改過後要再同步到網站(2026-11-29:隱私權政策補診斷記錄、HTTPS 主機、App 鎖、流量計量等,支援頁的選單路徑與通知不再要 Plus,**送審前要同步,要使用者同意**;2026-11-16:支援頁改成不支援有 passphrase 的私鑰;`style.css` 已與網站上 Prettier 格式化的版本一致;2026-11-18:新增 `host-service/` 主機服務安裝說明，app 的 `PurrdrLinks.hostServiceGuide` 指向它;2026-11-19:主機端搬到 `raychiutw/purrdr.host`,安裝指令與 Releases 連結、隱私權政策與支援頁的外掛來源改指向它，macOS 版改寫成「以 Developer ID 簽章」(目前不公證)) | 主 session | ⬜(2026-11-21:隱私權政策第 5 節補「傳送測試通知時電腦名稱只用在通知標題、不保存」,隱私標籤不變,見 `privacy-labels.md`) |
| 4.4 | 隱私權政策的生效日期改成實際發佈日(2026-11-29 暫填,0.55.1 稽核補了診斷記錄、HTTPS 主機、App 鎖等說明;**發佈到網站那天要再核對**;0.61.0 改了中繼模式的說明,使用者 2026-12-24 決定:中英文的生效日期都改成 0.61.0 正式上架那天) | 主 session | ⬜ |

## 5. 送審

| # | 步驟 | 誰做 | 狀態 |
|---|---|---|---|
| 5.1 | 依 `review-notes.md`「送審前的前提」逐項確認(後台、商品、通知網址、網站、信箱) | 主 session | ⬜ |
| 5.2 | 以送審 build 在模擬器手動走一遍 Demo,核對 `review-notes.md` 的 Demo 描述(#36 驗收條件)。Demo 入口只有兩處(#741):導覽頁的文字連結「Start Demo Mode」、帳號與設定「General」第一列的「Demo Mode」開關;進去後每個 tab 都有「Demo Mode · End Demo」膠囊,iPhone 與 iPad 都要看過膠囊位置(浮動 tab 膠囊上方) | 主 session | ⬜ |
| 5.3 | Sandbox 帳號在 TestFlight build 實測：登入、試用購買、恢復購買、兌換 Offer Code、刪除會員 | 主 session | ⬜ |
| 5.4 | 版本頁勾選兩個訂閱商品一起送審，提交(**目前 Purrdr Plus 編譯開關在 Release 是關閉的,第一版不附訂閱商品,略過 5.3 的購買項目與本列**) | 主 session | ⬜ |
| 5.5 | **Purrdr Plus 編譯開關(#676)**:`PURRDR_PLUS_ENABLED`(app target 的 build setting,經 Info.plist `PurrdrPlusEnabled` 進 app)Release = NO、Debug = YES;`scripts/plus-enabled.sh Release` 要印出 `NO`(CI 守門:`.github/workflows/ci.yml` 的 `plus-flag` job,Release 若不是 NO 就失敗;上架版畫面由 `DailySmokeUITests.testStoreBuildAccount` 以 `-uiTestingPlusOff` 模擬驗收)。**目前狀態:關閉**,TestFlight 與 App Store 是同一個 Release build | 本 repo | ✅ |
| 5.6 | **之後開放 Plus**:把 Release 的 `PURRDR_PLUS_ENABLED` 改成 YES、同步改 CI 檢查的預期值,送審時在審核說明寫清楚訂閱與主機同步(Guideline 2.3.1),附測試帳號(登入方式與密碼寫在審核說明,審核員要能登入並看到主機同步)與 sandbox 購買步驟,並在版本頁勾選訂閱商品。不做遠端開關,也不用 `AppTransaction` 判斷安裝來源 | 主 session | ⬜ |

## repo 裡仍是佔位的值

無(2026-11-19 起後台設定與 app 的 `BackendConfiguration` 都已是真值)。
