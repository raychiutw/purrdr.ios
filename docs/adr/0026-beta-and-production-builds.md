# ADR-0026:beta 與正式分開建置,以建置設定分環境

日期:2026-12-05
狀態:已決定(spec #881;本票 #882 實作建置設定與守門)。

要讓 TestFlight 的使用者先試新版(連獨立的 stage 後台、主機服務 beta 頻道),又不能讓上架的版本沾到 stage。決定:

- **同一個 bundle id、同一個 App Store Connect app**,以建置設定分環境:build setting `PURRDR_APP_ENVIRONMENT`(`beta`／`production`)與 `PURRDR_BACKEND_URL`,經 Info.plist 的 `PurrdrAppEnvironment`、`PurrdrBackendURL` 進 app,只在 app 入口(`BackendConfiguration`)讀一次,轉成 `AppBackend`(Features)。做法比照 `PURRDR_PLUS_ENABLED`(#676)。
- **預設是正式**:專案裡 Debug 與 Release 都是 production;beta 只在建置 beta build 時以命令列覆寫(`scripts/app-environment.sh beta-settings` 印出設定,流程在 #910)。沒寫、沒被取代、非 https 一律退回正式網址,漏了覆寫只會連到正式後台,不會讓正式版連到 stage。
- **stage 網址不進原始碼與正式 build**:它只出現在 `scripts/app-environment.sh`(beta 覆寫用),所以正式 build 的 Info.plist 與執行檔沒有它。
- **守門**:CI 的 `app-environment` job 確認 Release 是 production 且網址不是 stage(`scripts/app-environment.sh check-release`,守門本身由 `scripts/tests/app-environment-test.sh` 的 mutation 案例驗證);正式 build archive 後以 `scripts/scan-archive-for-stage.sh` 掃 Info.plist 與整個 app,含 stage 網址就失敗(接線在 #911)。
- **後台由 app 環境決定**:`push.install` 傳給主機的後台 endpoint(`PushSettings.endpoint`)跟著環境;主機服務照 app 傳入的 endpoint 送。
- **APNs 兩個環境都是 production**(TestFlight 與 App Store 都是 production APNs;`PushSettings.environment` 只看 DEBUG,不隨 beta／正式變動)。本票只確認、不改。
- **beta build 只發 TestFlight;上架的 build 另外建置**,不拿同一個 build 送審,送審前正式 build 要另外在 TestFlight 驗一次。beta 在 master 合併後自動出,正式 build 只在使用者下令時手動觸發。

## 與 ADR-0022 的關係

ADR-0022 的「切換前 `master` 與整合分支都不升版號」是為了讓重寫在 `integration/0.56.0` 做完、一次發版,避免半套的新架構被自動發到 TestFlight 或上架。本 ADR 是**切換之後**的發行方式:0.56.0 切換完成後,master 合併才會自動出 beta build(版本號照常遞增與 CHANGELOG 規則),正式 build 另外手動發。兩者不衝突:切換前仍不升版號、不發 build;本 ADR 的設定與守門可以先合進整合分支,因為預設值(production)不改變任何現有 build 的行為。

## 考慮過但不採用

- **另開一個 bundle id／App Store Connect app 給 beta**:推播憑證、Sign in with Apple、App Group、StoreKit 都要再設一套,且兩個 app 的使用者資料(Keychain、主機清單)互不相通。
- **執行時開關或遠端設定切環境**:App Review Guidelines 2.3.1 不接受,也讓正式 build 帶著 stage 網址。
- **兩個網址都編進程式、執行時依環境挑**:正式 build 的執行檔會含 stage 網址,無法用「掃描不含 stage」守門。

## Consequences

- beta 與正式是兩次不同的建置,正式版沒有在 beta 實測過的那個二進位,所以送審前要另外在 TestFlight 驗一次。
- 新增後台網址相關設定時要同步更新 `scripts/app-environment.sh` 與守門測試。
