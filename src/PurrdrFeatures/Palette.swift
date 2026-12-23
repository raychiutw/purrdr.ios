import PurrdrDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// App 唯一的色票(#1556、#1557):一個用途一個 token,淺色、深色與各自的增加對比各一個值,隨外觀解析。
/// 名稱(raw value)與色票清單相同。色值與規則寫在 `PurrdrDesign` 的表格(`TokenTable.swift`),這裡只是轉接(#1594,#1597 移除);畫面用 `.palette(.ink)`,不直接寫系統色名、色碼或舊色彩型別
/// (`PaletteColorUsageTests`)。對比以 `PaletteTests` 對每個 token 標註的底色計算。
enum PaletteToken: String, CaseIterable, Sendable {
    /// 頁面底(grouped 頁面、聊天列表頁)。
    case page
    /// 聊天畫面底。
    case surfaceChat = "surface-chat"
    /// grouped 清單的列底與卡片。
    case surfaceCard = "surface-card"
    /// 搜尋框與輸入欄底。
    case surfaceField = "surface-field"
    /// 所有清單列底(淺色同欄位灰、深色同卡片灰)。
    case surfaceList = "surface-list"
    /// 寬視窗分欄裡選取中的清單列底。
    case surfaceSelected = "surface-selected"
    /// Agent 泡泡裡的行內程式碼底。
    case surfaceInset = "surface-inset"
    /// 聊天裡泡泡外的區塊與卡片底。
    case surfaceRaised = "surface-raised"
    /// 列與列之間的分隔線。
    case separator
    /// 主要文字。
    case ink
    /// 次要文字(副標、時間、狀態);停用按鈕的字。
    case inkSecondary = "ink-secondary"
    /// App 綠:所有綠底填色;不承載小字。增加對比:淺色不變深(上面是黑字),深色用較深的綠(上面是白字)。
    case accent
    /// 綠底上的字與符號。
    case onAccent = "on-accent"
    /// 綠色文字。
    case accentText = "accent-text"
    /// 使用者訊息泡泡。
    case bubbleUser = "bubble-user"
    /// 使用者泡泡上的字。
    case onBubbleUser = "on-bubble-user"
    /// Agent 回覆泡泡。
    case bubbleAgent = "bubble-agent"
    /// Agent 泡泡上的字。
    case onBubbleAgent = "on-bubble-agent"
    /// 工作中狀態點與文字。
    case statusWorking = "status-working"
    /// 需要你:狀態點與文字。
    case statusNeedsYou = "status-needs-you"
    /// 完成、閒置狀態點。
    case statusIdle = "status-idle"
    /// 破壞性動作與錯誤文字。
    case destructive
    /// 用量環「充足」(Context 圓環;70% 以下)。
    case usageAmple = "usage-ample"
    /// 用量環「偏高」(70% 起)。
    case usageLow = "usage-low"
    /// 用量環「將用完」(85% 起)。
    case usageDepleted = "usage-depleted"
    /// 未讀標記與左滑紅色動作的底(白字)。
    case badge
    /// 停用按鈕底。
    case disabledFill = "disabled-fill"
    /// 引用左側直線。
    case quoteBar = "quote-bar"
    /// 頭像底色(白字)。
    case avatar1 = "avatar-1"
    /// 頭像底色(白字)。
    case avatar2 = "avatar-2"
    /// 頭像底色(白字)。
    case avatar3 = "avatar-3"
    /// 頭像底色(白字)。
    case avatar4 = "avatar-4"
    /// 頭像底色(白字)。
    case avatar5 = "avatar-5"
    /// 頭像底色(白字)。
    case avatar6 = "avatar-6"

    typealias Role = ColorRole

    private var design: TransitionColor { TransitionPalette.color(rawValue) }

    var role: Role { design.role }

    /// 這個前景出現在哪些底上。
    var backgrounds: [PaletteToken] { design.backgrounds.map(Self.named) }

    /// 四個值。系統色等義的 token(見 `systemColor`)這裡是系統色的約值,給對比測試用。
    var values: ContrastPalette { ContrastPalette(design.shade, systemInDark: design.systemInDark, name: rawValue) }

    /// 這個底色直接放在哪些底上,與要分得出來的最低對比(`PaletteTests`,一般與 elevated 兩個層次都算)。
    /// 系統色的 token(`surface-card`)不列:分層由系統決定。
    var underlays: (tokens: [PaletteToken], minimum: Double) {
        (design.standsOutFrom.map(Self.named), design.standsOutMinimum)
    }

    /// 深色 sheet(`userInterfaceLevel == .elevated`)裡的四個值;淺色與一般層次相同。
    var elevatedValues: ContrastPalette { ContrastPalette(design.elevated, systemInDark: design.systemInDark, name: rawValue) }

    private static func named(_ name: String) -> PaletteToken {
        guard let token = PaletteToken(rawValue: name) else { preconditionFailure("色票沒有 \(name)") }
        return token
    }

    #if canImport(UIKit)
    /// 等義於系統語意色的 token 直接用系統色(深色的 elevated 層次與「增加對比」跟著系統)。
    private var systemColor: UIColor? { design.system?.uiColor }

    /// 層次(一般或 elevated)只在這裡解析,畫面不判斷。
    var uiColor: UIColor {
        if let systemColor { return systemColor }
        let base = values.uiColor, elevated = elevatedValues.uiColor
        return UIColor { traits in
            (traits.userInterfaceLevel == .elevated ? elevated : base).resolvedColor(with: traits)
        }
    }
    var color: Color { Color(uiColor: uiColor) }
    #else
    var color: Color { values.color }
    #endif
}

/// 白字底(`Role.whiteTextFill`:徽章、頭像)與它上面的字色。只有這裡列出的 token 拿得到白字,
/// 所以白字配到別的底色上會編不過;對比由 `PaletteTests` 以白字計算。
struct WhiteTextFill: Equatable, Sendable {
    let token: PaletteToken

    private init(_ token: PaletteToken) {
        self.token = token
    }

    static let badge = WhiteTextFill(.badge)
    static let avatar1 = WhiteTextFill(.avatar1)
    static let avatar2 = WhiteTextFill(.avatar2)
    static let avatar3 = WhiteTextFill(.avatar3)
    static let avatar4 = WhiteTextFill(.avatar4)
    static let avatar5 = WhiteTextFill(.avatar5)
    static let avatar6 = WhiteTextFill(.avatar6)
    /// 壓在照片與影片縮圖上的記號(白邊、白色符號)的中性深底。
    static let photoMark = avatar6
    /// 記號當底用時的不透明度:白邊與白色符號對它在任何照片上 ≥ 3:1(`ControlFillTests`)。
    static let photoMarkOpacity = 0.75
    static let all = [badge, avatar1, avatar2, avatar3, avatar4, avatar5, avatar6]

    /// 頭像底色 `avatar-1…6`;編號超出範圍用中性的 `avatar-6`。
    static func avatar(slot: Int) -> WhiteTextFill {
        let avatars = [avatar1, avatar2, avatar3, avatar4, avatar5, avatar6]
        return avatars.indices.contains(slot - 1) ? avatars[slot - 1] : avatar6
    }

    var color: Color { token.color }
    var textColor: Color { .white }
}

extension ShapeStyle where Self == Color {
    /// 色票裡的顏色:`.foregroundStyle(.palette(.ink))`。
    static func palette(_ token: PaletteToken) -> Color { token.color }
}

extension PaletteToken {
    /// 送給後台的主機圖示色:wire 上只能是一個固定色碼,用 `accent` 的淺色值(不隨外觀變)。
    static let pushIconHex = BrandHex.light
}
