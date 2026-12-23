import PurrdrCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// App 唯一的色票(#1556、#1557):一個用途一個 token,淺色、深色與各自的增加對比各一個值,隨外觀解析。
/// 名稱(raw value)與色票清單相同。色值只寫在這個檔案;畫面用 `.palette(.ink)`,不直接寫系統色名、色碼或舊色彩型別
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

    enum Role: Sendable {
        /// 底色與填色,本身不是前景。
        case surface
        /// 分隔線、引用線等純裝飾,沒有對比門檻。
        case decorative
        /// 字:≥ 4.5:1。
        case text
        /// 圖示與狀態點:≥ 3:1。
        case graphic
        /// 上面放白字的填色。
        case whiteTextFill
    }

    var role: Role {
        switch self {
        case .page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceInset, .surfaceRaised, .accent, .bubbleUser, .bubbleAgent, .disabledFill:
            .surface
        case .separator, .quoteBar:
            .decorative
        case .ink, .inkSecondary, .onAccent, .accentText, .onBubbleUser, .onBubbleAgent, .statusWorking, .statusNeedsYou, .destructive:
            .text
        case .statusIdle, .usageAmple, .usageLow, .usageDepleted:
            .graphic
        case .badge, .avatar1, .avatar2, .avatar3, .avatar4, .avatar5, .avatar6:
            .whiteTextFill
        }
    }

    /// 這個前景出現在哪些底上。
    var backgrounds: [PaletteToken] {
        switch self {
        case .ink:
            [.page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceInset, .surfaceRaised, .bubbleAgent]
        case .inkSecondary:
            [.page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceRaised, .disabledFill]
        case .onAccent:
            [.accent]
        case .accentText:
            [.page, .surfaceChat, .surfaceCard, .surfaceList, .surfaceRaised, .bubbleAgent]
        case .onBubbleUser:
            [.bubbleUser]
        case .onBubbleAgent:
            [.bubbleAgent]
        case .statusWorking, .statusNeedsYou, .statusIdle, .destructive:
            [.page, .surfaceChat, .surfaceCard, .surfaceList, .surfaceSelected, .surfaceRaised]
        case .usageAmple, .usageLow, .usageDepleted:
            [.surfaceChat, .surfaceCard, .surfaceRaised]
        default:
            []
        }
    }

    /// 四個值。系統色等義的 token(見 `systemColor`)這裡記的是系統色的約值,給對比測試用。
    var values: ContrastPalette {
        switch self {
        case .page:
            ContrastPalette(
                light: ThemeColor(red: 0xF2, green: 0xF2, blue: 0xF7), dark: ThemeColor(red: 0x00, green: 0x00, blue: 0x00),
                lightHighContrast: ThemeColor(red: 0xEB, green: 0xEB, blue: 0xF0), darkHighContrast: ThemeColor(red: 0x00, green: 0x00, blue: 0x00))
        case .surfaceChat:
            ContrastPalette(
                light: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), dark: ThemeColor(red: 0x00, green: 0x00, blue: 0x00),
                lightHighContrast: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), darkHighContrast: ThemeColor(red: 0x00, green: 0x00, blue: 0x00))
        case .surfaceCard:
            ContrastPalette(
                light: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), dark: ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E),
                lightHighContrast: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), darkHighContrast: ThemeColor(red: 0x24, green: 0x24, blue: 0x26))
        case .surfaceField:
            ContrastPalette(
                light: ThemeColor(red: 0xE3, green: 0xE3, blue: 0xE8), dark: ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E),
                lightHighContrast: ThemeColor(red: 0xEB, green: 0xEB, blue: 0xF0), darkHighContrast: ThemeColor(red: 0x24, green: 0x24, blue: 0x26))
        case .surfaceList:
            ContrastPalette(
                light: ThemeColor(red: 0xE3, green: 0xE3, blue: 0xE8), dark: ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E),
                lightHighContrast: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), darkHighContrast: ThemeColor(red: 0x24, green: 0x24, blue: 0x26))
        case .surfaceSelected:
            // 原本的 neutralSelection(systemGray5)對 `surface-list` 淺色分不出、次要文字在深色不到 4.5:1,所以另定值(#1558)。
            ContrastPalette(
                light: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), dark: ThemeColor(red: 0x26, green: 0x26, blue: 0x28),
                lightHighContrast: ThemeColor(red: 0xEB, green: 0xEB, blue: 0xF0), darkHighContrast: ThemeColor(red: 0x19, green: 0x19, blue: 0x1B))
        case .surfaceInset:
            ContrastPalette(
                light: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), dark: ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E),
                lightHighContrast: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), darkHighContrast: ThemeColor(red: 0x24, green: 0x24, blue: 0x26))
        case .surfaceRaised:
            ContrastPalette(
                light: ThemeColor(red: 0xF2, green: 0xF2, blue: 0xF7), dark: ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E),
                lightHighContrast: ThemeColor(red: 0xEB, green: 0xEB, blue: 0xF0), darkHighContrast: ThemeColor(red: 0x24, green: 0x24, blue: 0x26))
        case .separator:
            ContrastPalette(
                light: ThemeColor(red: 0xC6, green: 0xC6, blue: 0xC8), dark: ThemeColor(red: 0x38, green: 0x38, blue: 0x3A),
                lightHighContrast: ThemeColor(red: 0x8E, green: 0x8E, blue: 0x93), darkHighContrast: ThemeColor(red: 0x8E, green: 0x8E, blue: 0x93))
        case .ink:
            ContrastPalette(
                light: ThemeColor(red: 0x00, green: 0x00, blue: 0x00), dark: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF),
                lightHighContrast: ThemeColor(red: 0x00, green: 0x00, blue: 0x00), darkHighContrast: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF))
        case .inkSecondary:
            ContrastPalette(
                light: ThemeColor(red: 0x63, green: 0x63, blue: 0x66), dark: ThemeColor(red: 0x8D, green: 0x8D, blue: 0x93),
                lightHighContrast: ThemeColor(red: 0x48, green: 0x48, blue: 0x4A), darkHighContrast: ThemeColor(red: 0xC7, green: 0xC7, blue: 0xCC))
        case .accent:
            ContrastPalette(
                light: BrandColor.light, dark: BrandColor.dark,
                lightHighContrast: BrandColor.light, darkHighContrast: BrandColor.lightHighContrast)
        case .onAccent:
            ContrastPalette(
                light: ThemeColor(red: 0x00, green: 0x00, blue: 0x00), dark: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF),
                lightHighContrast: ThemeColor(red: 0x00, green: 0x00, blue: 0x00), darkHighContrast: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF))
        case .accentText:
            ContrastPalette(
                light: ThemeColor(red: 0x28, green: 0x70, blue: 0x5A), dark: BrandColor.dark,
                lightHighContrast: BrandColor.lightHighContrast, darkHighContrast: BrandColor.darkHighContrast)
        case .bubbleUser:
            Self.accent.values
        case .onBubbleUser:
            Self.onAccent.values
        case .bubbleAgent:
            ContrastPalette(
                light: ThemeColor(red: 0xE9, green: 0xE9, blue: 0xEB), dark: ThemeColor(red: 0x2C, green: 0x2C, blue: 0x2E),
                lightHighContrast: ThemeColor(red: 0xEB, green: 0xEB, blue: 0xF0), darkHighContrast: ThemeColor(red: 0x36, green: 0x36, blue: 0x38))
        case .onBubbleAgent:
            Self.ink.values
        case .statusWorking:
            Self.accentText.values
        case .statusNeedsYou:
            ContrastPalette(
                light: ThemeColor(red: 0x9A, green: 0x4A, blue: 0x00), dark: ThemeColor(red: 0xFF, green: 0xB3, blue: 0x5C),
                lightHighContrast: ThemeColor(red: 0x6E, green: 0x33, blue: 0x00), darkHighContrast: ThemeColor(red: 0xFF, green: 0xD6, blue: 0x9E))
        case .statusIdle:
            ContrastPalette(
                light: ThemeColor(red: 0x6E, green: 0x6E, blue: 0x73), dark: ThemeColor(red: 0x8E, green: 0x8E, blue: 0x93),
                lightHighContrast: ThemeColor(red: 0x48, green: 0x48, blue: 0x4A), darkHighContrast: ThemeColor(red: 0xAE, green: 0xAE, blue: 0xB2))
        case .destructive:
            ContrastPalette(
                light: ThemeColor(red: 0xC7, green: 0x00, blue: 0x14), dark: ThemeColor(red: 0xFF, green: 0x8A, blue: 0x82),
                lightHighContrast: ThemeColor(red: 0x9C, green: 0x00, blue: 0x10), darkHighContrast: ThemeColor(red: 0xFF, green: 0xD3, blue: 0xCF))
        case .usageAmple:
            ContrastPalette(
                light: BrandColor.light, dark: BrandColor.dark,
                lightHighContrast: BrandColor.lightHighContrast, darkHighContrast: BrandColor.darkHighContrast)
        case .usageLow:
            // 深色(含增加對比)用系統橙;淺色系統橙對白底不到 3:1 所以自訂。
            ContrastPalette(
                light: ThemeColor(red: 0x9E, green: 0x6E, blue: 0x40), dark: ThemeColor(red: 0xFF, green: 0x92, blue: 0x30),
                lightHighContrast: ThemeColor(red: 0x7D, green: 0x52, blue: 0x30), darkHighContrast: ThemeColor(red: 0xFF, green: 0xB3, blue: 0x40),
                usesSystemInDark: true)
        case .usageDepleted:
            ContrastPalette(
                light: ThemeColor(red: 0xB0, green: 0x64, blue: 0x5D), dark: ThemeColor(red: 0xC9, green: 0x80, blue: 0x78),
                lightHighContrast: ThemeColor(red: 0x84, green: 0x3D, blue: 0x38), darkHighContrast: ThemeColor(red: 0xEF, green: 0xAE, blue: 0xA7))
        case .badge:
            ContrastPalette(
                light: ThemeColor(red: 0xD7, green: 0x00, blue: 0x15), dark: ThemeColor(red: 0xD7, green: 0x00, blue: 0x15),
                lightHighContrast: ThemeColor(red: 0xA5, green: 0x00, blue: 0x11), darkHighContrast: ThemeColor(red: 0xA5, green: 0x00, blue: 0x11))
        case .disabledFill:
            Self.surfaceField.values
        case .quoteBar:
            ContrastPalette(
                light: ThemeColor(red: 0xC7, green: 0xC7, blue: 0xCC), dark: ThemeColor(red: 0x54, green: 0x54, blue: 0x58),
                lightHighContrast: ThemeColor(red: 0x8E, green: 0x8E, blue: 0x93), darkHighContrast: ThemeColor(red: 0x8E, green: 0x8E, blue: 0x93))
        case .avatar1:
            ContrastPalette(
                light: ThemeColor(red: 0x7A, green: 0x4E, blue: 0x3D), dark: ThemeColor(red: 0x8A, green: 0x5A, blue: 0x47),
                lightHighContrast: ThemeColor(red: 0x5C, green: 0x3A, blue: 0x2D), darkHighContrast: ThemeColor(red: 0x5C, green: 0x3A, blue: 0x2D))
        case .avatar2:
            ContrastPalette(
                light: ThemeColor(red: 0x3A, green: 0x56, blue: 0x87), dark: ThemeColor(red: 0x46, green: 0x65, blue: 0x9A),
                lightHighContrast: ThemeColor(red: 0x2B, green: 0x41, blue: 0x66), darkHighContrast: ThemeColor(red: 0x2B, green: 0x41, blue: 0x66))
        case .avatar3:
            ContrastPalette(
                light: ThemeColor(red: 0x28, green: 0x70, blue: 0x5A), dark: ThemeColor(red: 0x2F, green: 0x7D, blue: 0x64),
                lightHighContrast: BrandColor.lightHighContrast, darkHighContrast: BrandColor.lightHighContrast)
        case .avatar4:
            ContrastPalette(
                light: ThemeColor(red: 0x6B, green: 0x4E, blue: 0x8A), dark: ThemeColor(red: 0x7A, green: 0x5A, blue: 0x9C),
                lightHighContrast: ThemeColor(red: 0x4F, green: 0x39, blue: 0x68), darkHighContrast: ThemeColor(red: 0x4F, green: 0x39, blue: 0x68))
        case .avatar5:
            ContrastPalette(
                light: ThemeColor(red: 0x8A, green: 0x4A, blue: 0x5C), dark: ThemeColor(red: 0x9A, green: 0x54, blue: 0x68),
                lightHighContrast: ThemeColor(red: 0x66, green: 0x37, blue: 0x44), darkHighContrast: ThemeColor(red: 0x66, green: 0x37, blue: 0x44))
        case .avatar6:
            ContrastPalette(
                light: ThemeColor(red: 0x4F, green: 0x5B, blue: 0x66), dark: ThemeColor(red: 0x5D, green: 0x69, blue: 0x75),
                lightHighContrast: ThemeColor(red: 0x3A, green: 0x43, blue: 0x4C), darkHighContrast: ThemeColor(red: 0x3A, green: 0x43, blue: 0x4C))
        }
    }

    /// 這個底色直接放在哪些底上,與要分得出來的最低對比(`PaletteTests`,一般與 elevated 兩個層次都算)。
    /// 系統色的 token(`surface-card`)不列:分層由系統決定。
    var underlays: (tokens: [PaletteToken], minimum: Double) {
        switch self {
        // grouped 清單(頁面底 `page`)的列;白底(sheet、`appSheetList`)的清單列用 `surface-field`。
        case .surfaceList: ([.page], 1.12)
        case .surfaceField: ([.surfaceChat], 1.12)
        case .surfaceSelected: ([.surfaceList], 1.12)
        case .surfaceRaised: ([.surfaceChat], 1.1)
        case .surfaceInset: ([.bubbleAgent], 1.1)
        default: ([], 1)
        }
    }

    /// 深色 sheet(`userInterfaceLevel == .elevated`)裡的四個值;淺色與一般層次相同。
    var elevatedValues: ContrastPalette {
        var result = values
        switch self {
        case .page, .surfaceChat:
            // 系統色 elevated 的約值,給對比測試用。
            result.dark = ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E)
            result.darkHighContrast = ThemeColor(red: 0x24, green: 0x24, blue: 0x26)
        case .surfaceList, .surfaceField, .surfaceRaised:
            // 與深色 sheet 底同值的底色抬高一階。`surface-inset` 只放在 `bubble-agent` 裡,不放在 sheet 底上,維持原值。
            result.dark = ThemeColor(red: 0x26, green: 0x26, blue: 0x28)
            result.darkHighContrast = ThemeColor(red: 0x2E, green: 0x2E, blue: 0x30)
        case .disabledFill:
            return Self.surfaceField.elevatedValues
        case .surfaceSelected:
            // 列底抬高後,選取列改成比列底暗。
            result.dark = ThemeColor(red: 0x19, green: 0x19, blue: 0x1B)
            result.darkHighContrast = ThemeColor(red: 0x19, green: 0x19, blue: 0x1B)
        default:
            break
        }
        return result
    }

    #if canImport(UIKit)
    /// 等義於系統語意色的 token 直接用系統色(深色的 elevated 層次與「增加對比」跟著系統)。
    private var systemColor: UIColor? {
        switch self {
        case .page: .systemGroupedBackground
        case .surfaceChat: .systemBackground
        case .surfaceCard: .secondarySystemGroupedBackground
        case .separator: .separator
        case .ink: .label
        default: nil
        }
    }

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
    static let pushIconHex = BrandColor.lightHex
}
