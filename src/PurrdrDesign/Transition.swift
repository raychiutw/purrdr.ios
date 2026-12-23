// MARK: - 暫時出口(#1594),#1597 移除
//
// `Token`、`TokenSpec` 與色值是 internal;舊介面(Features 的 `PaletteToken`、`ContrastPalette` 等,與小工具的頭像)
// 還沒改完之前,經這裡依**名稱**拿值。只有轉接檔可以呼叫(`DesignBoundaryTests`)。
// `ColorRole`、`SystemColor` 是一般型別,不在移除之列。

/// 一個顏色的用途,決定對比門檻。
public enum ColorRole: Sendable {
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

/// 表格用到的系統語意色。
public enum SystemColor: Sendable {
    case systemGroupedBackground, systemBackground, secondarySystemGroupedBackground, separator, label, secondaryLabel
    case orange, tertiaryFill, systemGray, systemGray2, systemGray3, systemGray4, tertiarySystemGroupedBackground
}

public struct TransitionRGB: Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    init(_ color: RGB) {
        (red, green, blue) = (color.red, color.green, color.blue)
    }
}

public struct TransitionShade: Hashable, Sendable {
    public let light: TransitionRGB
    public let dark: TransitionRGB
    public let lightHighContrast: TransitionRGB
    public let darkHighContrast: TransitionRGB

    init(_ shade: Shade) {
        light = TransitionRGB(shade.light)
        dark = TransitionRGB(shade.dark)
        lightHighContrast = TransitionRGB(shade.lightHighContrast)
        darkHighContrast = TransitionRGB(shade.darkHighContrast)
    }
}

public struct TransitionColor: Sendable {
    public let name: String
    public let role: ColorRole
    public let backgrounds: [String]
    public let standsOutFrom: [String]
    public let standsOutMinimum: Double
    /// 表格值(系統色是約值)。
    public let shade: TransitionShade?
    public let elevated: TransitionShade?
    /// 一律用這個系統色。
    public let system: SystemColor?
    /// 深色外觀用這個系統色。
    public let systemInDark: SystemColor?
    /// 表格另疊的不透明度(系統色本身的半透明不在此)。
    let fade: Opacity
}

public enum TransitionPalette {
    /// `name` 是 `Token` 的 raw value;打錯名稱是程式錯誤。
    public static func color(_ name: String) -> TransitionColor {
        guard let token = Token(rawValue: name) else { preconditionFailure("沒有這個顏色:\(name)") }
        return TransitionColor(token)
    }
}

extension TransitionColor {
    /// 目標內部直接用 `Token`,不經名稱。
    init(_ token: Token) {
        let spec = token.spec
        var system: SystemColor?
        var systemInDark: SystemColor?
        var fade = Opacity.opaque
        switch spec.source {
        case .system(let color, _, _, _): system = color
        case .systemInDark(let color, _, _, _): systemInDark = color
        case .fixed(_, _, let opacity): fade = opacity
        case .alias(let target): fade = TransitionColor(target).fade
        case .faded(let target, let opacity):
            let base = TransitionColor(target)
            (system, systemInDark, fade) = (base.system, base.systemInDark, opacity)
        }
        self.init(
            name: token.rawValue, role: spec.role, backgrounds: spec.on.map(\.rawValue),
            standsOutFrom: spec.standsOut?.from.map(\.rawValue) ?? [], standsOutMinimum: spec.standsOut?.minimum ?? 1,
            shade: TransitionShade(token.shade), elevated: TransitionShade(token.elevatedShade),
            system: system, systemInDark: systemInDark, fade: fade)
    }
}
