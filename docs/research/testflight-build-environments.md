# TestFlight 測過的 build 直接送審，同時連 production 後台：做法與業界範例

日期：2026-12-12。對象：Purrdr iOS（ADR-0026 的後續討論）。

## 結論

1. **可以，而且這是 Apple 預設的流程。** 送審就是在 App Store Connect 的版本頁「選一個已上傳的 build」，TestFlight 裡的 build 就在那份清單上。前提是那個 build **本來就連 production**：build 上傳後不能改，App 裡也沒有可靠的方法在執行時分辨「TestFlight」和「審查中」（兩者 StoreKit 都是 sandbox）。
2. **業界常見的做法是「送審的 App 只出 production build」**。staging 不是只在 Debug／本機用（Signal），就是放在**另一個 bundle id、另一個 App Store Connect app**（Firefox Beta、Wikipedia Alpha、WordPress Alpha）。我在這幾個 repo 裡沒找到「同一個 App 同時發 stage 和 production 兩種 build 到 TestFlight」的例子。Purrdr 現在卡住，就是因為走了這條路。
3. **建議 Purrdr 改成：合併 master 出的 build 就連 production**，上傳 TestFlight 內部群組，當作 release candidate；要上架時直接拿同一個 build 送審。stage 後台只留給 Debug 和本機。代價是**後台要先部署、只做向後相容的變更**（expand/contract），因為 TestFlight 的 build 從第一天起就打 production。
4. 執行時依安裝來源切換（`AppTransaction.environment`）**不可行**：TestFlight 與 App Review 都在 sandbox，照這個值切，審查員會連到 stage。隱藏的切換開關則牴觸 App Review Guidelines 2.5.19（hidden features）。

---

## 1. Apple 對 TestFlight build 與送審的規則

### 1.1 同一個 build 能不能從 TestFlight 直接送審：可以

- Apple TestFlight 頁面寫：「Any builds you've already added in TestFlight will appear in App Store Connect. Simply select the build you wish to publish and submit it for review.」（https://developer.apple.com/testflight/）
- App Store Connect Help〈Choose a build to submit〉：送審前「choose a build from those you've uploaded for the version」；「You can only associate one build with each app version. However, you can change the build as often as you want until you submit the version to App Review.」另外，如果前一版已經是 Ready for Distribution，清單「only includes builds you have uploaded since that version was released」。（https://developer.apple.com/help/app-store-connect/manage-builds/choose-a-build-to-submit）
- API：`PATCH /v1/appStoreVersions/{id}/relationships/build`（「Change the build that is attached to a specific App Store version」）。（https://developer.apple.com/documentation/appstoreconnectapi/app-store-versions）
- fastlane `upload_to_app_store`（deliver）：`build_number`「If set the given build number (already uploaded to iTC) will be used instead of the current built one」，`skip_binary_upload`「Skip uploading an ipa or pkg」，並寫明「deliver allows you to promote an existing build to production」。（https://docs.fastlane.tools/actions/upload_to_app_store/）
- 實際範例：Wikipedia iOS 的 `submit_appstore` lane「builds nothing - it submits a build v2_deploy_beta already uploaded to TestFlight」。它先用 `verify_testflight_build` 確認該 version/build 存在而且狀態是 `VALID`，再以 `skip_binary_upload: true` 搭配 `build_number` 送審。（https://github.com/wikimedia/wikipedia-ios/blob/main/fastlane/Fastfile）
- 例外：用「TestFlight Internal Only」上傳的 build，「You can only add builds with this indicator to internal tester groups—you can't submit them for external testing or to customers.」（https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers）

### 1.2 上傳後能不能改：不能改內容，只能換 build

- 〈Upload builds〉：「The build string is used to uniquely identify the build throughout the system.」（https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds）
- 我**沒找到** Apple 明文寫「上傳後的二進位不可修改」。不過 App Store Connect 和 API 都沒有編輯二進位的入口（API 對 build 只有讀取、加群組、掛到版本等關聯操作），而且 build 是簽過章的 ipa。所以實務上要改任何內容（包括 Info.plist 裡的後台網址），都得重新建置、用新的 build 號上傳。這點是**推論，未查證到明文**。
- 能改的是 build 外圍的資料：掛到哪個 App Store 版本（送審前可以一直換）、放進哪些群組、提前讓它到期（expire）。

### 1.3 TestFlight 群組與自動分發

| 項目 | 內部（internal） | 外部（external） |
| --- | --- | --- |
| 人數 | 最多 100 位 App Store Connect 使用者 | 最多 10,000 人，可用 public link |
| 審查 | 原文只寫「If you invite external testers, your beta build may require review」；內部是否免審**沒有明文**，但 Apple 的外部流程說明都只針對外部 | 第一個 build 要經 TestFlight App Review，「later builds for the same version might not」；同版本同時只能有一個 build 在審；24 小時內最多送 6 個 |
| 自動分發 | 群組可勾「Enable automatic distribution」；Xcode Cloud 的 build 一律要手動加 | 加 build 進群組後，審過才分發；可勾「Automatically notify testers」 |
| 期限 | 90 天 | 90 天 |

出處：https://developer.apple.com/help/app-store-connect/test-a-beta-version/overview-of-testflight 、https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers 、https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers 、https://developer.apple.com/testflight/

- 送審後 build 不會自動從 TestFlight 消失：「testers who received an invitation to test will still be able to test your build even after it goes live on the App Store」，除非手動 expire。（overview-of-testflight 同上）
- **API**：`POST /v1/betaGroups/{id}/relationships/builds`（把 build 加進群組，這只改資料、不重建）；`betaGroup` 的屬性有 `isInternalGroup`、`hasAccessToAllBuilds`、`publicLinkEnabled`、`publicLinkLimit` 等；外部審查走 Beta App Review Submissions。（https://developer.apple.com/documentation/appstoreconnectapi/beta-groups 、https://developer.apple.com/documentation/appstoreconnectapi/betagroup/attributes-data.dictionary 、https://developer.apple.com/documentation/appstoreconnectapi/prerelease-versions-and-beta-testers）
- fastlane `upload_to_testflight`：`distribute_external`、`groups`、`submit_beta_review`、`distribute_only`（「Distribute a previously uploaded build」），還有 `build_number`。（https://docs.fastlane.tools/actions/upload_to_testflight/）
- 「TestFlight Internal Only」在 export 階段設定，xcodebuild 的 export options key 是 `testFlightInternalTestingOnly`（Bool）。這個 key 名稱我在 Apple 網頁上沒找到，資料來自 `xcodebuild -help` 的轉述（例：https://qiita.com/taji-taji/items/2446b71dbfbce33a8258），**本機沒有 Xcode，未查證**。另有論壇回報這個旗標一度沒有生效（https://developer.apple.com/forums/thread/759317，非 Apple 員工回答）。

---

## 2. 執行時判斷安裝來源

### 2.1 StoreKit 2 `AppTransaction.environment`

- `AppStore.Environment` 有三個值：`production`「the production server environment」、`sandbox`「the sandbox server environment」、`xcode`「the StoreKit Testing in Xcode environment」。（https://developer.apple.com/documentation/storekit/appstore/environment）
- `AppTransaction.environment`：「The server environment that signs the app transaction.」文件**沒有**逐一列出 TestFlight、App Store、App Review 各對到哪個值。（https://developer.apple.com/documentation/storekit/apptransaction/environment）
- `AppTransaction.shared` 在「user isn't authenticated with the App Store」時會拋錯，而且可能需要網路。（https://developer.apple.com/documentation/storekit/apptransaction/shared）也就是說，啟動時要用它決定連哪個後台，就得處理離線和拋錯。

各情境對應（依 Apple 文件推得）：

| 情境 | 值 | 依據 |
| --- | --- | --- |
| Xcode 搭配 StoreKit 設定檔 | `xcode` | `AppStore.Environment` 文件 |
| TestFlight | `sandbox` | 「Apps downloaded from TestFlight will automatically operate in a sandbox environment.」（https://developer.apple.com/help/app-store-connect/test-a-beta-version/testing-subscriptions-and-in-app-purchases-in-testflight） |
| App Review 審查期間 | **很可能是 `sandbox`**（文件只針對 IAP／receipt，沒有針對 `AppTransaction.environment` 明寫） | 「App Review evaluates your In-App Purchases in the same sandbox environment you use for testing.」（https://developer.apple.com/help/app-review/before-submitting-for-review/configure-in-app-purchases）；verifyReceipt 文件：「Use the test environment URL … when testing your app in the sandbox and while your app is in review」，並建議先打 production、收到 `21007` 再打 sandbox，「in testing, in review by App Review, or live in the App Store」都不必切換。（https://developer.apple.com/documentation/storekit/validating-receipts-with-the-app-store） |
| App Store 上架 | `production` | 同上 |

- **`AppTransaction.environment` 在審查期間的實際值：未查證。** 我沒找到 Apple 員工在 Developer Forums 上的直接回答：thread 848670 的 DTS 回覆只叫人看 App Store Server API 文件（https://developer.apple.com/forums/thread/848670）；thread 771083 回報 TestFlight 拿到的 `Transaction.environment` 是 nil，沒有 Apple 回覆（https://developer.apple.com/forums/thread/771083）；thread 823953 回報審查時 `originalAppVersion` 是 "1.0"（sandbox 的特徵），但 receipt URL 的結尾卻是 `receipt` 而不是 `sandboxReceipt`，也沒有 Apple 回覆（https://developer.apple.com/forums/thread/823953）。
- **對 Purrdr 的意義**：TestFlight 和審查（至少在 StoreKit 層）都是 sandbox，所以「sandbox 就連 stage」會讓審查員連到 stage。這條路不能用來「讓 TestFlight 連 stage、送審連 production」。

### 2.2 舊做法：`appStoreReceiptURL` 的 `sandboxReceipt`

- `Bundle.appStoreReceiptURL` 從 iOS 18、macOS 15 起 deprecated，訊息是「Use AppTransaction.shared and Transaction.all from StoreKit.framework instead」。文件也寫 sandbox 與 Xcode 環境一開始沒有 receipt，「Apps get a receipt after the tester completes the first in-app purchase」。（https://developer.apple.com/documentation/foundation/bundle/appstorereceipturl）
- 判斷 URL 最後一段是不是 `sandboxReceipt` 是社群的慣用法，Apple 文件**沒有**把它列為判斷安裝來源的方法；thread 823953 還回報審查期間這個判斷不準。**不建議使用。**

---

## 3. 業界做法比較

### 3.1 A：單一 production build，TestFlight 就是送審前最後一關（release candidate）

- **Wikipedia iOS**：production app 的 `internal_beta`、`external_beta`、`beta`（release candidate）lane 都用 `Release` 建置同一個 production scheme；`submit_appstore` 不重建，直接送 TestFlight 上那個 build。（https://github.com/wikimedia/wikipedia-ios/blob/main/fastlane/Fastfile）
- **WordPress iOS**：「Every trunk push uploads WordPress and Jetpack to the **internal** TestFlight group」，之後依序推到 Nightly、public beta 群組。「Each promotion is a metadata-only App Store Connect call that adds an existing build to an external group — no rebuild.」（https://github.com/wordpress-mobile/WordPress-iOS/blob/trunk/docs/testflight-promotion.md）
- **Signal iOS**：staging 只能在 `#if DEBUG` 下透過 scheme 環境變數 `USE_STAGING=1` 開啟，其他情況一律 `.production`（https://github.com/signalapp/Signal-iOS/blob/main/SignalServiceKit/Environment/TSConstants.swift）。換句話說，所有分發出去的 build 都是 production。
- 優點：測過的二進位就是上架的二進位；TestFlight 裡只有一種 build，不會混淆；不必另開 App。
- 缺點：測試者用的是正式後台與正式資料；後台改動在 TestFlight 階段就會碰到 production，所以後台必須先部署並保持向後相容（見 3.5）。

### 3.2 B：另一個 bundle id、另一個 App Store Connect app 給 beta／staging

- **Firefox iOS**：`Firefox.xcconfig`（`org.mozilla.ios.Firefox`，`CHANNEL = release`）、`FirefoxBeta.xcconfig` 與 `FirefoxStaging.xcconfig`（都是 `org.mozilla.ios.FirefoxBeta`、顯示名稱「Firefox Beta」、`CHANNEL = beta`、各自的 entitlements 與 URL scheme）、`Fennec.xcconfig`（`org.mozilla.ios.Fennec`，開發用）。（https://github.com/mozilla-mobile/firefox-ios/tree/main/firefox-ios/Client/Configuration）
- **Wikipedia iOS**：`alpha` lane 以 `Alpha` scheme／configuration 上傳到 `org.wikimedia.wikipedia.tfbeta`，`design_review` 上傳到 `org.wikimedia.wikipedia.tfalpha`，都是另外的 App Store Connect app。（同上 Fastfile）
- **WordPress iOS**：prototype build 用 `Release-Alpha` configuration、另一個 team（`Common.alpha.xcconfig` 的 `DEVELOPMENT_TEAM`、`group.org.wordpress.alpha`），以 enterprise 簽章發到 Firebase App Distribution，不經 TestFlight。（https://github.com/wordpress-mobile/WordPress-iOS/blob/trunk/fastlane/lanes/build.rb）
- **Firebase** 建議每個環境一個 Firebase project；依發行狀態區分的變體（例如 debug 與 release）「register each variant with a separate Firebase project」，避免測試資料汙染正式資料。（https://firebase.google.com/docs/projects/dev-workflows/overview-environments 、https://firebase.google.com/docs/projects/dev-workflows/general-best-practices）
- 優點：兩支 App 可以同時裝，桌面上就分得出來，stage 資料和 production 互不干擾。
- 缺點（ADR-0026 已列）：推播、Sign in with Apple、App Group、StoreKit、Extension 的 id 都要多設一套，兩支 App 的 Keychain、主機清單也不相通。對單人開發的負擔最大。

### 3.3 C：執行時切換（隱藏開關、依安裝來源）

- 依安裝來源：不可行，原因見 2.1（TestFlight 與審查都是 sandbox；`AppTransaction.shared` 還可能拋錯或要網路）。
- 隱藏開關：App Review Guidelines **2.5.19**「Don't include any hidden, dormant, or undocumented features in your app; your app's functionality should be clear to end users and App Review.」另外 **2.3.1(a)** 要求新功能「must be described with specificity in the Notes for Review」。（https://developer.apple.com/app-store/review/guidelines/）
  - 補充更正：ADR-0026 引用的是「2.3.1 不接受」，但現行條文中直接規範隱藏功能的是 **2.5.19**；2.3.1(a) 講的是在 Notes for Review 寫清楚功能。
- Signal 的做法是把切換限定在 `#if DEBUG`、而且只吃 Xcode scheme 環境變數，出貨的 build 根本沒有開關（見 3.1）。如果要在正式 build 放開關，就只能公開寫在審查說明裡，而且正式二進位會帶著 stage 網址，等於破壞 ADR-0026「掃描不含 stage」的守門。

### 3.4 D：feature flag／遠端設定，搭配單一 production 後台

- 做法是新功能用旗標關著上線，TestFlight 或特定測試帳號再打開，所有人都打同一個 production 後台。Firebase Remote Config 支援條件與範本版本管理（https://firebase.google.com/docs/remote-config/templates）。
- 規範：旗標要控制的是「已經寫在二進位裡、審查員看得到或已在審查說明寫明的功能」，不能拿來在上架後下載新功能（2.5.2：「nor may they download, install, or execute code which introduces or changes features or functionality of the app」）。用旗標把已審過的功能延後開啟屬常見做法，但 Apple 文件沒有逐條核准這種用法，**灰色地帶的界線未查證**。
- 對 Purrdr：它解決的是「新功能先給少數人」，不是「後台資料分兩套」。可以搭配 A 使用，不能取代 A。

### 3.5 後台 API 相容性的常見做法

- **向後相容**：Google AIP-180：「Existing client code must not be broken by a service updating to a new minor or patch release」；可以新增欄位，不能移除或改名（改名等於刪除加新增），也不能改變語意。（https://google.aip.dev/180）
- **先部署後台、再發 App**：App Review 2.1(a) 要求送審時「turn on your back-end service」（https://developer.apple.com/app-store/review/guidelines/）。換句話說，送審的 build 用到的後台功能，在送審當下就得已經在 production 上。而且舊版 App 會在使用者手機上留很久：phased release 期間「apps and app updates in phased release can be manually downloaded from the App Store by anyone at any time」，暫停總計最多 30 天（https://developer.apple.com/help/app-store-connect/update-your-app/release-a-version-update-in-phases）。後台必須同時服務新舊版。
- **expand／contract**（先擴充、等舊版用量降下來再收斂）：資料庫先加欄位或表，部署能同時讀寫新舊格式的後台，再發 App；確認舊 App 不再使用後，才移除舊欄位。D1 migration 以 `wrangler d1 migrations apply` 套用，文件沒有描述回滾（https://developers.cloudflare.com/d1/reference/migrations/），所以 migration 要寫成只增不刪。
- **Cloudflare Workers 漸進部署**：Workers 支援 gradual deployments 與 version affinity（同一把 key 的請求送到同一版）；文件提醒在新舊版之間呼叫時可能碰到「the API contract is different」。（https://developers.cloudflare.com/workers/configuration/versions-and-deployments/gradual-deployments/）
- **API 版本**：有破壞性變更時開新路徑或新版本號，舊的繼續服務（AIP-180 對 major version 的處理）。主機服務已經在用「協定只增不改，列舉加未知值」的規則（purrdr.ios AGENTS.md「0.56.0 之後的架構」），後台可以比照。

---

## 4. 對 Purrdr 的建議

### 4.1 現況與為什麼會卡

- ADR-0026：同一個 bundle id、同一個 App Store Connect app，beta 連 stage、正式連 production，兩種 build 都上 TestFlight，「不拿同一個 build 送審」。（purrdr.ios `docs/adr/0026-beta-and-production-builds.md`）
- AGENTS.md：兩種 build 的 build 號都是 `GITHUB_RUN_ID`，內部群組「內部測試」自動分發，而且 beta 的版本號在發版前會等於正式版本號（ADR-0026 2026-12-11 更新）。所以同一個群組裡，**最新上傳的 build 號最大，不論它是 stage 還是 production**。TestFlight 把最新的 build 推給測試者，結果測試者手上的 App 會隨著上傳順序在 stage 和 production 之間跳來跳去，連帶讓中繼配對的資料對不上。這是使用者遇到的問題的直接原因；「TestFlight 自動更新到群組裡最新 build」這部分是依操作經驗推論，**Apple 文件中未查證到明文**。

### 4.2 建議：改走 3.1（單一 production build、TestFlight 當 release candidate）

這相當於修改 ADR-0026，需要開一份新的 ADR 取代它的「beta 連 stage」部分。

要改的地方：

1. **`testflight-beta.yml`**：不再以 `scripts/app-environment.sh beta-settings` 覆寫成 stage；合併 master 出的 build 就是 production 設定，archive 後同樣跑 `scripts/scan-archive-for-stage.sh`。它就是 release candidate。
2. **送審改成「選既有 build」**：`testflight-production.yml` 改為不重建，只做 preflight（版本號、CHANGELOG、Release 尚不存在），然後把指定的 TestFlight build 掛到 App Store 版本（`PATCH /v1/appStoreVersions/{id}/relationships/build`，或 fastlane `upload_to_app_store(build_number:, skip_binary_upload: true)`）並建立 GitHub Release。比照 Wikipedia，先確認 build 存在而且是 `VALID`。也可以先維持手動，在 App Store Connect 網頁上選 build。
3. **版本號規則簡化**：既然 beta 就是正式候選，`beta-version.sh` 的 max(tag, 專案版本) 與 `check-formal` 的「正式 ≥ beta」可以改成「送審的 build 版本號 = 專案版本」。注意：App Store 版本的版本號必須和 build 的 `CFBundleShortVersionString` 相同；tag 算法產生的 `0.58.N` 那種 build，不能掛到 `0.59.0` 的 App Store 版本。發版前最後一個 build 必須是專案版本已經遞增後的那一次合併。
4. **`AppEnvironment.versionLabel` 的 `beta` 字樣**：這個字樣不再對應後台。如果要保留「這是 TestFlight 版」的提示，只能拿來顯示，**不能**拿來決定後台（理由見 2.1）。
5. **stage 後台留給**：Debug build（Xcode 直接跑）與後台自己的驗證。要讓正式 build 完全不含 stage 網址，就維持 ADR-0026 的「預設 production、命令列覆寫」與掃描守門，只是 CI 不再對 TestFlight build 做覆寫。
6. **後台流程**（使用者手動部署 Cloudflare Workers + D1）：
   - 規則：**後台先部署 production，再合併會用到它的 App 變更**，因為合併 master 之後 TestFlight 的 build 就會打 production。
   - D1 migration 只增不刪（expand），移除欄位要等舊 App 不再使用（contract）。
   - API 只增不改；App 遇到未知欄位或列舉要能容忍（比照主機服務協定）。
   - 後台要先在 stage 驗過再部署 production：用 Debug build 連 stage 測，或用 Workers 的 versions／gradual deployments 先放一小部分流量。
7. **TestFlight 群組**：維持內部群組自動分發（每次合併）。外部測試者另開群組，挑幾個 build 用 `POST /v1/betaGroups/{id}/relationships/builds` 推上去，第一個 build 要經 beta review。做法比照 WordPress 的「metadata-only promotion」。
8. **文件**：AGENTS.md 的 TestFlight 段落、`docs/launch/checklist.md` 的 2B（「正式 build 要另外在 TestFlight 驗一次」可以刪掉，因為送審的就是測過的那個）、`scripts/check-beta-workflow.sh`／`check-production-workflow.sh` 與它們的 mutation 測試。

風險：

- **測試者用的是正式後台**：測試者建立的中繼配對、推播註冊都是正式資料。只有少數測試者時，影響不大；但後台若有計費或用量上限，要把這些用量算進去。
- **沒有「在 TestFlight 上試 stage 後台」的管道**：後台的新功能只能在 Debug build 上對 stage 驗證，或先上 production、用旗標關著（3.4）。
- **後台部署順序錯了就直接影響 TestFlight 使用者**（也就是使用者手上的 App 和日後上架的 App）：要靠「後台先部署、只增不改」的紀律。單人手動部署時，建議在發版 PR 的 checklist 加一項「依賴的後台變更已部署 production」。
- **版本號**：見第 3 點。弄錯的話，App Store Connect 會不讓你把 build 掛到版本上，送審就會失敗。不過這只會擋住送審，不會發出錯誤的版本。

### 4.3 如果還是需要給測試者用 stage

只有在「測試者需要長期用 stage 資料」時才值得做，走 3.2：另開 `com.raychiu.purrdr.beta` 一類的 bundle id 與 App Store Connect app（Firefox Beta、Wikipedia Alpha 的做法），接受 ADR-0026 列出的設定成本（推播、Sign in with Apple、App Group、StoreKit、Extension 各一套）。至少要避免**同一個 App 同時有兩種後台的 build**。若只是想保留 stage build 給自己，可以用「TestFlight Internal Only」上傳，並放在一個**沒有開自動分發**的獨立內部群組。不過內部群組共用 App 的資料，裝了還是會覆蓋正式 build，所以只適合開發者自己，不適合測試者。

---

## 未查證的點

- App Review 審查期間 `AppTransaction.environment` 的實際值。Apple 只明寫審查用 sandbox 測 IAP、驗 receipt，沒有對 `AppTransaction.environment` 明寫；Forums 上也沒找到 Apple 員工的回答。
- Apple 明文寫「上傳後的 build 不可修改」：沒找到原文，目前是依 App Store Connect／API 沒有編輯入口推論。
- 內部測試者是否完全免 beta review：Apple 只寫外部「may require review」，沒有明寫內部免審。
- TestFlight App 會自動更新到群組裡 build 號最大的 build：屬操作經驗，沒找到 Apple 原文。
- `testFlightInternalTestingOnly` export option 的 key 名稱與目前 Xcode 是否確實生效：來源是 `xcodebuild -help` 的轉述與論壇，本機沒有 Xcode 可確認。
- 用遠端旗標延後開啟「已在審查說明列出的功能」與 Guideline 2.5.2／2.5.19 的界線：沒有 Apple 明文。
- D1 migration 的回滾與 Time Travel：migration 文件沒有提到，未另查。
- Firefox iOS 的 release channel 是否也先上 TestFlight 再送審：只看了 xcconfig，沒看 CI 流程。
