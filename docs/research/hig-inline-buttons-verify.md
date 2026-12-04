# 頁內按鈕統一提案 × Apple HIG 驗證報告

日期：2026-12-04
驗證對象：`docs/research/inline-button-unified-cases.html` 頁首綠框提案（實心／文字兩種樣式），以及 ADR-0025 與 `src/PurrdrFeatures/InlineButtonStyle.swift`（#849，目前次要與警告仍是淡底）。

## 來源與方法

- HIG 原文取自 `https://developer.apple.com/tutorials/data/design/human-interface-guidelines/<page>.json`，於 2026-12-04 下載。讀過的頁：Buttons、Color、Dark Mode、Accessibility、Layout、Typography、Materials、Alerts、Action sheets、Toolbars、Lists and tables、Sheets、Writing、VoiceOver、Progress indicators、Settings。下文引用的網址是同頁的公開 URL（`https://developer.apple.com/design/human-interface-guidelines/<page>`）。
- `liquid-glass.json` 回 404。Liquid Glass 的規則改以〈Materials〉與〈Color〉中的 Liquid Glass 段落為準。
- SwiftUI 文件取自 `https://developer.apple.com/tutorials/data/documentation/swiftui/<symbol>.json`，讀過的符號：`accessibilityShowButtonShapes`、`ButtonBorderShape`、`.borderless`、`.bordered`、`.borderedProminent`、`.plain`、`.glass`、`controlSize`、`ButtonRole.destructive`、`confirmationDialog`、`buttonSizing`。
- 各頁最後更新日期：Buttons 2025-12-16（Liquid Glass 指引）、Color 2025-12-16、Materials 2025-09-09、Sheets 2026-03-24。WWDC26 之後，這幾頁的按鈕規則沒有新的 change log 條目。
- 版本提醒：舊版 HIG〈Buttons〉的 iOS 段落列出 filled／tinted／gray／plain 四種樣式。2025-06-09 改版（"Updated guidance for button styles and content"）後已刪除這份列表，現行頁面只談「prominent 樣式 vs 較不 prominent 樣式」與 role。下文依現行版本判定。

判定代號：**符合**／**部分符合**／**不符合**／**HIG 未規定**。

---

## 1. 樣式層級：實心＝主要、文字＝次要

- **HIG**：〈Buttons › Style〉"In general, use a button that has a prominent visual style for the most likely action in a view." "If you want to highlight the preferred or most likely option in a set, use a more prominent button style for that option and a less prominent style for the remaining ones."
  〈Color〉"if you use your brand color to indicate that a borderless button is interactive, using the same or similar color to stylize noninteractive text is confusing." 這句等於承認「以品牌色表示可互動的 borderless 按鈕」是合法寫法。
  SwiftUI 有 `.borderless`（"A button style that doesn't apply a border."），與 `.borderedProminent` 同為系統標準樣式。
  https://developer.apple.com/design/human-interface-guidelines/buttons ／ https://developer.apple.com/design/human-interface-guidelines/color
- **我們**：主要用主色實心，次要用主色文字（無底色）。
- **判定：符合。** 現行 HIG 只要求「主要用較醒目的樣式，其他用較不醒目的樣式」，沒有要求次要按鈕必須有底色。文字按鈕對應系統的 borderless 樣式，屬於合規的低 prominence 選項。
- 附帶風險（見第 13 項）：文字按鈕的可點性只靠顏色表達，所以 Button Shapes 一定要支援。

## 2. 一頁最多一顆實心

- **HIG**：〈Buttons〉"Keep the number of prominent buttons to one or two per view."〈Color › Liquid Glass color〉"Refrain from adding color to the background of multiple controls."
- **我們**：一頁最多一顆實心。
- **判定：符合**，而且比 HIG 嚴格（HIG 允許一到兩顆）。

## 3. 用樣式、不用尺寸區分層級

- **HIG**：〈Buttons〉"Use style — not size — to visually distinguish the preferred choice among multiple options. … placing two buttons of different sizes near each other can make the interface look confusing and inconsistent."
- **我們**：並列的主要與次要同為 50pt，只差在實心或文字。案例 6 同頁有 34pt 卡片內工具和 50pt 實心，但兩者不是同一組選項。
- **判定：符合。** 34pt 只用在卡片或程式碼區塊內的工具，不要拿它和 50pt 按鈕組成同一組選項並排。

## 4. 破壞性動作：role、紅色、確認方式

- **HIG**：
  - 〈Buttons › Role〉"Destructive. The button performs an action that can result in data destruction." "a destructive button uses the system red color." "Don't assign the primary role to a button that performs a destructive action, even if that action is the most likely choice. Because of its visual prominence, people sometimes choose a primary button without reading it first."
  - 〈Action sheets〉"Use an action sheet — not an alert — to offer choices related to an intentional action." "Make destructive choices visually prominent. Use the destructive style for buttons that perform destructive actions, and place these buttons at the top of the action sheet" "provide a Cancel button … Place the Cancel button at the bottom of the action sheet." "A SwiftUI confirmation dialog includes a Cancel button by default."
  - 〈Alerts〉"Use the destructive style to identify a button that performs a destructive action people didn't deliberately choose." "Always use the title 'Cancel' for a button that cancels an alert's action." "you don't want to make a Cancel button the default button."
  - SwiftUI `ButtonRole.destructive`："Use this role for a button that deletes user data, or performs an irreversible operation."
  - https://developer.apple.com/design/human-interface-guidelines/action-sheets ／ https://developer.apple.com/design/human-interface-guidelines/alerts
- **我們**：清單裡的破壞性入口用紅字列，確認時用紅色實心。案例 4 的確認畫面是自繪的底部卡片：紅色實心「移除主機」在上，主色文字「取消」在下。
- **判定：部分符合。**
  - 符合：入口與確認分開；確認在上、取消在下；取消的文字是「取消」；確認選項用紅色；移除主機屬於不常見又無法復原的動作，跳確認是合理的（〈Alerts〉"when people take an uncommon destructive action that they can't undo, it's important to display an alert"）。
  - 不符合的地方有兩個：
    1. 確認流程應使用系統的 `confirmationDialog`（action sheet），不要用自繪底部卡片。HIG 指定「對刻意動作提供選擇」的元件是 action sheet，系統版本會自動處理 Cancel 位置、iPad popover、VoiceOver 與 Liquid Glass。自繪卡片在這幾點上全部要自己補。
    2. 紅色實心是一頁中最醒目的元素，正好是 HIG 警告「人會不讀就按」的情況。HIG 也不讓破壞性按鈕當 primary／default。
  - **修正建議**：
    - 「確認移除」改用 `.confirmationDialog` 加 `Button("移除主機", role: .destructive)`，顏色和排版交給系統，不套 `InlineButtonStyle`。
    - 紅色實心只留給「整頁就是確認步驟」的獨立畫面（例如刪除會員的最後一頁）。這種畫面上，紅色實心按鈕不可綁 `.keyboardShortcut(.defaultAction)`，也不可設成 Return 鍵的預設動作。
    - 讓 `InlineButtonKind.destructive` 與 `Button(role: .destructive)` 綁在一起，例如由 role 推導 kind，或至少加守門測試確認兩者一致，讓語意和外觀同步。

## 5. 紅色用於「警告」（登出）與錯誤文字

- **HIG**：〈Color〉"Avoid using the same color to mean different things. Use color consistently throughout your interface, especially when you use it to help communicate information like status or interactivity." 〈Buttons〉的 destructive role 定義是「data destruction」。
- **我們**：紅色同時用在三種地方：(a) 真的會刪資料的動作；(b) 不會刪資料的警告動作，例如登出；(c) 不可點的錯誤說明，即案例 5 的 ErrorLabel 紅字。案例 5 錯誤說明下方是主色實心按鈕，不是紅字按鈕，但在案例 7 那類頁面上，紅字按鈕和紅字錯誤可能同時出現。
- **判定：部分符合。** iOS 系統「設定」也把「登出」做成紅字列，(b) 有系統先例。風險在 (c)：紅色同時代表「可點的動作」與「不可點的錯誤狀態」，正是 HIG 點名的混淆情況。
- **修正建議**：
  - ErrorLabel 前面維持 ⚠︎ 圖示（已經有），讓錯誤不只靠顏色辨識。
  - 確保紅字文字按鈕不會和紅字錯誤說明出現在同一區塊。
  - 「警告」類動作的範圍寫清楚，只限登出、清除記錄入口這類會失去狀態的動作，不要擴大到一般次要動作。

## 6. 觸控目標：50pt 與卡片內 34pt

- **HIG**：〈Buttons〉"As a general rule, a button needs a hit region of at least 44x44 pt"〈Accessibility〉表格列出 iOS 的 "Default control size 44x44 pt"、"Minimum control size 28x28 pt"。還有 "In general, it works well to add about 12 points of padding around elements that include a bezel. For elements without a bezel, about 24 points of padding works well around the element's visible edges."
  https://developer.apple.com/design/human-interface-guidelines/accessibility
- **我們**：標準 50pt，符合。卡片內 34pt：外觀高度 34pt 高於 28pt 的最小控制尺寸，但實作是 `.frame(minHeight: 34)` 加 `.contentShape(Capsule())`，點擊區域也只有 34pt。文字樣式沒有底色，連可見邊界都沒有。
- **判定：50pt 符合；34pt 部分符合**，外觀尺寸合規，但 hit region 低於 HIG 的 44×44pt 一般規則。
- **修正建議（必須改）**：卡片內按鈕外觀維持 34pt，但點擊區域要擴到至少 44pt。做法是在 `InlineButtonBody` 中，先 `.padding(.vertical, 5)` 再 `.contentShape(Rectangle())`；或外層加透明的點擊區域、內層畫 34pt 膠囊。同時加一個守門測試，確保每種尺寸的點擊高度都 ≥ 44pt。文字按鈕沒有 bezel，與相鄰元件（例如上方的程式碼區塊）的間距建議約 24pt；目前原型只有 12px。

## 7. 按鈕形狀：置中膠囊

- **HIG**：iOS 段落沒有規定按鈕形狀。visionOS 段落寫 "When you need to display a button by itself, prefer a capsule-shape button."；watchOS 段落寫 "watchOS displays all inline buttons using the capsule button shape."〈Toolbars〉要求工具列內自訂元件的圓角與 bar 同心。SwiftUI 的 `ButtonBorderShape.automatic` 是 "defers to the system to determine an appropriate shape for the given context and platform"。
- **我們**：一律膠囊、置中。
- **判定：HIG 未規定（iOS）。** 膠囊和 iOS 26／27 系統按鈕的外觀方向一致，也和其他平台的「單獨按鈕偏好膠囊」一致，沒有衝突。
- **建議**：文字按鈕平常看不到膠囊形狀，形狀只在按下、Button Shapes 開啟（見第 13 項）時才會顯示，這幾種情況都要畫同一個膠囊，維持一致。

## 8. 置中與最小寬 200pt

- **HIG**：iOS 沒有最小寬度或置中的規定。watchOS 段落寫 "Prefer buttons that span the width of the screen for primary actions"，只適用於 watchOS。〈Layout〉要求尊重 safe area 與 margins。SwiftUI 有 `buttonSizing(_:)` 可指定按鈕依內容寬度或彈性撐滿。
- **我們**：標準按鈕最小寬 200pt，依文字寬度延伸，置中。
- **判定：HIG 未規定。** 最小寬度能讓並列的主要與次要等寬、看起來是同一組選項，符合第 3 項「同尺寸代表同一組」的精神。
- **建議**：在 iPhone SE 寬度（320pt）且字級放大時，200pt 加左右 24pt padding 仍放得下，但長字串會折行（見第 9 項）。要確認膠囊不會超出 safe area。

## 9. Dynamic Type 與大字級

- **HIG**：〈Typography〉"Make sure your app's layout adapts to all font sizes." "Keep text truncation to a minimum as font size increases." "consider using a stacked layout"〈Layout〉"horizontally adjacent views may need to stack vertically"〈Accessibility〉"give people the option to enlarge text by at least 200 percent"。
- **我們**：字型用 `.body.weight(.semibold)`，會跟著 Dynamic Type 縮放。高度用 `minHeight`，所以會長高。設定了 `multilineTextAlignment(.center)`，可以折行。並列的兩顆按鈕在原型裡是垂直堆疊。
- **判定：符合（實作層面）。** 有兩個細節：
  1. 原型的卡片內按鈕是 15pt，實作卻與標準按鈕一樣用 `.body`（17pt），兩邊不一致，要統一。建議小型改用 `.subheadline.weight(.semibold)`，它同樣支援 Dynamic Type。
  2. 高度（50／34）和 padding（24／14）是固定常數。字級放大時字會變大，但上下留白不變，到 AX 字級時看起來會擠。
- **建議**：用 `@ScaledMetric` 讓高度與水平 padding 跟著字級縮放；在 AX5 字級下截圖，確認案例 4、8 的兩顆垂直按鈕沒有截字。

## 10. 按鈕文字

- **HIG**：〈Buttons〉"write a few words that succinctly describe what the button does … consider starting the label with a verb"〈Writing〉"When labeling buttons and links, it's almost always best to use a verb."〈Alerts〉"Always use 'Cancel' to title a button that cancels the alert's action." 大小寫規則（title／sentence case）不適用於中文。
- **我們**：新增主機、輸入配對碼、連線並加入、移除主機、再試一次、拷貝指令、登出、訂閱、還原購買、取消，都是動詞開頭。「稍後再說」也是動作語。
- **判定：符合。**
- **建議**：進行中改字照 HIG 的例子（"Checkout" → "Checking out…"）用「動詞＋中」加刪節號，原型的「測試中…」「等待主機…」已經是這種寫法。

## 11. 色彩對比

- **HIG**：〈Accessibility〉"Strive to meet color contrast minimum standards." 表格：Up to 17 pts 全部字重 4.5:1；18 pts 3:1；Bold 3:1。另有 "If your app supports Dark Mode, make sure to check the minimum contrast in both light and dark appearances."
- **我們**：所有按鈕文字一律 ≥ 4.5:1，淺色兩層、深色四層背景都實算過。淺色頁面 #F2F2F7 上的文字按鈕是 4.76／4.83；#E5E5EA 不合格（4.23／4.29），提案寫「按鈕不放這種底上，守門測試會擋」。
- **判定：大致符合，有一個缺口。**
  - 缺口在主機主題：實作中，次要文字色在有主機主題時直接用 `environment.hostThemeTint`。改成文字按鈕後，主題色會直接當成字色畫在頁面或卡片背景上。既有的 `prominentFill` 規則保證的是「實心底上的字」的對比，不保證「主題色當字色」對背景的對比。
  - **修正建議（必須改）**：為每個主機主題加測試，算 tint 當字色時對 #F2F2F7／#FFFFFF／#000／#1C1C1E／#2C2C2E／#3A3A3C 的對比；不到 4.5:1 的主題要另外提供「文字用」的較深或較亮色。
  - 「#E5E5EA 守門測試」目前只在文件中描述，要確認真的有對應的測試存在。

## 12. 增加對比（Increase Contrast）

- **HIG**：〈Color〉"If you define a custom color, make sure to supply light and dark variants, and an increased contrast option for each variant that provides a significantly higher amount of visual differentiation."〈Accessibility〉"ensure it at least provides a higher contrast color scheme when the system setting Increase Contrast is turned on."
- **我們**：`ContrastPalette` 有 light／dark／lightHighContrast／darkHighContrast 四個欄位，但有幾組的高對比值和一般值完全相同：
  - `secondaryButtonText`：light 與 lightHighContrast 都是 #075C45。
  - `destructiveButtonSoftText`：light 與 lightHighContrast 都是 #9C0010。
  - `destructiveButtonFill`：dark 與 darkHighContrast 都是 #FF8A82。
  - 提案改用的文字色（淺色 #0B7A5C、#D70015）目前沒有專屬的高對比值。
- **判定：不符合**（HIG 要求高對比版本有「顯著更高」的區分度）。
- **修正建議（必須改）**：改成文字按鈕時，為主色文字與紅色文字各定義一組 ContrastPalette，四個值都要不同。例如淺色高對比主色可用現有的 #075C45、高對比紅用 #A50011 或更深；深色高對比用更亮的 #5DE0B3、#FFB3AD。補測試確保 high-contrast 值 ≠ 一般值，而且對比更高。

## 13. Button Shapes（顯示按鈕形狀）

- **HIG／SwiftUI**：`EnvironmentValues.accessibilityShowButtonShapes`："Whether the system preference for Show Button Shapes is enabled. If this property's value is true, interactive custom controls such as buttons should be drawn in such a way that their edges and borders are clearly visible."〈Accessibility〉"Convey information with more than color alone … Offer visual indicators, like distinct shapes or icons, in addition to color to help people perceive differences in function"。
  https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityshowbuttonshapes
- **我們**：`InlineButtonStyle` 是自訂 `ButtonStyle`，src 中搜尋不到任何 `accessibilityShowButtonShapes`。改成文字按鈕後，可點性只剩顏色可以辨識，這正是 Button Shapes 要解決的問題。系統的 borderless 樣式會自行處理這個設定，自訂樣式不會。
- **判定：不符合。**
- **修正建議（必須改）**：`InlineButtonBody` 讀取 `@Environment(\.accessibilityShowButtonShapes)`；為 true 時，文字樣式（次要、警告）畫出可見的膠囊外框或淡底，讓邊界清楚可見。實心樣式本來就有邊界，不用另外處理。補一個 snapshot 或單元測試，固定「Button Shapes 開啟時文字按鈕有可見邊界」。清單中的紅字入口列也要是 `Button`，系統才會在這個設定下為它加形狀。

## 14. 降低透明度（Reduce Transparency）與 Liquid Glass

- **HIG**：〈Materials〉"Don't use Liquid Glass in the content layer. … Instead, use Standard materials for elements in the content layer" "Liquid Glass forms a distinct functional layer for controls and navigation elements — like tab bars and sidebars — that floats above the content layer"。例外是 Slider、Toggle 等元件啟用時的暫時玻璃效果。〈Color〉"To emphasize primary actions, apply color to the background rather than to symbols or text."
  https://developer.apple.com/design/human-interface-guidelines/materials
- **我們**：內容區（包含底部固定區、浮動區）一律實色，不用玻璃；主要動作用主色填底。
- **判定：符合。** 全部用實色，Reduce Transparency 開啟與否外觀都不變，也符合「主要動作把顏色放在背景」。
- **建議**：「底部固定區」如果改用系統 `.toolbar(placement: .bottomBar)` 或 `safeAreaBar`，系統會自動套 Liquid Glass。那屬於工具列，不算內容區，不違規，但和自繪的實色底部區外觀會不同。ADR 要寫清楚哪些畫面走系統工具列、哪些走自繪底部區，避免兩種寫法混用。

## 15. 深色模式

- **HIG**：〈Dark Mode〉"Ensure that your app looks good in both appearance modes." "in Dark Mode with Increase Contrast and Reduce Transparency turned on … you may find places where dark text is less legible" "Avoid using hard-coded color values or colors that don't adapt." iOS 有 base 與 elevated 兩組背景。
- **我們**：每個顏色都有淺色與深色版本；深色紅實心用黑字（9.21）；深色背景算到第四層 #3A3A3C（elevated 層）。
- **判定：符合。** 顏色是程式碼中的 `ThemeColor` 常數，不是 asset catalog 的 Color Set，但有提供可適應外觀的變體，符合 HIG 的意圖。
- **建議**：深色加 Increase Contrast 的組合，要以實機或模擬器截圖確認，不能只看計算值（HIG 特別點名這個組合）。

## 16. 主題色（tint／accent）

- **HIG**：〈Buttons〉"a primary button uses an app's accent color"〈Color〉"Avoid using the same color to mean different things"。對 borderless 按鈕用品牌色是允許的，但非互動文字就不要用同一個顏色。
- **我們**：主要按鈕用主色或主機主題填色；次要文字按鈕用主色或主題 tint。導覽列返回鍵也是主色。
- **判定：部分符合。** 方向正確，但有兩點要守住：(a) 主色、主題 tint 不可再用在不可點的文字上，例如狀態標籤「已連線」、說明文字；(b) 主題 tint 當字色的對比見第 11 項。
- **建議**：在 DESIGN.md 明訂「主色字＝可點」，並 grep 既有畫面，把非互動文字上的主色改成 label 系列顏色。

## 17. 按下、停用與進行中狀態

- **HIG**：〈Buttons〉"Always include a press state for a custom button."〈Buttons › iOS〉"Configure a button to display an activity indicator when you need to provide feedback about an action that doesn't instantly complete. … you can also configure the button to display a different label alongside the activity indicator. For example, the label 'Checkout' could change to 'Checking out…'"〈Progress indicators〉"Spinners are also good for communicating progress within a small area, such as … next to a specific control, such as a button"。
- **我們**：
  - 按下：整顆 opacity 0.8。
  - 停用：提案寫「整顆變淡」，但實作是改成中性淡底加 `secondaryText` 字色，不是整顆降透明度。
  - 進行中：按鈕內放轉圈並改字。
- **判定**：進行中**符合**（幾乎就是 HIG 的原例）；按下**部分符合**；停用 **HIG 未規定**具體做法。
- **建議**：
  1. 按下狀態：文字按鈕沒有底，0.8 的透明度變化幾乎看不出來。建議文字樣式按下時降到約 0.4–0.5，或短暫顯示淡底膠囊。
  2. 停用：文件與程式碼要一致。若採文字按鈕，停用就是字色改成 `secondaryText`（或 tertiary），不要再畫中性淡底，否則會變回「有底」樣式。
  3. 進行中：同時把按鈕設為停用，避免重複觸發；轉圈的 `ProgressView` 加 `.accessibilityHidden(true)`，VoiceOver 只讀改過的文字。

## 18. VoiceOver

- **HIG**：〈VoiceOver〉"Provide alternative labels for all key interface elements. … Add labels to any custom elements your app defines."〈Accessibility〉要求以 VoiceOver 說明介面。
- **我們**：按鈕都有文字 label；自訂 `ButtonStyle` 套在 `Button` 上，保留 button trait。
- **判定：符合（前提是一律用 `Button`）。**
- **建議**：
  - 「移除主機」「刪除會員」這類紅字清單列必須是 `Button`，不能是加了 `onTapGesture` 的 `Text`，才有 button trait，Button Shapes 也才會生效。
  - 卡片內小工具的文字要自帶語意，例如用「拷貝指令」而不是只有「拷貝」，或補 `accessibilityLabel`。
  - 破壞性與警告按鈕可加 `accessibilityHint` 說明後果，例如「會要求確認」。

## 19. 只靠顏色區分（色盲）

- **HIG**：〈Accessibility〉"Convey information with more than color alone. … people who are color blind may have particular difficulty with pairings such as red-green"
- **我們**：主色為綠（#0B7A5C），破壞性為紅。主要實心與破壞性實心只差在顏色。
- **判定：部分符合。** 兩者不會同頁出現（一頁最多一顆實心），按鈕文字也已說明動作，風險低。但紅綠正是 HIG 點名的組合。
- **建議**：破壞性確認按鈕可加 `trash` 等 SF Symbol（〈Buttons〉"Try to associate familiar actions with familiar icons"），讓破壞性不只靠紅色辨識。若照第 4 項改用系統 `confirmationDialog`，這一點由系統處理。

## 20. 同頁一致性：登出（文字按鈕）vs 刪除會員（紅字列）

- **HIG**：〈Accessibility〉"Intuitive. Your interface uses familiar and consistent interactions"〈Writing〉"Choose a style for each UI element type and use it consistently"
- **我們**：案例 7 同一頁裡，「登出」是置中紅色文字按鈕，「刪除會員」是紅字清單列。兩者都是頁尾的警告或破壞性入口，外觀卻不同。
- **判定：部分符合**（HIG 沒有針對這種情況的明文，但有一致性原則）。
- **建議**：清單頁的頁尾入口統一成紅字清單列，登出也一樣，這也是 iOS「設定」的做法。紅色文字按鈕留給非清單頁面，例如付費牆、引導頁。

---

## 總結

### 必須改（不改就與 HIG 或 SwiftUI 文件明文衝突）

1. **支援 Button Shapes**（第 13 項）：讀 `accessibilityShowButtonShapes`，開啟時文字按鈕要畫出可見膠囊邊界。改成文字按鈕之後，這是唯一不靠顏色的可點提示。
2. **卡片內 34pt 按鈕的點擊區域擴到 ≥ 44pt**（第 6 項）：外觀可維持 34pt；補守門測試。
3. **Increase Contrast 變體要真的不同**（第 12 項）：新的主色文字、紅色文字，以及現有 `destructiveButtonFill` 的深色版，高對比值都要和一般值不同而且對比更高。
4. **破壞性確認改用系統 `confirmationDialog` 加 `role: .destructive`**（第 4 項）：不要自繪紅色實心底部卡片。獨立確認頁保留紅色實心時，不可設為 default 或 Return 鍵動作；`InlineButtonKind.destructive` 要和 `ButtonRole.destructive` 綁在一起。
5. **主機主題 tint 當字色的對比要驗證**（第 11 項）：每個主題 × 六種背景都要 ≥ 4.5:1，不足的主題另外給文字用色。

### 建議改

1. 文字按鈕的按下狀態加強，0.8 透明度太弱（第 17 項）。
2. 停用狀態的文件與程式碼要一致；文字按鈕停用只改字色，不畫底（第 17 項）。
3. 進行中時同時停用按鈕，轉圈對 VoiceOver 隱藏（第 17、18 項）。
4. 小型按鈕字型改成 `.subheadline`，與原型一致；高度與 padding 用 `@ScaledMetric`；在 AX5 字級截圖驗證（第 9 項）。
5. 紅色不和紅字錯誤說明同區出現；「警告」範圍限定在登出、清除記錄這類動作（第 5 項）。
6. 主色或主題 tint 只用在可互動元素上，DESIGN.md 明訂並清查既有畫面（第 16 項）。
7. 清單頁的登出也改成紅字列，與刪除會員一致（第 20 項）。
8. 紅字入口列與所有頁內動作一律用 `Button`；卡片內工具的文字要自帶語意（第 18 項）。
9. 破壞性確認加 SF Symbol，避免只靠紅綠色區分（第 19 項）。
10. ADR 寫清楚「系統 bottomBar 工具列（會套玻璃）」與「自繪實色底部區」各自用在哪些畫面（第 14 項）。
11. 文字按鈕與相鄰無邊框元件的間距建議約 24pt（第 6 項）。

### 已符合、可保留

實心／文字兩層樣式、一頁最多一顆實心、同尺寸只用樣式分層、內容區不用 Liquid Glass、主要動作把顏色放在背景、進行中在按鈕內轉圈並改字、動詞開頭的按鈕文字、「取消」放在最下方、淺色與深色都實算 4.5:1。

### HIG 未規定（屬於自家設計決策，不衝突）

iOS 按鈕的膠囊形狀、置中、最小寬 200pt、50pt 高度、停用的具體外觀。
