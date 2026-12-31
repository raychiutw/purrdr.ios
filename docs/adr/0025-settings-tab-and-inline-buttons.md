# ADR-0025:主機 tab 改設定 tab、解除層數上限、頁內按鈕統一

日期:2026-12-04
狀態:已實作(spec #848;按鈕規則依 spec #862 與 HIG 驗證 `docs/research/hig-inline-buttons-verify.md` 修訂,2026-12-04)。

主機設定與帳號設定分散在兩個入口、層級規則不同，主機頁靠展開列撐住「最深 2 階」，頁內按鈕至少有六種寫法。決定：

- **設定 tab(研究的方案 A,iOS 設定式)**:底部 tab 改為聊天、檔案、流量、設定。設定根頁依序是帳號卡、主機清單(每台一列含狀態)、一般設定、支援與關於。帳號與 App 設定從頭像 modal 搬進設定 tab 的 push 頁。
- **其他 tab 的頭像鈕拿掉**,帳號只從設定 tab 進入。
- **解除層數上限**,改用研究第 5 節的十條多層導覽規則:往下一律 push、設定 tab 每層保留 tab bar(沒有例外:登入 Shell 是全螢幕,不在堆疊上)、六種列型、設定值即時生效(只有要跟主機驗證的表單用右上 ✓)、錯誤在頁首、需要登入時同堆疊推入帳號頁、每頁只有一個父頁。
- 在設定裡看某台主機**不改選取中主機**。
- **頁內按鈕(內容區，不含導覽列與工具列)**:只有**實心**與**文字**兩種樣式,而且**只用 iOS 原生樣式**——實心是系統 `.borderedProminent` 加膠囊,文字是系統 `.borderless`,按下回饋與「按鈕形狀」輔助使用設定都交給系統,不自繪外框、底色或按下效果。一律置中,不用 Liquid Glass;標準 50pt、卡片內工具 34pt(可點範圍外擴到 44pt)。顏色只有主色與紅色:主色實心＝主要(一頁最多一顆)、主色文字＝次要、紅色實心＝確認後真的破壞(`InlineButtonKind.destructive` 與 `ButtonRole.destructive` 一致)、紅色文字＝警告性質的次要動作。文字對比一律 ≥ 4.5:1;「增加對比」有自己的值(淺色主色 `#075C45`、深色 `#7FE3C1`;紅淺色 `#9C0010`、深色 `#FFB4AE`)。清單的導覽列、設定列不是按鈕,維持清單樣式;破壞性入口(移除主機、刪除會員)與登出是**置中的紅字列**,點了先經系統確認,確認選項帶圖示、不只靠顏色。
- **系統底部工具列與自繪底部區**:底部固定的動作區現在都是自繪的——`safeAreaBar(edge: .bottom)`(登入、加入頁)與 `safeAreaInset(edge: .bottom)`(新增主機引導的底部面板、Tailscale 確認),裡面的按鈕一律用共用的實心／文字樣式、不寫 `.glass`／`.glassProminent`;新增主機引導的面板本身是一片玻璃容器(控制層),面板裡的按鈕照樣是實心／文字。若某個畫面改用系統 `.toolbar(placement: .bottomBar)`,系統會自動套玻璃,那屬於工具列、不算內容區,按鈕用系統預設樣式、不套共用修飾;同一個畫面不混用兩種寫法。

依據:`docs/research/settings-ia-and-inline-buttons.md`、`docs/research/ios27-inline-button-glass-convention.md`(HIG〈Materials〉「Don't use Liquid Glass in the content layer」、WWDC26 SwiftUI Group Lab 8120)、設計案例 `docs/research/inline-button-unified-cases.html`。

取代:#503(設定併進帳號、不設設定 tab)、#623(帳號與設定是滿版 modal)、#742(主機首頁最深 2 階、攤平)。ADR-0023 的用量頁位置改為「設定」底下，內容不變。

## 考慮過但不採用

- **IA 方案 B(根頁只放分類)**:主機多一層才到。**方案 C(只補主機清單)**:長頁加展開列的問題沒解決。
- **頭像鈕保留為捷徑**:兩個入口通往同一處，不採用。
- **內容區按鈕全用 Liquid Glass**:違反 HIG 與 WWDC26 Apple 工程師的說明，iOS 27 未改變此規則。
- **半透明淡底的次要按鈕**:色塊把背景墊亮、吃掉對比,深色第四層背景下文字不到 4.5:1;改成沒有底色的文字按鈕。
- **自繪按鈕外觀(自畫膠囊、按下效果)**:HIG 與系統輔助使用設定(按鈕形狀、增加對比)要由系統處理,只用原生樣式。
- **全寬按鈕、次要用灰底**:使用者要統一為置中膠囊、只用主色與紅色。

## Consequences

- 最常用的主機頁從第 1 層變第 2 層，多點一下。
- 導覽路徑模型要重做，`HostPageKind.depth` 的守門改為「返回一律退回 NavigationStack path 的上一層」(#1145 刪除 `SettingsRoute.parent`／`title`:沒有生產讀取,宣告的父頁與實際 push 來源不一致,path 是唯一真相)。
- DESIGN.md(tab、tab bar 規則、設定、主機首頁、按鈕、Liquid Glass 節)與 GLOSSARY.md(設定、主機首頁、選取中主機)要同步改寫。

補遺(2026-12-08):外部入口(推播、深層連結)的落點與跨 tab 返回語意見 [ADR-0029](0029-cross-tab-back-and-external-entry-landing.md)。

## 補遺(2026-12-10):設定最多 3 層、任務型流程用 sheet(spec #1260、票 #1261)

**修訂**上面「解除層數上限」一條,並補上「每層保留 tab bar」的現況(登入 Shell 例外已取消);其餘(四個 tab、按鈕規則、在設定看主機不改選取中主機、path 是返回唯一真相)不變。

- **設定最多 3 層(設定根頁 = 第 1 層)**:取代「解除層數上限」。同一件事只有一個入口(用量、通知、Agent 設定各自收斂,見 ADR-0020 補遺、ADR-0028 補遺、ADR-0030 補遺)。守門:`SettingsRouteDepthTests` 列舉所有可到達的路由、斷言深度 ≤ 3;待遷移允許清單已清空(P10〔#1263〕、P12〔#1264〕、P11〔#1265〕都已完成,有測試確認它是空的、守門仍擋得住超過 3 層),新增路由超過 3 層就紅。另有 `SettingsPageTreeSnapshotTests` 頁面樹快照(P19、#1272):第 2 層、第 3 層頁面逐項列出、第 4 層必須是空,新增或搬動路由沒更新快照就紅。
- **任務型流程用 sheet,不是往右 push**:登入／加入會員、安裝或更新主機服務、編輯或新增連線方式、分享、配對引導。它們是「做完回到原頁」的任務(HIG〈Sheets〉),sheet 內不再 push 階層;取代原「需要登入時同堆疊推入帳號頁」(帳號頁本身仍是第 2 層的頁,登入改 sheet)。
- **登入 Shell 是全螢幕**(P18,#1266):主機頁「登入 Shell」列開 `fullScreenCover`(`SettingsFlow.loginShell`,不在 `path` 上;全螢幕內自有 `NavigationStack`,左上「Close」關閉),關閉回到進來的那頁。設定的路由沒有任何一個隱藏 tab bar(`SettingsRoute` 不再有 `HidesTabBarOnPush`、設定堆疊不呼叫 `tabBarHidden`);聊天 tab 的對話與 Pane 終端機隱藏 tab bar 的規則不變,見 DESIGN。
- **單一控制項的頁就地化**(P18,#1266):根頁的外觀是獨立區段的就地勾選列(自動／淺色／深色,維持 #313 的攤開勾選列、不用選單,`AppearanceInlineRow`)、App 鎖是就地開關(`AppLockInlineRow`),不再各佔一個子頁;「一般」仍推頁的只有即時動態、Demo 模式(內容不止一個控制項;聊天與輸入頁已於 #1341 拔除)。**通知只從主機頁進**:一般 > 通知已移除,主機頁「通知」列尾顯示開／關／需要登入(`HostNotificationsStatus`)。**登入方式與已登入裝置併成一頁**「登入與裝置」(`SettingsRoute.signInAndDevices`,帳號頁底下)。
- **連線設定改為「連線方式」**:取代單頁「連線設定」,見 [ADR-0033](0033-multiple-connections-optional-failover.md)、[ADR-0034](0034-connection-data-model.md);設定樹的第 3 層是連線方式頁,單組連線的編輯用 sheet。
- **2026-12-19 更新(#1491、spec #1489)**:主機分享(產生分享連結與 QR、`purrdr://host?d=…` 匯入)整個移除,上面「任務型流程」清單不再有分享;加主機一律走配對 QR 或新增主機引導。
- 進度:本補遺是決定;各頁實際搬動由 P9–P19(#1262–#1272)各票完成,P19(#1272)收尾:文件與程式一致,深度守門允許清單已清空。分享與配對引導改 sheet 已在 P18(#1266)完成:`SettingsFlow.sharingHost`／`pairingHost` 驅動兩個 sheet(`SettingsTab.hostTaskSheets`),不在 path 上、`SettingsRoute.share`／`pairGuide` 已刪;sheet 內的配對步驟在自己的 `NavigationStack`,左上「關閉」;結束或關閉回原頁(path 不動),只有從新增主機引導(推入頁)開配對時才把 path 換成那台主機詳細頁。**外部導覽**(深層連結、推播、離開設定 tab)進來時先 `SettingsFlow.closeModals()` 收起登入 Shell、分享與配對 sheet,再導覽;引導進行中的外部連結照舊先問(同意後才收起)。新增主機引導(`addHost`、`importGuide`)本身仍是推入頁,未改 sheet。

**確認元件規則(2026-12-10,#1262)**:要使用者同意寫入主機設定 → 統一的「寫入主機設定」同意 sheet;需要決定或擋住流程 → alert(刪除會員因不可逆保留 alert);點按鈕觸發的破壞性確認(登出、移除主機、關閉)→ confirmationDialog。見 DESIGN「確認元件」與 ADR-0020 補遺。

## 補遺(2026-12-10,票 #1264):主機服務頁

- 主機詳細頁的「主機服務」列推入主機服務頁(第 3 層),它底下沒有更深的路由:`.hostServiceUpdate`、`.hostServiceInstall`、`.pairedDevices` 已刪除。
- 「怎麼更新」是頁內 `DisclosureGroup`(太舊自動詢問時預設展開),已配對裝置在頁內獨立區塊就地列出(別支裝置可撤銷,確認用 confirmationDialog),安裝或更新主機服務是 sheet(`SettingsFlow.hostServiceInstallHost`,path 不動,做完或關閉回主機服務頁)。
- 更新提示只有一個元件:`HostServiceUpdateView` 以共用的 `HostServiceCommandRows` 畫指令,與新增聊天、變更頁等「要更新才能用」的地方同一種說法。
- 還原筆記搬到主機服務頁的「維護」區(收在展開裡,唯讀裝置停用並說明);進階頁因此沒有內容,連同路由與首頁的「進階」列一併刪除(Codex 啟動器早在 Agent 頁,#1265)。
- 「怎麼更新」預設收起,只有舊主機自動詢問帶來的那一次展開(`SettingsFlow.consumeUpdateInstructionsExpansion`),使用者收合後離開再回來不重展開。

## 補遺(2026-12-11,票 #1272):設定頁面樹最終版

- 「名稱」與「外觀」併成「名稱與外觀」(`SettingsRoute.nameAndAppearance`,名稱欄位與主機圖示同一頁);`.hostName`、`.appearance` 路由已刪。
- 第三方授權是關於頁推入的 `SettingsRoute.licenses`(第 3 層),各套件授權全文改開 sheet,不再多一層(原本清單 → 詳細頁是第 4 層,且不在路由表上)。
- 最終頁面樹由 `SettingsPageTreeSnapshotTests` 逐項守住:第 2 層 12 項(含 4 個新增主機引導與匯入入口)、第 3 層 9 頁(另有 4 個同頁的替代入口)、第 4 層 0 頁。與 spec 估的「第 2 層 9 頁、第 3 層 ≤ 11 頁」不同:新增主機引導、匯入連結等入口也是第 2 層的推入頁,實際數量以程式為準。

## 補遺(2026-12-16,票 #1375):設定最多 4 層(取代「最多 3 層」)

- 使用者 2026-12-16 決定:設定層數上限從 3 層放寬成 **4 層**(設定根頁 = 第 1 層),不是只開例外。新增的第 4 層只有「編輯單組連線」(`SettingsRoute.connectionEdit`,主機詳細頁 → 連線方式 → 編輯那一組),取代原本的編輯 sheet:左上只有系統返回鈕、沒有「⋯」選單,有未存修改時返回先問要不要放棄。
- 守門同步:`SettingsRouteDepthTests` 上限 4;`SettingsPageTreeSnapshotTests` 第 4 層列出 `connectionEdit`(其他路由超過 3 層仍必須先改這份快照、說明理由)。
- 新增連線方式仍是任務型流程(sheet);中繼併進它的選項,選了轉進改用中繼的引導。

## 補遺(2026-12-31,票 #1739):底部 tab 變成五個,新增 Bot

- 順序:聊天、Bot、檔案、流量、設定。Bot 分頁只列主機回報 `chat_kind` 是 `bot`／`bot_group` 的對話,其餘(含沒回報、不認得的值)留在聊天分頁;app 不用名稱或群組名推測。
- 兩個分頁各記自己的選取與導覽路徑。外部開啟的對話落在它的種類的分頁,返回到那個分頁的清單。
- 上次回報的種類記在這支裝置(和「未看過的動態」同一份本機紀錄,刪除主機時清掉,不同步、不上傳),供離線冷啟動與 Agent 暫時從快照消失時使用;主機一回報就以主機為準。
- 「正開著的聊天」是畫面上看得到的那一個:由選中的分頁與那個分頁的選取決定。
