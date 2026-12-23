/// 一個 token 的全部資料。
struct TokenSpec: Sendable {
    enum Source: Sendable {
        /// 表格裡的四個值。
        case fixed(Shade)
        /// 系統語意色(深色的 elevated 與「增加對比」跟著系統);`approximation` 是它的約值,只給對比測試用,
        /// `nil` 是沒有約值。
        case system(SystemColor, approximation: Shade?)
        /// 淺色用表格的值,深色(含增加對比)用系統色;深色的值是約值。
        case systemInDark(SystemColor, Shade)
        /// 沿用另一個 token 的值與 elevated(不含它的系統色)。
        case alias(Token)
    }

    /// 這個底色要在哪些底上分得出來,與最低對比。
    struct StandsOut: Sendable {
        var from: [Token]
        var minimum: Double
    }

    /// 深色 sheet(`userInterfaceLevel == .elevated`)裡不同的兩個值;淺色與一般層次相同。
    struct Elevated: Sendable {
        var dark: RGB
        var darkHighContrast: RGB
    }

    var source: Source
    var role: ColorRole
    /// 這個前景出現在哪些底上。
    var on: [Token] = []
    var standsOut: StandsOut? = nil
    var elevated: Elevated? = nil
    var usage: String
}

extension Token {
    /// 表格值(系統色是約值);沒有約值的系統色是 `nil`。
    var shade: Shade? {
        switch spec.source {
        case .fixed(let shade), .systemInDark(_, let shade): shade
        case .system(_, let approximation): approximation
        case .alias(let target): target.shade
        }
    }

    /// 深色 sheet 裡的值。
    var elevatedShade: Shade? {
        if let elevated = spec.elevated {
            var result = shade
            result?.dark = elevated.dark
            result?.darkHighContrast = elevated.darkHighContrast
            return result
        }
        if case .alias(let target) = spec.source { return target.elevatedShade }
        return shade
    }
}
