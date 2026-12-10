# ADR-0030:Purrdr Plus 單一路徑(設定 tab 的 .plus 路由),通知裝置只留帳號頁入口

日期:2026-12-08
狀態:已決定(spec #1144 的 P5,票 #1149;使用者 2026-12-08 以「都做」採用稽核建議的方向)。更新 #619 的「Plus 頁功能列往右推入對應頁面」與 ADR-0025 的「付費牆仍是 sheet」;不改 ADR-0025 其餘決策。

## 背景

設定動線稽核(`docs/research/settings-flow-audit.md`,D1、D2、D3、D6、W5)發現:

- Purrdr Plus 有兩套畫面:設定 tab 內的 `.plus` 路由,與 `purrdr://plus` 開的 sheet。同一個 `PlusView` 掛在兩個容器,功能列行為不同(sheet 內有通知裝置目的頁、設定內沒有),sheet 內又再 push 子頁,也沒有回到帳號的路。HIG〈Sheets〉〈Modality〉:modal 任務若必須有子畫面,只給單一路徑;sheet 內不做階層。
- 「通知裝置」有三個入口(帳號頁、Plus sheet 功能列、一般 > 通知捷徑),返回行為各不相同,`canRename` 的判斷也不一致(sheet 恆為 true)。
- 同層同名:主機層級與 App 層級的「通知」「外觀」同名;支援頁裡又有一列「支援」。收合後不留小標題(#739),返回鈕與大標題無法區分。
- 「裝置」清單用語相近:已配對裝置、通知裝置、登入中的裝置、「這台主機上其他裝置」。
- 一般 > 通知列出所有主機,主機詳細頁卻在需要配對、重新確認或 herdr 太舊時隱藏「通知」列。

## 決策

- **Plus 單一路徑**:Purrdr Plus 只有設定 tab 的 `.plus` 路由一種呈現。`purrdr://plus` 切到設定 tab、堆疊換成 Plus 頁(`TopNavigationModel.openPlus`、`SettingsFlow.openPlus(signedOut:)`;已登入是 [帳號, Plus]、返回依序帳號與設定根頁,沒登入沒有帳號頁、只有 [Plus],見 2026-12-10 補遺);`TopLevelSheet.plus` 與 `PlusSheet` 刪除,`TopLevelSheet` 只剩歡迎頁。Plus 關閉(#676)時 `purrdr://plus` 仍不動作。Plus 頁的功能列(通知、主機同步、通知裝置)一律只是說明,**不再 push 子頁**(更新 #619:Plus 頁功能列不再是「列尾 `>` 一律 push」的例外)。
  - 取捨:付費牆從 sheet 變成頁面,關閉不再是一鍵(要返回);曝光路徑少了 sheet 的獨立感。以「單一路徑、少一套要維護的畫面」為優先;若日後轉換率資料顯示需要,再另開 ADR 評估(訂閱頁本身不受影響)。
- **通知裝置只留帳號頁入口**(`member.pushDevices`):沒有第二個捷徑(`SettingsFlow.openPushDevices` 刪除);一般 > 通知總覽已整頁移除(#1266),通知只從主機頁進;帳號頁該區塊的標題是「Notifications」,不與列同名。通知裝置的改名維持 Plus 才有(`canRename: hasPlus`),不再有第二處硬寫 true。
- **同層不同名**:主機層級的頁與列標題加「主機」前綴:「Host Notifications／主機通知」「Name & Appearance／名稱與外觀」(#1272:名稱與外觀併成一頁);App 層級的「Appearance／外觀」是設定根頁的就地勾選列(通知只在主機頁,沒有 App 層級的同名頁);支援頁內開網頁的那列改「Contact Support／聯絡支援」。`SettingsNamingTests` 以原始碼掃描守門:設定 tab 的頁標題不得重複。
- **「裝置」清單用語**:已配對裝置(主機服務底下,撤銷別支裝置)、通知裝置(帳號頁)、登入中的裝置(帳號頁)三者名稱維持並已互相區分;通知頁的「Other devices here」改「Other devices getting notifications／這台主機上其他收通知的裝置」,不再與「已配對裝置」混淆。
- **主機頁「通知」列的出現條件**:需要配對、重新確認、herdr 太舊與範例主機都不列(`reachableForNotifications`);因為通知只有這一個入口,不再有「一般 > 通知」要與它對齊。

## 不在本 ADR 決定(等使用者確認)

- 外觀(淺色／深色)是否改為跟隨系統:HIG〈Settings〉建議尊重系統設定、避免重複版本。**建議但未實作**,利弊見票 #1149 與 PR 說明;現況是設定根頁的就地勾選列。

## 後果

- DESIGN.md「Purrdr Plus 頁」「列尾 `>` 一律 push」與 AGENTS.md 的深層連結段落同步更新。
- UI 測試:付費牆不再有 `plus.close`,改以返回鈕回設定根頁;Plus 頁通知裝置列點了不推頁。

## 補遺(2026-12-10):Plus 與通知裝置在 ≤3 層下的位置(spec #1260、票 #1261)

- Purrdr Plus 頁仍是帳號頁推入的頁(設定根頁 > 帳號 > Plus,第 3 層)、`purrdr://plus` 已登入時換成 [帳號, Plus](沒登入只有 [Plus]);**加入會員流程不再把 Plus 當成流程裡的 push 頁**:登入／加入是 sheet(ADR-0025 補遺),開通 Plus 是 sheet 內的一步,做完回到原頁(P10,#1263)。
- 通知裝置仍只留帳號頁入口;**一般 > 通知(總覽)移除,通知只從主機頁進**(主機頁的「通知」列尾顯示開／關),帳號頁維持「通知裝置」與今日上限。原本「一般 > 通知改成說明文字」的決定因此變成整頁移除。
- 登入方式與已登入裝置併成一頁(P18,#1266),仍在帳號底下。

## 補遺(2026-12-10,票 #1263):登入／加入是單一 sheet

- 登入與加入會員(含 sheet 內的開通 Plus、通知、完成各步)統一為一個 sheet(`SignInSheet`),設定各入口(帳號卡、主機通知頁、主機同步、中繼匯入)與付費牆的「登入以訂閱」共用(兩處都傳入 Plus model,登入後可接著走 sheet 內的開通 Plus;原本付費牆的 sheet 沒傳、加入步驟會是空頁,一併修正);步驟在 sheet 自己的堆疊裡導航,不佔設定堆疊。`SettingsRoute.accountEntry` 與 `requestSignIn` 的「append 帳號頁再退回」邏輯刪除,`SettingsFlow.requestSignIn()` 只開 sheet(`isSignInPresented`),path 不動,登入完成或關閉都停在原頁。
- 帳號頁只有已登入版;沒登入時帳號卡開 sheet,登出時帳號頁自路徑拿掉(`accountSignedOut`)。
- `purrdr://plus` 已登入時路徑是 [帳號, Plus],返回依序是帳號、設定根頁(取代「只有 Plus 頁」);沒登入沒有帳號頁,只有 [Plus]。
- 通知頁的配對引導改 `openPairing`:開 sheet、路徑不動(P18,#1266 起;原本換路徑成 [主機詳細頁, 配對引導]),不再是第 4 層。
- 守門:`SettingsFlowTests`、`SettingsRouteDepthTests`(P10 待遷移項已移除)。
- 在登入 sheet 內開通 Plus 時,設定的「開通後收起 Plus 頁」(`SettingsFlow.plusActivated`)不動作(`isSignInPresented` 為真時略過),由 sheet 自己走完。
