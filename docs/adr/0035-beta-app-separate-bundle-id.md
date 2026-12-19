# ADR-0035:Beta App 與正式 App 分成兩顆 App(各自的 bundle id 與 App Store Connect app)

日期:2026-12-12。
狀態:已決定(使用者 2026-12-12 選定方案 B);取代 ADR-0026 的「同一個 bundle id、同一個 App Store Connect app」與「不拿同一個 build 送審」兩段,ADR-0026 其餘(建置設定分環境、守門、beta 版本號)續用。

## 問題

ADR-0026 讓 beta(連 stage)與正式(連 production)共用同一個 App、同一個 TestFlight 內部群組並自動分發。build 號都是 `GITHUB_RUN_ID`,最新上傳的 build 號最大,不論它連哪個後台,所以測試者手上的 App 會在 stage 與 production 之間跳,連帶讓中繼配對與推播註冊的資料對不上。

研究(`docs/research/testflight-build-environments.md`)確認:執行時依安裝來源切環境不可行(TestFlight 與 App Review 都是 sandbox;隱藏開關牴觸 App Review Guidelines 2.5.19);常見做法是出貨 build 只連 production,或把 beta 放在另一個 bundle id(Firefox iOS 的 `org.mozilla.ios.FirefoxBeta`、Wikipedia iOS 的 `org.wikimedia.wikipedia.tfbeta` 與 `.tfalpha`)。

## 決定

做成兩顆 App,同一份原始碼,以建置設定產出:

| | 正式 App | Beta App |
|---|---|---|
| 顯示名稱 | Purrdr | Purrdr Beta |
| bundle id | `com.raychiu.purrdr` | `com.raychiu.purrdr.beta` |
| 擴充 | `.notification-service`、`.widgets` | `.beta.notification-service`、`.beta.widgets` |
| App Group | `group.com.raychiu.purrdr` | `group.com.raychiu.purrdr.beta` |
| URL scheme | `purrdr://` | `purrdr-beta://` |
| 後台 | production | stage(ADR-0026 的 `PURRDR_BACKEND_URL` 覆寫) |
| Purrdr Plus | 依 `PURRDR_PLUS_ENABLED`(Release 為 NO) | 關閉(不另建 IAP 商品) |
| App 圖示 | `AppIcon` | `AppIconBeta`(底圖與肉球相同,加斜角「BETA」緞帶) |
| 發佈 | 使用者下令手動觸發 `testflight-production.yml`;送審前在 TestFlight 驗一次 | 合併 master 自動 archive 並上傳到 Beta App 的 TestFlight,**永不送審** |
| build 號 | `GITHUB_RUN_ID`(兩顆 App 各自的 App Store Connect 記錄,互不影響) | 同左 |

- 同一份程式碼、同一個分支(master),**不開 git 的 beta 分支**;差異只在建置設定(bundle id、顯示名稱、URL scheme、App Group、圖示、環境變數)。
- 程式碼裡寫死的 `com.raychiu.purrdr` 與 App Group(Keychain 服務名、log subsystem、診斷檔等)一律改為由 bundle id 衍生。
- **資料完全隔離**:兩顆 App 的 Keychain、主機清單、裝置權杖、推播裝置 id 各自一份,Beta App 要把主機重新配對一次;每顆 App 在主機端各算一台裝置。這是刻意的。
- **深層連結**:Beta App 只註冊 `purrdr-beta://`。(2026-12-19 更新:主機分享連結 `HostShareLink` 已於 #1491 移除,app 不再產生分享連結。)主機端產生的配對 QR code 要由 purrdr.host 的 beta 頻道改成 `purrdr-beta://pair…`(purrdr.ios 不改 purrdr.host,只留需求清單,見下);在主機端改完之前,Beta App 以 App 內掃描或手動輸入配對。
- **後台命名不動**:Beta App 連的後台仍叫 stage(purrdr.server 的 `env.stage`)。三個 repo 各用自己領域的詞,對應關係寫進 `GLOSSARY.md`:Beta App → stage 後台;正式 App → production 後台。
- ADR-0026 的守門仍然有效且更單純:正式 App 的 Info.plist 與執行檔不得含 stage 網址(`scan-archive-for-stage.sh`);Beta App 的 bundle id 不得出現在正式 build。

## 需要其他 repo 配合(purrdr.ios 只記需求,不改)

- **purrdr.host**:beta 更新頻道產生的配對連結(QR code、安裝說明裡的連結)使用 `purrdr-beta://`;確認推播安裝(`push.install`)與裝置核准流程不依賴 bundle id。
- **purrdr.server**(stage 環境):Sign in with Apple 的受眾加入 `com.raychiu.purrdr.beta`;APNs topic 接受 `com.raychiu.purrdr.beta`(與 `.beta.notification-service`);推播裝置註冊接受 Beta App。

## 使用者(Apple 帳號擁有者)要做的事

建立 App ID(主 App 與兩個擴充)、App Group、推播與 Sign in with Apple 的 capability、App Store Connect 的 Beta App 記錄與內部測試群組。這些涉及帳號憑證,不由 Claude 代做;由實作票附逐步清單。

## 考慮過但不採用

- **方案 A(master 的 build 一律連 production,TestFlight 當 release candidate)**:設定最簡單,但測試者長期用正式資料、後台必須「先部署、只增不改」,而且沒有在裝置上測 stage 的管道。使用者選擇保留 stage 測試。方案 A 與本決定不衝突,日後若要再把 Beta App 改連 production,只是改建置設定。
- **方案 C(把 stage build 移出自動分發群組)**:只是止血,仍是同一個 App、兩種後台。
- **開 git 的 beta 分支**:程式碼分岔、每次都要合併;差異只在建置設定,不需要分支。
- **把 stage 後台改名 beta**:牽動 purrdr.server 的 worker、環境與 secrets;只是命名不一致,不影響功能。對應關係寫在詞彙表即可。
- **執行時依安裝來源切換**:TestFlight 與 App Review 都是 sandbox,審查員會連到 stage;隱藏開關違反 2.5.19(研究 §2、§3.3)。

## Consequences

- **ADR-0026 受影響的條文**:「同一個 bundle id、同一個 App Store Connect app」改為兩顆 App;「beta build 只發 TestFlight」改為只發 Beta App 的 TestFlight;「送審前正式 build 要另外在 TestFlight 驗一次」仍成立(正式 App 的 TestFlight)。beta 版本號規則(`beta-version.sh`、`check-formal`)與「正式版號 ≥ beta」需重新檢視:兩顆 App 的版本互不相干,原本為了避免同一個 App 內 TestFlight 版本倒退而設的限制可以放寬(實作票處理)。
- **成本**:兩套簽章與 capability、兩個 App Store Connect 記錄、CI 多一套設定,守門腳本與 mutation 測試要擴充。
- **現有測試者**:要重新接受 Beta App 的 TestFlight 邀請並重新配對主機;已上傳到正式 App 的 stage build 保留到 90 天到期。
- **Beta App 的版本號**仍由 `beta-version.sh` 在建置時算出,與正式 App 各自獨立。
- **三個 target**(主 App、通知擴充、小工具)的 bundle id、entitlements、App Group、顯示名稱與圖示都要有 Beta 版;UI 測試 target 不變。
