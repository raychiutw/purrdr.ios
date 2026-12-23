import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import PurrdrNotificationContent
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 一個自訂顏色的四個值(DESIGN.md:light／dark／各自 high contrast)。
struct ContrastPalette: Sendable {
    var light: ThemeColor
    var dark: ThemeColor
    var lightHighContrast: ThemeColor
    var darkHighContrast: ThemeColor
    /// 深色外觀(含增加對比)用系統色而不是自訂色(#649 的系統橙):`dark`／`darkHighContrast` 記的是約值,給對比測試用。
    var systemInDark: SystemColor? = nil

    var usesSystemInDark: Bool { systemInDark != nil }

    /// 依外觀與「增加對比」取值的顏色。
    #if canImport(UIKit)
    /// 同 `color` 的 UIKit 版(給 UIKit appearance 用)。
    var uiColor: UIColor {
        UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if let systemInDark, traits.userInterfaceStyle == .dark { return systemInDark.uiColor.resolvedColor(with: traits) }
            return switch (traits.userInterfaceStyle == .dark, high) {
            case (false, false): UIColor(light)
            case (true, false): UIColor(dark)
            case (false, true): UIColor(lightHighContrast)
            case (true, true): UIColor(darkHighContrast)
            }
        }
    }
    #endif

    var color: Color {
        #if canImport(UIKit)
        Color(uiColor: uiColor)
        #else
        Color(light)
        #endif
    }
}

/// 只在淺色外觀使用的自訂色(深色交給系統色):一般與增加對比兩個值。
struct LightColorPair: Sendable {
    var normal: ThemeColor
    var highContrast: ThemeColor
}

/// 承載文字的系統色對比不足時的替代色(#35)。
enum AccessibleColors {
    /// 承載資訊的次要文字(副標、時間、說明、預覽、參數提示等;#67、#646)。
    /// 深色(含增加對比)用系統 `secondaryLabel`(對純黑 6.4:1、對 elevated 的 `#3A3A3C` 4.6:1,已達 4.5:1);
    /// 淺色系統 `secondaryLabel` 在白底只有 3.4:1、在 grouped 背景 #F2F2F7 3.3:1,所以淺色維持自訂灰。
    /// `.tertiary` 更淡(約 2:1);純裝飾(圖示、分隔線、底色)仍可用系統階層色。
    static let secondaryTextLight: LightColorPair = {
        let values = ContrastPalette(named: "secondary-text")
        return LightColorPair(normal: values.light, highContrast: values.lightHighContrast)
    }()

    /// 系統主色(`AccentColor`)的深淺各一值與增加對比值:由品牌綠推出,與 Asset Catalog 同值(`BrandColorUsageTests`)。
    /// 一般外觀文字 ≥ 4.5:1、增加對比 ≥ 7:1(對實際表面,`AccessibleColorsTests`)。
    static let accent = ContrastPalette(named: "accent-tint")

    /// 綠色填色上的字與符號:色票的 `on-accent`(#1557:淺色黑、深色白;增加對比的底色深淺反過來,字色跟著反)。
    static let onAccent = PaletteToken.onAccent.values
}

extension AccessibleColors {
    /// 紅字按鈕(刪除、重設、強制結束;#379、#646):系統紅 #FF453A 在深色的 #2C2C2E 以上只有約 4.1:1,
    /// 所以文字改用這組(圖示、填色與分隔等非文字仍用系統紅)。對實際出現的系統背景
    /// (淺色 #FFFFFF／#F2F2F7／#EBEBF0、深色 base 與 elevated 含增加對比至 #444446):一般值對一般外觀會出現的背景(最亮到 #3A3A3C)≥ 4.5:1
    /// (對只在增加對比才出現的 #444446 只有 4.3:1,那裡改用高對比值 7.2:1),增加對比 ≥ 7:1(`AccessibleColorsTests`)。
    static let destructiveText = ContrastPalette(named: "destructive-text")
}

extension ShapeStyle where Self == Color {
    /// 紅字按鈕的文字顏色(`AccessibleColors.destructiveText`)。
    static var destructiveText: Color { AccessibleColors.destructiveText.color }

    /// 承載資訊的次要文字顏色(取代系統 `.secondary`／`.tertiary` 文字)。圖示、分隔線、底色等純裝飾仍用系統階層色。
    static var secondaryText: Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark { return SystemColor.secondaryLabel.uiColor.resolvedColor(with: traits) }
            let pair = AccessibleColors.secondaryTextLight
            return UIColor(traits.accessibilityContrast == .high ? pair.highContrast : pair.normal)
        })
        #else
        Color(AccessibleColors.secondaryTextLight.normal)
        #endif
    }

    /// 主色(`AccentColor`)底上的字與符號。
    static var onAccent: Color { AccessibleColors.onAccent.color }
}

// MARK: - 舊寫法:還沒改完的畫面在用,改完就刪

extension Color {
    /// **圖示**的固定品牌綠(#1376):色票表格的 `brand-solid`,淺色與深色模式都用它、不隨外觀變。
    /// 不是 AccentColor。綠底填色不用它,用色票的 `accent`／`on-accent`(#1557)。
    static var brandSolid: Color { Color(ContrastPalette(named: "brand-solid").light) }
}

extension ShapeStyle where Self == Color {
    /// 承載字的綠底填色:色票 `accent`(#1557)。
    static var prominentFill: Color { .palette(.accent) }

    /// `prominentFill` 上的字與符號:色票 `on-accent`。
    static var onProminentFill: Color { .palette(.onAccent) }
}

/// 淡主色底:主色加不透明度,上面的字與符號用 `.tint`。
struct SoftAccentFillStyle: ShapeStyle {
    /// 固定不透明度;`nil` 是淺色 12%、深色 16%(主機圖示的圓形底)。
    var opacity: Double?

    func resolve(in environment: EnvironmentValues) -> Color {
        AccentTintStyle().resolve(in: environment).opacity(opacity ?? (environment.colorScheme == .dark ? 0.16 : 0.12))
    }
}

extension ShapeStyle where Self == SoftAccentFillStyle {
    /// 淡主色底(主機圖示的圓形底,不承載字)。
    static var softAccentFill: SoftAccentFillStyle { SoftAccentFillStyle() }

    /// 指定不透明度的淡主色底;承載字時不透明度要有對比測試。
    static func softAccentFill(opacity: Double) -> SoftAccentFillStyle { SoftAccentFillStyle(opacity: opacity) }
}

/// 文字按鈕的 label,觸控目標至少 44×44 pt(HIG 20.2)。
///
/// `frame(minHeight: 44)` 要放在 label 裡面:放在 `Button` 外面只撐大排版，可點範圍與 accessibility frame
/// 仍然只有文字大小(#35 的 accessibility audit 抓到的 hit region 問題)。
struct HitTarget: View {
    let title: Text

    init(_ title: LocalizedStringKey) {
        self.title = Text(title)
    }

    var body: some View {
        title
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
    }
}

/// Agent 種類頭像(#103、#1558):底色取色票 `avatar-1…6`(分配在 `AgentAvatarStyle`)與白色字母。
struct AgentKindAvatarStyle {
    var letter: String
    var fill: WhiteTextFill

    var token: PaletteToken { fill.token }
    var palette: ContrastPalette { token.values }

    static let terminalFill = WhiteTextFill.avatar6
    static var terminalToken: PaletteToken { terminalFill.token }
    static var terminalPalette: ContrastPalette { terminalToken.values }

    init(kind: AgentID) {
        let presentation = AgentCatalog.profile(for: kind).presentation
        let avatar = presentation.avatar
        // 沒有專屬字母的種類：顯示名首字母。
        letter = AgentAvatarStyle.resolveLetter(avatar.letter, displayName: presentation.displayName)
        fill = .avatar(slot: avatar.paletteSlot)
    }
}

extension AccessibleColors {
    /// 低飽和用量色(#389、DESIGN.md「低飽和用量色」):用量條、圓環與 context 圓環依已用比例分三級(70% 起偏高、85% 起將用完)。
    /// 顏色只上圖形,數字另寫、到門檻加三角形,不只靠顏色。非文字圖形對軌道 ≥ 3:1(`PlanUsageColorsTests`),高對比 ≥ 4.5:1。
    static func planUsage(_ level: PlanUsageLevel) -> ContrastPalette {
        switch level {
        case .ample: planUsageAmple
        case .low: planUsageLow
        case .depleted: planUsageDepleted
        }
    }

    /// 三級的值在色票(`usage-ample`／`usage-low`／`usage-depleted`,#1560)。
    static let planUsageAmple = PaletteToken.usageAmple.values

    /// 用量條與用量環的軌道:系統 `tertiarySystemFill`(rgba 118,118,128,淺色 α.12、深色 α.24),不手刻顏色(#646)。
    static var usageTrack: Color {
        #if canImport(UIKit)
        Color(uiColor: TransitionPalette.color("usage-track").system?.uiColor ?? .tertiarySystemFill)
        #else
        Color.gray.opacity(0.2)
        #endif
    }

    static let planUsageLow = PaletteToken.usageLow.values

    static let planUsageDepleted = PaletteToken.usageDepleted.values
}

extension AccessibleColors {
    /// 數據用量長條圖的 Wi-Fi 色(使用者 2026-12-18 決定,取代 #649 的「主色同色相另一階」衍生綠):
    /// 淺色用原來的深綠 (色票表格的 `data-usage-wifi`;全 app 唯一保留的非主色綠,具名圖表色);深色與增加對比取主色的深色與高對比值
    /// (深綠在深色卡片 `#2C2C2E` 上只有約 2.6:1,不到圖形的 3:1)。行動網路是系統綠(`Color.dataUsageCellular`)。
    static let dataUsageWifi = ContrastPalette(named: "data-usage-wifi")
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
        self.init(design.shade, systemInDark: design.systemInDark, name: name)
    }

    init(_ shade: TransitionShade?, systemInDark: SystemColor?, name: String) {
        guard let shade else { preconditionFailure("\(name) 是系統色,沒有色值") }
        self.init(
            light: ThemeColor(shade.light), dark: ThemeColor(shade.dark),
            lightHighContrast: ThemeColor(shade.lightHighContrast), darkHighContrast: ThemeColor(shade.darkHighContrast),
            systemInDark: systemInDark)
    }
}

#if canImport(UIKit)
extension SystemColor {
    var uiColor: UIColor {
        switch self {
        case .systemGroupedBackground: .systemGroupedBackground
        case .systemBackground: .systemBackground
        case .secondarySystemGroupedBackground: .secondarySystemGroupedBackground
        case .separator: .separator
        case .label: .label
        case .secondaryLabel: .secondaryLabel
        case .orange: .systemOrange
        // 系統綠只寫在流量圖的檔案(`GreenUsageTests` 的例外)。
        case .green: .dataUsageCellularSystem
        case .tertiaryFill: .tertiarySystemFill
        }
    }
}
#endif
