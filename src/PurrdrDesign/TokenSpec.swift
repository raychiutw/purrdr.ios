/// 一個 token 的全部資料。
struct TokenSpec: Sendable {
    enum Source: Sendable {
        /// 表格裡的四個值;深色 sheet 裡不同的值給 `elevated`。
        case fixed(Shade, elevated: Elevated? = nil, opacity: Opacity = .opaque)
        /// 系統語意色(深色的 elevated 與「增加對比」跟著系統);`approximation` 是它的約值,給對比測試與設計資料匯出用
        /// (半透明的系統色再給 `opacity`)。`elevated` 是深色 sheet 裡的約值,**必填**:系統底色在 sheet 裡會抬高,
        /// 漏給會拿一般值算對比而假過。列按下時的底色由系統色即時合成,不用約值。
        case system(SystemColor, approximation: Shade, elevated: Elevated, opacity: Opacity = .opaque)
        /// 淺色用表格的值,深色(含增加對比)用系統色;深色的值是約值,`elevated` 同樣必填。
        case systemInDark(SystemColor, Shade, elevated: Elevated, opacity: Opacity = .opaque)
        /// 沿用另一個 token 的值與 elevated(不含它的系統色)。
        case alias(Token)
        /// 另一個 token 的顏色(含它的系統色)疊上不透明度。
        case faded(Token, Opacity)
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
    /// 半透明的底色疊在哪些不透明底上;底下的字要拿實際疊出來的顏色算對比。
    var over: [Token] = []
    var standsOut: StandsOut? = nil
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
        case .fixed(let shade, _, _), .systemInDark(_, let shade, _, _): shade
        case .system(_, let approximation, _, _): approximation
        case .alias(let target), .faded(let target, _): target.shade
        }
    }

    /// 深色 sheet 裡的值。
    var elevatedShade: Shade {
        let elevated: TokenSpec.Elevated
        switch spec.source {
        case .fixed(_, let value, _):
            guard let value else { return shade }
            elevated = value
        case .system(_, _, let value, _), .systemInDark(_, _, let value, _): elevated = value
        case .alias(let target), .faded(let target, _): return target.elevatedShade
        }
        var result = shade
        result.dark = elevated.dark
        result.darkHighContrast = elevated.darkHighContrast
        return result
    }

    /// 半透明色的不透明度(四種外觀);其餘是不透明。
    var opacity: Opacity {
        switch spec.source {
        case .system(_, _, _, let opacity), .systemInDark(_, _, _, let opacity): opacity
        case .alias(let target): target.opacity
        case .faded(_, let opacity), .fixed(_, _, let opacity): opacity
        }
    }
}

extension Token {
    /// 一律用的系統色(別名不帶)。
    var systemColor: SystemColor? {
        switch spec.source {
        case .system(let color, _, _, _): color
        case .faded(let target, _): target.systemColor
        case .fixed, .systemInDark, .alias: nil
        }
    }

    /// 深色外觀才用的系統色(別名不帶)。
    var systemInDarkColor: SystemColor? {
        switch spec.source {
        case .systemInDark(let color, _, _, _): color
        case .faded(let target, _): target.systemInDarkColor
        case .fixed, .system, .alias: nil
        }
    }

    /// 解析時另疊的不透明度:系統色本身的半透明由系統決定,不再疊表格的約值。
    var fade: Opacity {
        switch spec.source {
        case .system, .systemInDark: .opaque
        case .fixed(_, _, let opacity), .faded(_, let opacity): opacity
        case .alias(let target): target.fade
        }
    }
}
