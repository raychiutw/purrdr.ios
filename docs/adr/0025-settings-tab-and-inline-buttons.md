# ADR-0025:主機 tab 改設定 tab、解除層數上限、頁內按鈕統一

日期:2026-12-04
狀態:已實作(spec #848;按鈕規則依 spec #862 與 HIG 驗證 `docs/research/hig-inline-buttons-verify.md` 修訂,2026-12-04)。

主機設定與帳號設定分散在兩個入口、層級規則不同，主機頁靠展開列撐住「最深 2 階」，頁內按鈕至少有六種寫法。決定：

- **設定 tab(研究的方案 A,iOS 設定式)**:底部 tab 改為聊天、檔案、流量、設定。設定根頁依序是帳號卡、主機清單(每台一列含狀態)、一般設定、支援與關於。帳號與 App 設定從頭像 modal 搬進設定 tab 的 push 頁。
- **其他 tab 的頭像鈕拿掉**,帳號只從設定 tab 進入。
- **解除層數上限**,改用研究第 5 節的十條多層導覽規則:往下一律 push、設定 tab 每層保留 tab bar(登入 Shell 例外)、六種列型、設定值即時生效(只有要跟主機驗證的表單用右上 ✓)、錯誤在頁首、需要登入時同堆疊推入帳號頁、每頁只有一個父頁。
- 在設定裡看某台主機**不改選取中主機**。
- **頁內按鈕(內容區，不含導覽列與工具列)**:只有**實心**與**文字**兩種樣式,而且**只用 iOS 原生樣式**——實心是系統 `.borderedProminent` 加膠囊,文字是系統 `.borderless`,按下回饋與「按鈕形狀」輔助使用設定都交給系統,不自繪外框、底色或按下效果。一律置中,不用 Liquid Glass;標準 50pt、卡片內工具 34pt(可點範圍外擴到 44pt)。顏色只有主色與紅色:主色實心＝主要(一頁最多一顆)、主色文字＝次要、紅色實心＝確認後真的破壞(`InlineButtonKind.destructive` 與 `ButtonRole.destructive` 一致)、紅色文字＝警告性質的次要動作。文字對比一律 ≥ 4.5:1;「增加對比」有自己的值(淺色主色 `#075C45`、深色 `#7FE3C1`;紅淺色 `#9C0010`、深色 `#FFB4AE`);主機主題色當文字色對比不足就退回預設主色。清單的導覽列、設定列不是按鈕,維持清單樣式;破壞性入口(移除主機、刪除會員)與登出是**置中的紅字列**,點了先經系統確認,確認選項帶圖示、不只靠顏色。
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
