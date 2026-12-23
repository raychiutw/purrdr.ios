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

    /// 明確列出、不到門檻的組合;每一項都必須真的不到(過期就紅)。
    struct Exception {
        var token: Token
        var backgrounds: [Token]
        var appearances: [Appearance]
        var reason: String

        func covers(_ token: Token, _ background: Token, _ appearance: Appearance) -> Bool {
            self.token == token && backgrounds.contains(background) && appearances.contains(appearance)
        }
    }

    static let exceptions: [Exception] = [
        Exception(token: .onAccent, backgrounds: [.accent], appearances: [.dark],
                  reason: "使用者 2026-12-21 知情決定:深色白字對 App 綠約 2.5:1"),
        Exception(token: .onBubbleUser, backgrounds: [.bubbleUser], appearances: [.dark],
                  reason: "使用者 2026-12-21 知情決定:深色白字對 App 綠約 2.5:1"),
        Exception(token: .usageAmple, backgrounds: [.surfaceChat, .surfaceCard, .surfaceRaised], appearances: [.light],
                  reason: "使用者 2026-12-17 對 App 綠的決定(#1416):用量環「充足」沿用 App 綠(百分比另有文字)"),
        Exception(token: .accentTint, backgrounds: [.page, .surfaceChat, .surfaceCard, .surfaceList, .surfaceRaised], appearances: [.light],
                  reason: "使用者 2026-12-17 知情決定(#1416):系統主色淺色沿用 App 綠"),
        Exception(token: .brandSolid, backgrounds: [.surfaceCard, .surfaceRaised], appearances: [.light, .lightHighContrast],
                  reason: "使用者 2026-12-16 決定:固定品牌綠的圖示不受對比要求約束"),
        // 以下是 #1595 補上底色後才算得出來的現況不足,尚未經使用者決定;本票不改色。
        Exception(token: .dataUsageCellular, backgrounds: [.page, .surfaceCard], appearances: [.light],
                  reason: "2026-12-23 發現:系統綠(使用者 2026-12-18 指定)淺色約 2.0～2.2:1,低於圖形 3:1"),
    ]

    static func excepted(_ token: Token, _ background: Token, _ appearance: Appearance) -> Bool {
        exceptions.contains { $0.covers(token, background, appearance) }
    }

    @Test("字與圖示都標了出現在哪些底上,否則對比永遠不會被算到")
    func foregroundsDeclareBackgrounds() {
        let missing = Token.allCases.filter { [.text, .graphic].contains($0.spec.role) && $0.spec.on.isEmpty }
        #expect(missing.isEmpty, "\(missing.map(\.rawValue))")
    }

    @Test("例外的底色要是該 token 標註的底色,否則例外永遠不會被算到")
    func exceptionsNameDeclaredBackgrounds() {
        for exception in Self.exceptions {
            for background in exception.backgrounds {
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
                    let ratio = Self.color(token, appearance, elevated: elevated)
                        .contrastRatio(with: Self.color(background, appearance, elevated: elevated))
                    let minimum = token.spec.role == .graphic ? 3.0 : appearance.isHighContrast ? 7.0 : 4.5
                    let label = "\(token.rawValue) 對 \(background.rawValue) \(appearance) elevated=\(elevated)"
                    if Self.excepted(token, background, appearance) {
                        #expect(ratio < minimum, "例外已過期:\(label) 是 \(ratio)")
                    } else {
                        #expect(ratio >= minimum, "\(label) 只有 \(ratio)")
                    }
                }
            }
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
                // #1416 的知情取捨:充足的淺色一般外觀不查。
                if token == .usageAmple && appearance == .light { continue }
                let track = Self.composite(
                    Self.color(.usageTrack, appearance, elevated: elevated),
                    over: Self.color(background, appearance, elevated: elevated), alpha: appearance.value(of: opacity))
                let ratio = Self.color(token, appearance, elevated: elevated).contrastRatio(with: track)
                #expect(ratio >= 3, "\(token.rawValue) 對 \(background.rawValue) 上的軌道 \(appearance) elevated=\(elevated) 只有 \(ratio)")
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
