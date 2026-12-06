# 0.55.1 送審準備度報告

稽核日期:2026-11-29。對象:TestFlight 上的 0.55.1(尖端 `417de301`),第一版 App Store 送審,**不附訂閱商品**(Purrdr Plus 編譯開關 Release = NO,`scripts/plus-enabled.sh Release` 實測印 `NO`)。
稽核者只讀 repo 與程式碼,**沒有**存取 App Store Connect、後台、主機或模擬器,也沒有實走 Demo;凡是「畫面上看起來怎樣」都來自程式與 UI 測試的讀取,標在「依據」。

> **歷史文件(0.55.1,2026-11-29)**:文中的 `testflight.yml` 已被取代——現行是 `testflight-beta.yml`(合併 `master` 自動上傳 beta build,連 stage)與 `testflight-production.yml`(只有手動 `workflow_dispatch`,正式 build,送審一律用它;ADR-0026)。下面的步驟以當時為準,不要照做。

狀態:✅ 已完成(附依據)、⬜ 使用者要做(說明在哪個頁面做什麼)、⚠️ 需要決定。
送審本身要使用者同意才送;這份文件與相關文件只改文字,沒有改程式碼、版本號,也沒有動 App Store Connect 與網站。

## 一、結論

**可以送審,但送審前有四件事要先做**(照順序,細節見第七節):
1. 補 Privacy Manifest 的缺口(⚠️ 要一個小程式 PR,會產生新 build;見 2.5)。
2. 把 `docs/site/purrdr/` 同步到 raychiutw.github.io(隱私權政策與支援頁在 repo 已更新、網站上還是舊的;ASC 的隱私權政策網址指向網站)。
3. 在模擬器用送審 build 實走一遍 Demo,對照 `review-notes.md`。
4. 在 App Store Connect 填完版本頁(中繼資料、截圖、隱私、年齡分級、審查資訊)並選 build。

## 二、對照 checklist 第 1 節(Apple Developer 與 App Store Connect)

| # | 項目 | 狀態 | 依據或要做的事 |
|---|---|---|---|
| 1.1 | App ID 與 capability | ✅ | checklist 已記;`src/App/Purrdr.entitlements`、`PurrdrNotificationService.entitlements` 在 repo |
| 1.2 | 建立 app 與 Apple ID | ✅ | `6835416115`;`PurrdrLinks.appStoreID` 由 `AppStoreLinkTests` 核對 |
| 1.3 | App Store id 填進 app 與後台 | ✅ | checklist 已記 |
| 1.4 | ASC API key | ✅ | `testflight.yml` 能上傳 0.55.x(使用者回報 build 在 TestFlight) |
| 1.5 | 付費 App 合約、稅務、銀行 | ✅(第一版略過) | 第一版免費、無 App 內購買,不需要;開放 Plus 前才要做(checklist 5.6) |
| 1.6–1.7a | 訂閱群組、商品、Offer Code | ✅(第一版略過) | 版本頁**不要勾任何訂閱**;`subscriptions.md` 留給開放 Plus 時 |
| 1.8 | Server Notifications 網址 | ✅ | checklist 2026-11-19 已填(第一版用不到) |
| 1.9 | 類別、隱私權政策網址、EULA | ⬜ | 在 ASC → App 資訊填:主要「開發者工具」、次要「生產力工具」(與 Info.plist `LSApplicationCategoryType = public.app-category.developer-tools` 一致,`project.pbxproj` 兩個設定都有)。理由:app 的核心是遠端操作主機上的 coding agent 與終端機,受眾是開發者;生產力工具當次要類別以涵蓋「回覆工作、收通知」的用法。隱私權政策網址 `https://raychiutw.github.io/purrdr/privacy/`(`PurrdrLinks.privacyPolicy`)。授權合約用 Apple 標準 EULA(第一版沒有訂閱,仍可選標準 EULA) |
| 1.10 | 年齡分級 | ⚠️ | 見第四節:建議全部「無/否」→ 預期 4+;唯一需你確認的是「不受限的網頁存取」與「訊息與聊天」兩題 |
| 1.11 | App 隱私 | ⬜ | 在 ASC → App 隱私:照 `privacy-labels.md`(已補 0.55.1 稽核)逐題填。需要你決定「購買記錄」要不要申報(⚠️,見第五節) |
| 1.12 | 中繼資料與截圖 | ⬜ | 文字已備(`app-store-metadata.md`:英文、繁中,描述已改成不提訂閱);截圖清單見第六節,**需要使用者(或指定的 session)在模擬器手動拍** |
| 1.13 | 審查資訊 | ⬜ | ASC → 版本 → App 審查資訊:備註貼 `review-notes.md` 的英文段落(3,734 字元,上限 4,000)、勾「不需要登入」、填聯絡人姓名、電話、email(`lean.lean@gmail.com`;電話是 ASC 必填) |
| 1.14 | 出口合規 | ✅ ⚠️ | `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO` Debug 與 Release 都在(`project.pbxproj`);`Package.swift` 沒有 `_CryptoExtras`,`src` 沒有 OpenSSL／libsodium(grep 確認)。**⚠️ 殘餘風險**:SSH 協定由 swift-nio-ssh 在 app 內實作(演算法走 CryptoKit),使用者 2026-11-16 已決定 A 案(`NO`)。若 Apple 或法務認為「在 OS 加密之外自己實作標準加密協定」不適用豁免,需改答 `YES` 並做 BIS 年度自我分類報告(自行評估,這份報告無法替你判斷);這是已知取捨,不是新發現 |
| 1.15 | 供應地區 | ✅ ⚠️ | 已設 147 個地區(排除歐盟 27 國與中國大陸)。需決定:第一版是否維持(見第八節) |
| 1.16–1.18 | App Group、capability、extension App ID | ✅ | checklist 2026-11-22 已記 |
| 1.19 | 含 extension 的 build 通過 entitlements 檢查 | ✅ | 0.55.x 已成功上傳 TestFlight(`testflight.yml` 的「匯出的 entitlements」檢查是上傳前的步驟);使用者回報 0.55.1 在 TestFlight |
| 1.20 | 真機驗證通知分組與主機名稱 | ⬜ | 要使用者用真機、登入帳號、開一台真實主機的通知後看鎖定畫面。送審不被它擋住,但審查員可能用真機收通知(審查員沒有真實主機,所以收不到);建議送審前自己驗一次 |

## 三、「review-notes.md」與「app-store-metadata.md」是否反映 0.55.0–0.55.1

稽核前**不反映**,已改寫(英文原文,簡潔,不需登入、不需主機):

| 過時之處 | 現況與依據 | 處理 |
|---|---|---|
| 備註整段講訂閱、付費牆、「Sign In to Subscribe」、價格與試用 | 上架版沒有:`PlusAvailability.assemble` 關閉時 `plus`、`hostSync` 為 `nil`;`DailySmokeUITests.testStoreBuildAccount`(`-uiTestingPlusOff`)斷言沒有 Plus 卡、主機同步、付費牆 | 已刪,備註改成「這版沒有 App 內購買或訂閱」 |
| 「⋯ > Login Shell、⋯ > Files」「terminal button」 | 終端機在聊天「⋯」→「Pane Terminal」(`ConversationMoreMenuPlan.Item.terminal`);Login Shell 在主機首頁(`HostOverviewView`);Files 是 tab | 已改 |
| 「⋯ > Purrdr Plus」「⋯ > Member」「⋯ > Member > Delete Member」 | 沒有 Plus 選單;帳號鈕開帳號頁,「Delete Member」在最下面(`MemberView`、`member.delete`) | 已改 |
| 「Tap Add Host 旁的 Start Demo Mode」 | 屬實,且 Demo 入口只有兩處(導覽頁文字連結、帳號與設定「General」第一列開關);`DemoModeUITests.testNoLegacyDemoEntryPoints` | 保留並補「每個 tab 的 Demo Mode · End Demo 膠囊、確認後結束、Demo 中只有範例主機」 |
| 通知開關「Hosts tab > host notifications ... on the Demo host it explains…」 | 通知在主機 tab 的主機首頁(`HostNotificationsSection`),**不在帳號頁**;Demo 主機首頁根本沒有通知區(`HostHomeLayout.sections`:`overview.status == .demo` 只回狀態、用量、工具) | 已改成:通知需免費會員、在真實主機的首頁、Demo 試不到;沒登入顯示「Sign-In Required」 |
| 聊天標題、用量 | 0.55.1 聊天沒有標題;右上用量環開用量與 Context 面板(`DailySmokeUITests.testListAndChat`) | 已寫入 |
| 主機同步(測試與備註) | 上架版不顯示:需登入帳號且 Plus 關閉時整區不存在(`hostSync == nil`)。**在上架版可見**的是:通知(只需登入)、通知裝置清單、診斷記錄、設定、Demo 開關;**不可見**:Plus 卡、主機同步、付費牆、訂閱提示 | 備註不提主機同步 |
| 描述末段「PURRDR PLUS (OPTIONAL)」與訂閱條款文字 | 第一版沒有訂閱,描述若寫會與 build 不符 | 已改成「NOTIFICATIONS (OPTIONAL, FREE)」(英文與繁中) |
| What's New | 原本沒有 | 已新增(英文與繁中,`app-store-metadata.md`)。⚠️ 第一次上架的版本 ASC 可能不顯示「此版本的新功能」欄位,有就貼 |
| 用量圓環卡 | 主機首頁的圓環卡(`UsageRingCard`)需要主機有用量資料;Demo 模式主機首頁是否顯示用量沒有 UI 測試涵蓋 | 備註只寫聊天右上用量環(有測試);截圖清單第 4 張用它 |

**未能驗證**:`review-notes.md` 的每一步是否在送審 build 實際可走(稽核者不能開模擬器)。已在該檔標明「尚未在模擬器實走」,見 checklist 5.2。

## 四、年齡分級與類別建議(1.9、1.10)

依 app 實際行為推論;ASC 的新版問卷(2025 起,4+／9+／13+／16+／18+)題目以畫面為準,下面是各類題目的建議答案:

| 題目類別 | 建議 | 理由 |
|---|---|---|
| 暴力、性內容、裸露、褻瀆、恐怖、賭博、酒精／藥物、醫療 | 無 | app 本身沒有這類內容,Demo 範例對話是我們自己寫的技術內容 |
| 使用者產生內容 | 否 | 沒有社群、公開貼文、評論或分享給其他使用者的內容;聊天與終端機內容是使用者自己的主機與 Agent 的輸出,只給使用者本人看 |
| 訊息與聊天(使用者之間) | 否 ⚠️ | 「Agent Chat」是使用者與自己電腦上的 AI 工具對話,沒有使用者對使用者的通訊 |
| 不受限的網頁存取 | 否 ⚠️ | app 沒有內建瀏覽器(只有系統的 `ASWebAuthenticationSession` 供 Google 登入;其他連結交給系統開啟)。**但**終端機與 Agent 會顯示主機上的任意文字,使用者能在自己的主機執行任何指令(包含上網);這是使用者自己的電腦,不是 app 提供的網頁存取 |
| 廣告、追蹤 | 無 | 沒有廣告、沒有 ATT(`grep` 無 `ATTrackingManager`) |
| 家長控制／年齡驗證 | 無 | 沒有此功能 |
| **預期結果** | **4+** | 若對「不受限的網頁存取」答「是」,等級會明顯升高(通常 16+);建議如實答「否」並保留上述理由,萬一審查要求再調整 |

類別:見 1.9。

## 五、隱私(`privacy-labels.md`、隱私權政策)

| 項目 | 狀態 | 結論 |
|---|---|---|
| 通知種類、主機名稱與圖示、在線狀態、當日推播則數 | ✅ | 0.55.0 已寫入 `privacy-labels.md` 與政策第 5 節(`docs/site/purrdr/privacy/index.html` 的「從 0.55.0 起」「主機離線／主機已恢復」段) |
| 診斷記錄(只記種類與代碼) | ⚠️→✅ 已補 | 原政策只提「拷貝診斷資訊」,沒提 `hitch-log.jsonl`、MetricKit、操作記錄。已補政策第 1、7 節與 `privacy-labels.md`:本機檔案、不上傳、不備份、約 1 MB、使用者自己選擇分享、不含主機名稱位址或內容 → **不申報「診斷」類型** |
| HTTPS 主機與裝置權杖 | ⚠️→✅ 已補 | 原政策第 2 節只講 SSH;已補 HTTPS 經 tailnet 直連主機服務、權杖在 Keychain、永不上傳 |
| App 鎖、流量計量、App Group 主機名稱對應表、QR 掃描 | ⚠️→✅ 已補 | 原政策沒提;已補第 1、2 節,都在本機 |
| 訂閱與主機同步(第 4、6 節) | ✅ | 已加註「目前的 App 版本不提供」,日後開放時才適用 |
| 刪除會員路徑 | ✅ | 已改成帳號鈕 → 最下面「Delete Member」 |
| 政策生效日期(4.4) | ⚠️ | **暫填 2026-11-29**(中英文都改了)。**發佈到網站那天要再核對**,實際日期不同就改這兩處與 `privacy-labels.md` 的記載 |
| 「購買記錄」要不要申報 | ⚠️ 需要決定 | 這版不送購買資料(Plus 關閉)。建議照原樣全部申報(日後開 Plus 不必改標籤,多申報不會被拒);或這版先拿掉再加回。見 `privacy-labels.md` 文末 |

### 出口合規與 PrivacyInfo.xcprivacy(1.14、2.5)

**確認過的**:`PrivacyInfo.xcprivacy` 存在於 `src/App/Purrdr/`;`NSPrivacyTracking = false`;蒐集的資料類型五種(電子郵件、使用者 ID、裝置 ID、購買記錄、其他使用者內容;連結、非追蹤、用途 App 功能)與 `privacy-labels.md` 一致。

**缺口(⚠️ 這次沒改,因為要動 app 資源、會產生新 build)**。我用 grep 逐類查過 `src/` 用到的 required reason API:

| API 類別 | 程式碼 | 目前宣告 | 建議理由碼 |
|---|---|---|---|
| UserDefaults | 多處(`ReviewPrompt`、設定、`UserDefaultsPushHostNames`…) | `CA92.1` | 維持;App Group 共用另加 `1C8F.1` |
| **System boot time** | `ProcessInfo.systemUptime`(`ChatListView.swift`)、`DispatchTime.now().uptimeNanoseconds`(`ChatListView.swift`、`ChatHitchMonitor.swift`) | **未宣告** | `35F9.1`(量測 app 內事件間隔) |
| **File timestamp** | `AttachmentStore.swift`(`contentModificationDateKey`、`setAttributes([.modificationDate:…])`) | **未宣告** | `C617.1`(app 自己容器內的檔案) |
| Disk space | `volumeAvailableCapacity`、`systemFreeSize` 等:grep 無 | 不需要 | — |
| Active keyboard | `activeInputModes`:grep 無 | 不需要 | — |

另外:**Notification Service Extension 沒有自己的 `PrivacyInfo.xcprivacy`**,而它讀 App Group 的 UserDefaults,需要有(理由 `CA92.1` 或 `1C8F.1`)。第三方套件(swift-nio、SwiftTerm…)是否各自帶 manifest 我沒有逐一檢查,這要看上傳後 Apple 有沒有寄 ITMS-91053(2.5,⬜,要使用者看 App Store Connect 的通知信或 TestFlight 處理結果)。
缺少宣告通常是警告信而非擋審,但正式送審前補齊最乾淨。

## 六、螢幕截圖(1.12)

清單、尺寸與注意事項在 `app-store-metadata.md`「截圖」節(6.9 吋 iPhone 1320 × 2868、13 吋 iPad 2064 × 2752,各語言 1–10 張;建議 9 張加 1 張選填的通知設定)。**稽核者沒有拍**。注意兩點:Demo 的結束膠囊會入鏡;通知設定畫面只有真實主機才有,Demo 拍不到。

## 七、使用者要做的清單(按順序)

1. ⬜ **決定**第八節的六個問題(尤其是要送的 build、要不要附截圖)。
2. ⬜ (建議)請一個 session 開小 PR 補 Privacy Manifest(開機時間 `35F9.1`、檔案時間戳 `C617.1`、App Group `1C8F.1`,Notification Service Extension 補一份);合併後 build 號會變,第 5 步選新的 build。這會動版本內容,你要同意;若不補,第 5 步照選現有 0.55.1。
3. ⬜ **同意後**把 `docs/site/purrdr/`(`privacy/index.html`、`support/index.html`)同步到 `raychiutw/raychiutw.github.io` 的 `purrdr/`(checklist 4.5),並確認 `https://raychiutw.github.io/purrdr/privacy/` 顯示生效日期;**依實際發佈日核對 4.4**。
4. ⬜ 在 iPhone 與 iPad 模擬器以送審 build 手動走一遍 Demo(checklist 5.2),對照 `review-notes.md`;順便拍截圖(第六節)。
5. ⬜ App Store Connect → App → **App 資訊**:類別(1.9)、隱私權政策網址、授權合約(Apple 標準 EULA)。
6. ⬜ ASC → App → **App 隱私權**:照 `privacy-labels.md` 填並發佈(1.11)。
7. ⬜ ASC → App → **年齡分級**:填問卷(第四節)。
8. ⬜ ASC → 版本 **0.55.1** → 英文與繁中的:名稱、副標題、推廣文字、描述、關鍵字(`app-store-metadata.md`)、「此版本的新功能」(若有欄位)、支援與行銷網址、版權(⬜ 你決定顯示名稱)、截圖。
9. ⬜ ASC → 版本 → **建置版本**:選要送的 build(第八節);出口合規問卷答「否」(與 `ITSAppUsesNonExemptEncryption = NO` 一致)。
10. ⬜ ASC → 版本 → **App 審查資訊**:備註貼 `review-notes.md` 的英文段落、勾「不需要登入」、聯絡人姓名、電話、email;(選填)附真實主機的通知錄影。
11. ⬜ ASC → 版本 → 確認**沒有勾任何訂閱或 App 內購買**;定價選「免費」;供應地區確認(1.15)。
12. ⬜ 1.20:真機驗一次通知分組(可與送審並行)。
13. ⬜ 2.5:看 App Store Connect 或信箱有沒有 ITMS-91053 的警告。
14. ⬜ **你同意之後**才在 ASC 按「提交以供審查」(這個流程不代送)。

## 八、仍需決定的問題

1. **要送的 build 號**:目前 TestFlight 的 0.55.1 build 號是 `GITHUB_RUN_ID`(稽核者查不到),在 ASC → TestFlight 看最新那筆;若採第七節第 2 步補 Manifest,版本要不要仍是 0.55.1(要遞增 build,不動 `MARKETING_VERSION` 的話 TestFlight 流程「版本號沒變不自動上傳」,需手動 `gh workflow run testflight.yml --ref master`)。
2. **要不要附截圖**:ASC 規定至少 1 張(每個尺寸、每個語言)才能送審,所以不是「要不要」,而是「拍幾張、誰來拍」(建議 9 張)。
3. **供應地區是否維持 147 個**(排除歐盟與中國大陸):第一版不賣東西,仍有歐盟 DSA 貿易商申報的問題(只要在歐盟上架就要),建議維持。
4. **「購買記錄」隱私申報**:全申報(建議)或這版先拿掉。
5. **年齡分級**的「不受限網頁存取」答「否」(建議)還是保守答「是」。
6. **Privacy Manifest** 補不補、何時補(第七節第 2 步)。

## 九、提醒

- `docs/site/purrdr/` 改了(政策、支援頁),**需同步到 raychiutw.github.io(checklist 4.5),要使用者同意**;稽核者沒有推網站。
- 支援頁仍有未驗證的舊說法:「Windows 主機還不支援推播通知的設定」(`AGENTS.md` 記載 Windows 已有推播測試腳本與外掛 `notify.ps1`,實際是否能開沒有人驗過),我保留原樣沒改,請送審前再核對。
- 隱私權政策是依程式與文件撰寫,不是法律意見;後台(`raychiutw/purrdr.server`)與主機服務(`raychiutw/purrdr.host`)的資料處理我沒有讀它們的程式,只相信本 repo 的 `privacy-labels.md` 與 ADR-0016／0017。
