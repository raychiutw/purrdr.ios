// 角色 × 容器的底色規則(#1596):畫面只說「這是什麼」,底色與邊線在這裡由它所在的底決定。
// 純值、沒有 SwiftUI,macOS `swift test` 全測(`SurfaceRuleTests`)。

/// 畫面所在的容器;由 `appContainer(_:)` 宣告。
public enum Container: CaseIterable, Sendable {
    /// 一般頁面。
    case page
    /// 聊天畫面的根。
    case chat
    /// grouped 清單頁(`appGroupedList()`)。
    case groupedList
    /// sheet 裡透出系統玻璃的清單(`appSheetList()`)。
    case sheetList
    /// 不是清單的 sheet 內容(`interruptionTask()` 宣告)。
    case sheet
    /// 浮在內容上的系統玻璃(`floatingGlass(in:)`)。
    case glass
    /// 浮在不知道是什麼內容上的不透明卡片(例:Tailscale check 提示)。
    case floating
}

/// 某個位置「下面是什麼」:容器本身,或放在容器上的元件內部。
enum Backdrop: CaseIterable, Sendable {
    /// 上面沒有任何容器宣告(漏掉的呈現根);元件用帶邊線的安全樣式,除錯版直接失敗。
    case undeclared
    case page, chat, groupedList, sheetList, sheet, glass, floating
    case listRow, sheetRow, selectedRow, card, box, field, bubbleAgent, bubbleUser

    init(_ container: Container?) {
        switch container {
        case nil: self = .undeclared
        case .page: self = .page
        case .chat: self = .chat
        case .groupedList: self = .groupedList
        case .sheetList: self = .sheetList
        case .sheet: self = .sheet
        case .glass: self = .glass
        case .floating: self = .floating
        }
    }
}

/// 畫面上的一塊是什麼。
enum Element: CaseIterable, Sendable {
    /// 卡片與區塊。
    case card
    /// 卡片或列裡再一塊(指令框、選項列)。
    case box
    /// 輸入欄。
    case field
    case listRow, selectedRow
    case bubbleAgent, bubbleUser
    /// 停用與中性控制。
    case disabledControl
    /// 蓋在內容上的不透明面板(slash 選單、註記卡)。
    case panel
}

struct SurfaceStyle: Equatable, Sendable {
    var fill: Token
    var border: Token?
    /// 裡面的文字按鈕與連結色。
    var tint: Token?
    /// 裡面的元件看到的底。
    var inner: Backdrop
}

/// `container` 是最近宣告的容器(清單列要知道自己在不在 sheet 裡;`nil` 是沒宣告),`parent` 是直接墊在下面的底。
func surfaceStyle(for element: Element, on parent: Backdrop, in container: Container?) -> SurfaceStyle {
    switch element {
    case .card:
        // 直接放在容器底上:不加邊線;放在玻璃、浮層或另一塊上:加邊線才分得出來。
        let (fill, border): (Token, Token?) = switch parent {
        case .chat, .sheet: (.surfaceRaised, nil)
        // grouped 頁面底和 `surface-raised` 同值,所以和清單列底同色。
        case .page, .groupedList: (.surfaceList, nil)
        case .sheetList: (.surfaceField, nil)
        case .undeclared, .glass, .floating, .listRow, .sheetRow, .selectedRow, .card, .box, .field, .bubbleAgent, .bubbleUser:
            (.surfaceRaised, .separator)
        }
        return SurfaceStyle(fill: fill, border: border, tint: .accentText, inner: .card)
    case .box:
        return SurfaceStyle(fill: .surfaceRaised, border: .separator, tint: .accentText, inner: .box)
    case .field:
        return SurfaceStyle(fill: .surfaceField, border: .separator, tint: nil, inner: .field)
    case .listRow:
        // 白底清單(sheet)的灰列在淺色增加對比時是白色,會消失,所以用欄位底。
        return container == .sheetList
            ? SurfaceStyle(fill: .surfaceField, border: nil, tint: nil, inner: .sheetRow)
            : SurfaceStyle(fill: .surfaceList, border: nil, tint: nil, inner: .listRow)
    case .selectedRow:
        return SurfaceStyle(fill: .surfaceSelected, border: nil, tint: nil, inner: .selectedRow)
    case .bubbleAgent:
        return SurfaceStyle(fill: .bubbleAgent, border: nil, tint: .accentText, inner: .bubbleAgent)
    case .bubbleUser:
        return SurfaceStyle(fill: .bubbleUser, border: nil, tint: .onBubbleUser, inner: .bubbleUser)
    case .disabledControl:
        return SurfaceStyle(fill: .disabledFill, border: .separator, tint: nil, inner: parent)
    case .panel:
        return SurfaceStyle(fill: .surfaceChat, border: .separator, tint: nil, inner: .card)
    }
}

/// 不分邊線、沒有內外之分的小面積底(圓形墊底、標籤、方塊)。
public enum SurfaceMark: CaseIterable, Sendable {
    /// 凹下的小底:圖示底、縮圖佔位、表格標題。
    case well
    /// 圖示圓底與清單裡的反白。
    case chip
    /// 列上的小標籤。
    case tag
    /// 影片縮圖上播放符號的墊底。
    case mediaBadge
    /// 頭像狀態圓點的外圈(挖空)。
    case statusRing
    /// 版面圖的 Agent 與 shell 方塊。
    case layoutAgent, layoutShell
    /// 回到聊天底色的那一塊:玻璃上的選項、外框另畫的按鈕、實心符號中間挖空。
    case base
    /// 貼邊的橫條(終端機按鍵列、狀態列、提示列)。
    case bar
    /// 全頁清單兩側露出的頁面底。
    case pageMargin
    /// 終端機按鍵。
    case terminalKey, terminalKeyPressed, terminalKeyLocked, terminalKeyLockedPressed

    var token: Token {
        switch self {
        case .well: .surfaceRaised
        case .chip: .surfaceField
        case .tag: .page
        case .mediaBadge: .surfaceCard
        case .statusRing: .surfaceList
        case .layoutAgent: .bubbleAgent
        case .layoutShell: .surfaceCard
        case .base: .surfaceChat
        case .bar: .surfaceCard
        case .pageMargin: .page
        case .terminalKey: .terminalKey
        case .terminalKeyPressed: .terminalKeyPressed
        case .terminalKeyLocked: .terminalKeyLocked
        case .terminalKeyLockedPressed: .terminalKeyLockedPressed
        }
    }
}

/// 小面積底的色值:只有 `base` 看容器——在玻璃上半透明,讓玻璃透出來。
func markStyle(_ mark: SurfaceMark, in container: Container?) -> (fill: Token, opacity: Double) {
    (mark.token, mark == .base && container == .glass ? 0.55 : 1)
}

/// 行內程式碼的底:灰泡泡裡用 `surface-inset`,其他地方用 `surface-raised`。
func inlineCodeToken(inBubble: Bool) -> Token { inBubble ? .surfaceInset : .surfaceRaised }

/// sRGB 加不透明度(列按下時把系統分隔線色疊在列底上)。
struct RGBA: Equatable {
    var red, green, blue, alpha: Double

    func over(_ base: RGBA) -> RGBA {
        let mix = { (top: Double, bottom: Double) in top * alpha + bottom * (1 - alpha) }
        return RGBA(red: mix(red, base.red), green: mix(green, base.green), blue: mix(blue, base.blue), alpha: 1)
    }
}
