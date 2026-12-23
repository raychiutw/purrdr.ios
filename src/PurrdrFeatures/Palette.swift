import PurrdrCore
import PurrdrNotificationContent
import PurrdrDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 一個自訂顏色的四個值(DESIGN.md:light／dark／各自 high contrast),給對比測試用;畫面的顏色不從這四個欄位組。
struct ContrastPalette: Sendable {
    var light: ThemeColor
    var dark: ThemeColor
    var lightHighContrast: ThemeColor
    var darkHighContrast: ThemeColor
    /// 深色外觀(含增加對比)用系統色而不是自訂色(#649 的系統橙):`dark`／`darkHighContrast` 記的是約值,給對比測試用。
    var systemInDark: SystemColor? = nil
    /// 表格裡的名稱;測試自己組的值沒有,也就不能拿來上色。
    var token: String? = nil

    var usesSystemInDark: Bool { systemInDark != nil }

    private var design: TransitionColor {
        guard let token else { preconditionFailure("不是表格裡的顏色") }
        return TransitionPalette.color(token)
    }

    #if canImport(UIKit)
    /// 同 `color` 的 UIKit 版(給 UIKit appearance 用)。
    var uiColor: UIColor { design.uiColor }
    #endif

    var color: Color { design.color }
}

/// App 唯一的色票(#1556、#1557):一個用途一個 token,淺色、深色與各自的增加對比各一個值,隨外觀解析。
/// 名稱(raw value)與色票清單相同。色值與規則寫在 `PurrdrDesign` 的表格(`TokenTable.swift`),這裡只是轉接(#1594,#1597 移除);畫面用 `.palette(.ink)`,不直接寫系統色名、色碼或舊色彩型別
/// (`PaletteColorUsageTests`)。
/// **底色不在這裡**(#1596):畫面只說「這是什麼」(`card`、`box`、`field`、`listRow`、`panel`、`surfaceMark`……),
/// 底色與邊線由 `PurrdrDesign` 依所在容器決定,所以畫面挑不到底色。對比以 `PaletteTests` 對每個 token 標註的底色計算。
enum PaletteToken: String, CaseIterable, Sendable {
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
    /// 使用者泡泡上的字。
    case onBubbleUser = "on-bubble-user"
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
    /// 流量圖 Wi-Fi 與送出。
    case dataUsageWifi = "data-usage-wifi"
    /// 流量圖行動網路、總計與收到。
    case dataUsageCellular = "data-usage-cellular"
    /// 流量圖「其他」。
    case dataUsageOther = "data-usage-other"
    /// 用量條與用量環的軌道(半透明)。
    case usageTrack = "usage-track"
    /// 淡綠底(膠囊、卡片選取)。
    case accentWash = "accent-wash"
    /// 圖示的淡綠圓底。
    case accentWashStrong = "accent-wash-strong"
    /// 搜尋命中的高亮。
    case searchHighlight = "search-highlight"
    /// 列上「剛剛」標籤的底。
    case needsYouWash = "needs-you-wash"
    /// 按下時疊上的淡色。
    case pressedWash = "pressed-wash"
    /// 用量面板圓環的軌道。
    case usageTrackInk = "usage-track-ink"
    /// 圖片檢視器的黑底。
    case mediaBackdrop = "media-backdrop"
    /// 黑底上的白色字與控制項。
    case onMedia = "on-media"
    case onMediaSecondary = "on-media-secondary"
    case onMediaCaption = "on-media-caption"
    case onMediaDim = "on-media-dim"
    /// 照片上記號的深底。
    case photoMark = "photo-mark"
    /// 白字底(徽章、頭像)上的字。
    case onFill = "on-fill"
    /// 小工具頭像狀態點的外圈。
    case avatarDotRing = "avatar-dot-ring"
    /// 左滑中性動作的底。
    case swipeNeutral = "swipe-neutral"
    /// 終端機停用按鍵的字。
    case terminalKeyInkDimmed = "terminal-key-ink-dimmed"

    typealias Role = ColorRole

    private var design: TransitionColor { TransitionPalette.color(rawValue) }

    var role: Role { design.role }

    /// 這個前景出現在哪些底上。
    var backgrounds: [PaletteToken] { design.backgrounds.map(Self.named) }

    /// 四個值。系統色等義的 token(見 `systemColor`)這裡是系統色的約值,給對比測試用。
    var values: ContrastPalette { ContrastPalette(design.shade, systemInDark: design.systemInDark, token: rawValue) }

    /// 這個底色直接放在哪些底上,與要分得出來的最低對比(`PaletteTests`,一般與 elevated 兩個層次都算)。
    /// 系統色的 token(`surface-card`)不列:分層由系統決定。
    var underlays: (tokens: [PaletteToken], minimum: Double) {
        (design.standsOutFrom.map(Self.named), design.standsOutMinimum)
    }

    /// 深色 sheet(`userInterfaceLevel == .elevated`)裡的四個值;淺色與一般層次相同。
    var elevatedValues: ContrastPalette { ContrastPalette(design.elevated, systemInDark: design.systemInDark, token: rawValue) }

    private static func named(_ name: String) -> PaletteToken {
        guard let token = PaletteToken(rawValue: name) else { preconditionFailure("色票沒有 \(name)") }
        return token
    }

    /// 畫面用的顏色:外觀、層次與系統色都由 `PurrdrDesign` 的解析入口決定。
    var color: Color { design.color }

    #if canImport(UIKit)
    var uiColor: UIColor { design.uiColor }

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
    static let all = [badge, avatar1, avatar2, avatar3, avatar4, avatar5, avatar6]

    /// 頭像底色 `avatar-1…6`。
    static func avatar(slot: AgentAvatarSlot) -> WhiteTextFill {
        switch slot {
        case .slot1: avatar1
        case .slot2: avatar2
        case .slot3: avatar3
        case .slot4: avatar4
        case .slot5: avatar5
        case .slot6: avatar6
        }
    }

    var color: Color { token.color }
    var textColor: Color { PaletteToken.onFill.color }
}

extension ShapeStyle where Self == Color {
    /// 色票裡的顏色:`.foregroundStyle(.palette(.ink))`。
    static func palette(_ token: PaletteToken) -> Color { token.color }
}

// MARK: - 暫時轉接(#1594,#1597 移除):由 `PurrdrDesign` 的表格組出舊型別

extension ThemeColor {
    init(_ color: TransitionRGB) {
        self.init(red: color.red, green: color.green, blue: color.blue)
    }
}

extension ContrastPalette {
    init(named name: String) {
        let design = TransitionPalette.color(name)
        self.init(design.shade, systemInDark: design.systemInDark, token: name)
    }

    init(_ shade: TransitionShade?, systemInDark: SystemColor?, token: String) {
        guard let shade else { preconditionFailure("\(token) 是系統色,沒有色值") }
        self.init(
            light: ThemeColor(shade.light), dark: ThemeColor(shade.dark),
            lightHighContrast: ThemeColor(shade.lightHighContrast), darkHighContrast: ThemeColor(shade.darkHighContrast),
            systemInDark: systemInDark, token: token)
    }
}
