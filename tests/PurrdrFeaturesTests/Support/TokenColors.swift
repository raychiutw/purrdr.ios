import PurrdrCore
@testable import PurrdrDesign

/// 表格的 `RGB` 轉成算對比用的 `ThemeColor`。
extension ThemeColor {
    init(_ color: RGB) {
        self.init(red: color.red, green: color.green, blue: color.blue)
    }
}

/// 一個 token 在四種外觀的表格值,給對比測試用(畫面的顏色不從這裡組)。
struct TokenValues: Sendable {
    var light: ThemeColor
    var dark: ThemeColor
    var lightHighContrast: ThemeColor
    var darkHighContrast: ThemeColor
    /// 深色外觀(含增加對比)用系統色而不是自訂色(#649 的系統橙):`dark`／`darkHighContrast` 是約值。
    var systemInDark: SystemColor? = nil

    var usesSystemInDark: Bool { systemInDark != nil }

    func value(isDark: Bool, highContrast: Bool) -> ThemeColor {
        switch (isDark, highContrast) {
        case (false, false): light
        case (true, false): dark
        case (false, true): lightHighContrast
        case (true, true): darkHighContrast
        }
    }
}

extension TokenValues {
    init(_ shade: Shade, systemInDark: SystemColor?) {
        self.init(
            light: ThemeColor(shade.light), dark: ThemeColor(shade.dark),
            lightHighContrast: ThemeColor(shade.lightHighContrast), darkHighContrast: ThemeColor(shade.darkHighContrast),
            systemInDark: systemInDark)
    }
}

extension Token {
    /// 語法色以外的色票。
    static var paletteCases: [Token] { allCases.filter { !$0.rawValue.hasPrefix("syntax-") } }

    var role: ColorRole { spec.role }
    var backgrounds: [Token] { spec.on }
    var values: TokenValues { TokenValues(shade, systemInDark: systemInDarkColor) }
    var elevatedValues: TokenValues { TokenValues(elevatedShade, systemInDark: systemInDarkColor) }
    var underlays: (tokens: [Token], minimum: Double) { (spec.standsOut?.from ?? [], spec.standsOut?.minimum ?? 1) }
}
