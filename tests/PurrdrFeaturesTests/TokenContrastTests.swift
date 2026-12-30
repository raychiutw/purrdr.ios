import PurrdrCore
@testable import PurrdrDesign
import Testing

/// 色票的對比與分得出來(#1595):對表格(`Token.spec`)的**每一個** token 驗規則,不比對色碼,
/// 所以改色值只有違反規則才會紅。門檻:字 ≥ 4.5:1(增加對比 ≥ 7:1)、圖示與狀態點 ≥ 3:1,
/// 白字底以白字算;四種外觀 × 一般與 elevated。
@Suite("色票規則")
struct TokenContrastTests {
    enum Appearance: CaseIterable {
        case light, dark, lightHighContrast, darkHighContrast
        var isHighContrast: Bool { self == .lightHighContrast || self == .darkHighContrast }
        var isDark: Bool { self == .dark || self == .darkHighContrast }
        func value(of shade: Shade) -> RGB {
            switch self {
            case .light: shade.light
            case .dark: shade.dark
            case .lightHighContrast: shade.lightHighContrast
            case .darkHighContrast: shade.darkHighContrast
            }
        }
    }

    /// (外觀, 是否 elevated):深色 sheet 是 elevated 層次。
    static let levels = Appearance.allCases.flatMap { [($0, false), ($0, true)] }

    static func color(_ token: Token, _ appearance: Appearance, elevated: Bool) -> ThemeColor {
        ThemeColor(appearance.value(of: elevated ? token.elevatedShade : token.shade))
    }

    /// 明確列出、不到門檻的組合,每個底色記下目前的實測值(取兩位小數、無條件捨去)當下限:
    /// 低於下限是變差、達到門檻是修好(例外過期),兩邊都紅。
    struct Exception {
        var token: Token
        var appearances: [Appearance]
        var floors: [Token: Double]
        var reason: String
        /// 只有部分層次不到門檻時縮小範圍(預設一般與 elevated 都是)。
        var elevated = [false, true]
    }

    static let exceptions: [Exception] = [
        Exception(token: .usageAmple, appearances: [.light], floors: [.surfaceChat: 2.49, .surfaceCard: 2.49, .surfaceRaised: 2.23],
                  reason: "使用者 2026-12-17 對 App 綠的決定(#1416):用量環「充足」沿用 App 綠(百分比另有文字)"),
        Exception(token: .tabSelected, appearances: [.light], floors: [.surfaceChat: 2.49, .page: 2.23],
                  reason: "使用者 2026-12-23 決定分頁列維持 App 綠:選取態另有系統的膠囊底,不只靠顏色"),
    ]

    /// 用量環的軌道(半透明、疊在底上)另有自己的下限:#1416 的知情取捨,淺色「充足」。
    static let trackExceptions: [Exception] = [
        Exception(token: .usageAmple, appearances: [.light], floors: [.surfaceChat: 2.17, .surfaceCard: 2.17, .surfaceRaised: 1.95],
                  reason: "使用者 2026-12-17 對 App 綠的決定(#1416)"),
    ]

    static func floor(
        _ list: [Exception], _ token: Token, _ background: Token, _ appearance: Appearance, elevated: Bool
    ) -> Double? {
        list.first {
            $0.token == token && $0.appearances.contains(appearance) && $0.elevated.contains(elevated) && $0.floors[background] != nil
        }?.floors[background]
    }

    static func expect(_ ratio: Double, minimum: Double, floor: Double?, _ label: String) {
        if let floor {
            #expect(ratio >= floor, "例外變差:\(label) 從 \(floor) 掉到 \(ratio)")
            #expect(ratio < minimum, "例外已過期:\(label) 是 \(ratio),拿掉這一項")
        } else {
            #expect(ratio >= minimum, "\(label) 只有 \(ratio)")
        }
    }

    @Test("字與圖示都標了出現在哪些底上,否則對比永遠不會被算到")
    func foregroundsDeclareBackgrounds() {
        let missing = Token.allCases.filter { [.text, .graphic].contains($0.spec.role) && $0.spec.on.isEmpty }
        #expect(missing.isEmpty, "\(missing.map(\.rawValue))")
    }

    @Test("半透明的底要標它疊在哪些不透明底上,否則對比會拿沒疊色的值算")
    func translucentBackgroundsDeclareUnderlays() {
        for token in Set(Token.allCases.flatMap(\.spec.on)) where token.opacity != .opaque {
            #expect(!token.spec.over.isEmpty, "\(token.rawValue)")
            #expect(token.spec.over.allSatisfy { $0.opacity == .opaque }, "\(token.rawValue) 的底下要是不透明色")
        }
    }

    /// 桌面版 macOS 27 樣式的三個用途(#1711):字疊在兩種半透明底上,由下面的「對比」驗實際疊出來的顏色。
    @Test("桌面版的文字與底色成對", arguments: [
        ("ink", "capsule-wash"), ("ink-placeholder", "capsule-wash"), ("destructive", "destructive-wash"),
    ])
    func desktopPairs(ink: String, wash: String) throws {
        let ink = try #require(Token(rawValue: ink))
        let wash = try #require(Token(rawValue: wash))
        #expect(ink.spec.on.contains(wash))
        #expect(wash.opacity.light < 1 && wash.opacity.dark < 1, "淺色與深色是半透明底")
    }

    /// 差異的整行底色(#1730,電腦版用):半透明,疊在聊天底上;字的對比由下面的「對比」驗。
    @Test("差異行底色:四種外觀都是半透明,主要與次要文字都標在上面,用途寫明搭配 + −", arguments: [
        ("diff-added", "+"), ("diff-removed", "−"),
    ])
    func diffLines(name: String, sign: String) throws {
        let token = try #require(Token(rawValue: name))
        #expect(token.spec.role == .surface)
        for appearance in Appearance.allCases { #expect(appearance.value(of: token.opacity) < 1, "\(appearance)") }
        #expect(token.spec.over == [.surfaceChat])
        #expect(Token.ink.spec.on.contains(token) && Token.inkSecondary.spec.on.contains(token))
        #expect(token.spec.usage.contains(sign) && token.spec.usage.contains("文字"))
    }

    /// 票上的參考值:淺色與深色的顏色與不透明度。
    @Test("差異行底色用參考值", arguments: [
        ("diff-added", [52, 150, 110], 0.15, [52, 150, 110], 0.26), ("diff-removed", [215, 0, 21], 0.09, [255, 90, 80], 0.20),
    ])
    func diffLineValues(name: String, light: [Int], lightAlpha: Double, dark: [Int], darkAlpha: Double) throws {
        let token = try #require(Token(rawValue: name))
        func parts(_ value: RGB) -> [Int] { [Int(value.red), Int(value.green), Int(value.blue)] }
        #expect(parts(token.shade.light) == light && token.opacity.light == lightAlpha)
        #expect(parts(token.shade.dark) == dark && token.opacity.dark == darkAlpha)
    }

    @Test("例外的底色要是該 token 標註的底色,否則例外永遠不會被算到")
    func exceptionsNameDeclaredBackgrounds() {
        for exception in Self.exceptions + Self.trackExceptions {
            for background in exception.floors.keys {
                #expect(exception.token.spec.on.contains(background), "\(exception.token.rawValue) 的底色沒有 \(background.rawValue)")
            }
        }
    }

    @Test("對比", arguments: Token.allCases)
    func contrast(token: Token) {
        let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)
        switch token.spec.role {
        case .surface, .decorative:
            break
        case .whiteTextFill:
            for (appearance, elevated) in Self.levels {
                let ratio = white.contrastRatio(with: Self.color(token, appearance, elevated: elevated))
                #expect(ratio >= (appearance.isHighContrast ? 7 : 4.5), "\(token.rawValue) 白字 \(appearance) 只有 \(ratio)")
            }
        case .text, .graphic:
            for background in token.spec.on {
                for (appearance, elevated) in Self.levels {
                    for (underlay, under) in Self.painted(background, appearance, elevated: elevated) {
                        // 半透明的前景(系統的次要文字)先疊在底上再算。
                        let over = Self.composite(
                            Self.color(token, appearance, elevated: elevated), over: under, alpha: appearance.value(of: token.opacity))
                        let ratio = over.contrastRatio(with: under)
                        let minimum = token.spec.role == .graphic ? 3.0 : appearance.isHighContrast ? 7.0 : 4.5
                        let label = "\(token.rawValue) 對 \(background.rawValue)\(underlay) \(appearance) elevated=\(elevated)"
                        Self.expect(ratio, minimum: minimum, floor: Self.floor(Self.exceptions, token, background, appearance, elevated: elevated), label)
                    }
                }
            }
        }
    }

    /// 底實際畫出來的顏色:半透明的底要疊在它標的每一個底下色(`over`)上。
    static func painted(_ background: Token, _ appearance: Appearance, elevated: Bool) -> [(underlay: String, color: ThemeColor)] {
        let top = color(background, appearance, elevated: elevated)
        guard !background.spec.over.isEmpty else { return [("", top)] }
        return background.spec.over.map { under in
            (" 疊在 \(under.rawValue)", composite(
                top, over: color(under, appearance, elevated: elevated), alpha: appearance.value(of: background.opacity)))
        }
    }

    @Test("底色對它放在上面的底分得出來", arguments: Token.allCases)
    func surfaceStandsOut(token: Token) {
        guard let standsOut = token.spec.standsOut else { return }
        for underlay in standsOut.from {
            for (appearance, elevated) in Self.levels {
                let ratio = Self.color(token, appearance, elevated: elevated)
                    .contrastRatio(with: Self.color(underlay, appearance, elevated: elevated))
                #expect(ratio >= standsOut.minimum, "\(token.rawValue) 在 \(underlay.rawValue) 上 \(appearance) elevated=\(elevated) 只有 \(ratio)")
            }
        }
    }

    static func composite(_ top: ThemeColor, over bottom: ThemeColor, alpha: Double) -> ThemeColor {
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) * alpha + Double(b) * (1 - alpha)).rounded()) }
        return ThemeColor(red: mix(top.red, bottom.red), green: mix(top.green, bottom.green), blue: mix(top.blue, bottom.blue))
    }

    /// 用量環的軌道是半透明的系統色,疊在實際底上算。
    @Test("用量環三級對疊出來的軌道 ≥ 3:1", arguments: [Token.usageAmple, .usageLow, .usageDepleted])
    func usageOnTrack(token: Token) {
        let opacity = Token.usageTrack.opacity
        #expect(opacity != .opaque, "軌道是半透明的")
        #expect(Set(token.spec.on) == Set(Token.usageTrack.spec.on))
        for background in token.spec.on {
            for (appearance, elevated) in Self.levels {
                let track = Self.composite(
                    Self.color(.usageTrack, appearance, elevated: elevated),
                    over: Self.color(background, appearance, elevated: elevated), alpha: appearance.value(of: opacity))
                Self.expect(
                    Self.color(token, appearance, elevated: elevated).contrastRatio(with: track), minimum: 3,
                    floor: Self.floor(Self.trackExceptions, token, background, appearance, elevated: elevated),
                    "\(token.rawValue) 對 \(background.rawValue) 上的軌道 \(appearance) elevated=\(elevated)")
            }
        }
    }
}

private extension TokenContrastTests.Appearance {
    func value(of opacity: Opacity) -> Double {
        switch self {
        case .light: opacity.light
        case .dark: opacity.dark
        case .lightHighContrast: opacity.lightHighContrast
        case .darkHighContrast: opacity.darkHighContrast
        }
    }
}
