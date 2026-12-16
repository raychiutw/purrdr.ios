# ADR-0026:beta 與正式分開建置,以建置設定分環境

日期:2026-12-05
狀態:已決定(spec #881;本票 #882 實作建置設定與守門)。**2026-12-12:「同一個 bundle id、同一個 App Store Connect app」與「不拿同一個 build 送審」兩段已被 ADR-0035 取代(Beta App 另開 bundle id);其餘(建置設定分環境、守門、beta 版本號)續用。**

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

## beta 版本號(2026-12-09 更新,#1207)

beta 每次合併都要讓 TestFlight 一眼看出有更新,所以 beta 的 `CFBundleShortVersionString` 在**建置時**算出、不 commit 進 master:

- `scripts/beta-version.sh`:max(tag 算法, 專案版本),以 x.y.z 數字比較。tag 算法 = 最近一個正式版 tag `v<x.y.z>`(必須是該 commit 的祖先)的 `x.y.(z+N)`,N = 該 tag 之後沿 first-parent 的 commit 數(master 上就是 tag 之後合併的次數),例:`v0.58.0` 之後第 7 次合併 → `0.58.7`;專案版本 = 該 commit 的 `project.pbxproj` 的 `MARKETING_VERSION`(8 處必須一致,否則失敗)。無狀態、同一個 commit 重算得同一個值;tag 前進後從新 tag 重算。沒有 tag 就失敗(beta workflow 的 checkout 要 `fetch-depth: 0`、`fetch-tags: true`)。
- beta workflow 以 xcodebuild 命令列 `MARKETING_VERSION=<算出的值>` 一次覆寫所有 target;專案檔的 8 處 `MARKETING_VERSION` 不動(只在發版 PR 改),所以 CHANGELOG 檢查、正式 build 與 `production-preflight.sh` 的既有規則不受影響。archive 後核對 app 與每個 extension 的版本都是算出的值。build 號仍是 `GITHUB_RUN_ID`。
- 格式依據(Apple 官方文件):`CFBundleShortVersionString` 必須是三段以句點分隔的整數、只含 0-9 與句點,所以不能寫 `-beta`(app 內的 `beta` 字樣來自 `AppEnvironment.versionLabel`)。
- **與正式版的順序(2026-12-12 已由 ADR-0035 取消:兩顆 App 版本互不相干,check-formal 已移除)**:正式版號大於或等於同一 commit 的 beta 版號。發新版時專案版本就是 beta 版本,所以等於也通過;熱修要把 patch 加到不低於當時 beta(`0.58.N`)。`production-preflight.sh` 以 `beta-version.sh check-formal` 強制,避免在 TestFlight 已有較高 beta 版本的 App 上再送較低的正式版本(Apple 沒有明文規定能不能這樣送;論壇有被擋的回報,所以保守處理)。
- 已知限制:序號依賴 master first-parent 歷史,不可 force push 讓 commit 數倒退(master 本來就禁止);revert 也是一個新的 commit,只會讓序號繼續增加。

### 更新(2026-12-11):取 max(tag 算法, 專案版本)、正式版可等於 beta

原規則只看 tag:發版 PR 把專案版本遞增到 0.59.0、但 `v0.58.0` 之後的 tag 要等正式 build 成功後才建立,所以合併 master 出的 beta 是 `0.58.N`,和即將發的 0.59.0 對不上。改為 beta = max(tag 算法, 專案版本):

- 專案版本已遞增而 tag 還舊 → beta 就是專案版本(例 0.59.0);專案版本不大於 tag 算法結果(兩個正式版之間的平常 master)→ 維持每次合併遞增。
- `check-formal` 由「大於」改為「大於或等於」:發新版時 beta = 正式版本號,嚴格大於會讓每次發新版都被自己的 beta 擋下。仍拒絕正式版低於 beta(例如熱修比 tag 算法結果低)。`greater` 子命令語意不變。
- 取捨:發版前同一個版本號(0.59.0)會有多個 beta build,TestFlight 靠 build 號(`GITHUB_RUN_ID`,全 repo 單調)區分,App Store Connect 允許同版本多個 build;失去的是「版本號每次都變」的一眼辨識性,只在發版前那段時間發生。
- 正式版 tag 建立後,專案版本等於 tag,beta 回到從該 tag 起算 `+N`。
- 更新 2026-12-16(#1388):只改 `**/*.md` 與 `docs/**` 的合併不出 beta build(`testflight-beta.yml` 的固定 `paths-ignore`,守門腳本要求不多不少)。版本號以 tag 之後的 commit 數計(`scripts/beta-version.sh`),與有沒有出 build 無關,所以略過的合併不影響版本號的遞增與正確性,只是少一個 build。

## 考慮過但不採用

- **另開一個 bundle id／App Store Connect app 給 beta**:推播憑證、Sign in with Apple、App Group、StoreKit 都要再設一套,且兩個 app 的使用者資料(Keychain、主機清單)互不相通。
- **執行時開關或遠端設定切環境**:App Review Guidelines 2.3.1 不接受,也讓正式 build 帶著 stage 網址。
- **beta 把版本號 commit 進 master**:每次合併都要改專案檔,CHANGELOG 檢查(目前版本要有段落)與 production preflight 會逐次失敗。
- **beta 版本號從更高的區間起算(例如 `0.58.100+N`)**:熱修版本仍小於已存在的 beta,沒有解決順序問題,只是讓版本號難看。
- **兩個網址都編進程式、執行時依環境挑**:正式 build 的執行檔會含 stage 網址,無法用「掃描不含 stage」守門。

## Consequences

- beta 與正式是兩次不同的建置,正式版沒有在 beta 實測過的那個二進位,所以送審前要另外在 TestFlight 驗一次。
- 新增後台網址相關設定時要同步更新 `scripts/app-environment.sh` 與守門測試。
