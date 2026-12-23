/// 一個 token 的全部資料。
struct TokenSpec: Sendable {
    enum Source: Sendable {
        /// 表格裡的四個值。
        case fixed(Shade)
        /// 系統語意色(深色的 elevated 與「增加對比」跟著系統);`approximation` 是它的約值,給對比測試與設計資料匯出用
        /// (半透明的系統色再給 `opacity`)。列按下時的底色也用約值(`TransitionColor.tableValuesOnly`)。
        case system(SystemColor, approximation: Shade, opacity: Opacity = .opaque)
        /// 淺色用表格的值,深色(含增加對比)用系統色;深色的值是約值(系統色半透明時再給 `opacity`)。
        case systemInDark(SystemColor, Shade, opacity: Opacity = .opaque)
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

/// 測試用的替換點:把某個 token 換成假值,驗證每個呼叫端解析出的顏色跟著變(改表格不會被默默忽略)。正式程式不設值。
enum TokenOverride {
    @TaskLocal static var specs: [Token: TokenSpec] = [:]
}

extension Token {
    /// 這個 token 的資料:表格(`tableSpec`),測試可經 `TokenOverride` 替換。
    var spec: TokenSpec { TokenOverride.specs[self] ?? tableSpec }

    /// 表格值(系統色是約值)。
    var shade: Shade {
        switch spec.source {
        case .fixed(let shade), .systemInDark(_, let shade, _): shade
        case .system(_, let approximation, _): approximation
        case .alias(let target): target.shade
        }
    }

    /// 深色 sheet 裡的值。
    var elevatedShade: Shade {
        if let elevated = spec.elevated {
            var result = shade
            result.dark = elevated.dark
            result.darkHighContrast = elevated.darkHighContrast
            return result
        }
        if case .alias(let target) = spec.source { return target.elevatedShade }
        return shade
    }

    /// 半透明色的不透明度(四種外觀);其餘是不透明。
    var opacity: Opacity {
        switch spec.source {
        case .system(_, _, let opacity), .systemInDark(_, _, let opacity): opacity
        case .alias(let target): target.opacity
        case .fixed: .opaque
        }
    }
}
