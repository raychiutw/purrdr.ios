import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 色票(#1556、#1557):每個 token 四個值,對它標註的每個底色算對比。
/// 門檻:字 ≥ 4.5:1(增加對比 ≥ 7:1)、圖示與狀態點 ≥ 3:1;白字底(徽章、頭像)以白字算。
@Suite("色票")
struct PaletteTests {
    enum Appearance: CaseIterable {
        case light, dark, lightHighContrast, darkHighContrast
        var isHighContrast: Bool { self == .lightHighContrast || self == .darkHighContrast }
        func value(of palette: ContrastPalette) -> ThemeColor {
            switch self {
            case .light: palette.light
            case .dark: palette.dark
            case .lightHighContrast: palette.lightHighContrast
            case .darkHighContrast: palette.darkHighContrast
            }
        }
    }

    struct Exception {
        var token: PaletteToken
        var background: PaletteToken
        var appearance: Appearance
        var reason: String
    }

    /// 明確列出的例外;每一項都必須真的不到門檻(過期就紅)。
    static let exceptions = [
        Exception(token: .onAccent, background: .accent, appearance: .dark,
                  reason: "使用者 2026-12-21 知情決定:深色白字對 App 綠約 2.5:1"),
        Exception(token: .onBubbleUser, background: .bubbleUser, appearance: .dark,
                  reason: "使用者 2026-12-21 知情決定:深色白字對 App 綠約 2.5:1"),
        Exception(token: .destructive, background: .surfaceList, appearance: .light,
                  reason: "待決定(#1557 回報,使用者尚未同意):紅字對清單列灰 4.21:1;值與列底色都依 spec"),
    ]

    static let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)

    @Test("token 名稱就是色票清單的 30 個")
    func names() {
        let expected = """
        page surface-chat surface-card surface-field surface-list surface-inset surface-raised separator ink ink-secondary \
        accent on-accent accent-text bubble-user on-bubble-user bubble-agent on-bubble-agent status-working status-needs-you \
        status-idle destructive badge disabled-fill quote-bar avatar-1 avatar-2 avatar-3 avatar-4 avatar-5 avatar-6
        """.split(separator: " ").map(String.init)
        #expect(PaletteToken.allCases.map(\.rawValue) == expected)
    }

    @Test("對比", arguments: PaletteToken.allCases)
    func contrast(token: PaletteToken) {
        switch token.role {
        case .surface, .decorative:
            #expect(token.backgrounds.isEmpty)
        case .whiteTextFill:
            for appearance in Appearance.allCases {
                let fill = appearance.value(of: token.values)
                let minimum = appearance.isHighContrast ? 7.0 : 4.5
                #expect(Self.white.contrastRatio(with: fill) >= minimum, "\(token.rawValue) \(appearance) \(fill)")
            }
        case .text, .graphic:
            #expect(!token.backgrounds.isEmpty, "\(token.rawValue) 沒有標註底色")
            for background in token.backgrounds {
                for appearance in Appearance.allCases {
                    let ratio = appearance.value(of: token.values).contrastRatio(with: appearance.value(of: background.values))
                    let minimum = token.role == .graphic ? 3.0 : appearance.isHighContrast ? 7.0 : 4.5
                    let excepted = Self.exceptions.contains {
                        $0.token == token && $0.background == background && $0.appearance == appearance
                    }
                    if excepted {
                        #expect(ratio < minimum, "例外已過期:\(token.rawValue) 對 \(background.rawValue) \(appearance) 是 \(ratio)")
                    } else {
                        #expect(ratio >= minimum, "\(token.rawValue) 對 \(background.rawValue) \(appearance) 只有 \(ratio)")
                    }
                }
            }
        }
    }

    @Test("綠底上的字與符號:淺色黑、深色白;增加對比的底色深淺反過來,字色跟著反")
    func onAccentValues() {
        let black = ThemeColor(red: 0, green: 0, blue: 0)
        for token in [PaletteToken.onAccent, .onBubbleUser] {
            #expect(token.values.light == black && token.values.dark == Self.white, "\(token.rawValue)")
            #expect(token.values.lightHighContrast == Self.white && token.values.darkHighContrast == black, "\(token.rawValue)")
        }
        #expect(AccessibleColors.onAccent.light == black && AccessibleColors.onAccent.dark == Self.white, "舊型別讀同一個值")
    }

    @Test("spec 指定的值:清單列底與灰色狀態點")
    func decidedValues() {
        #expect(PaletteToken.surfaceList.values.light == ThemeColor(red: 0xE3, green: 0xE3, blue: 0xE8))
        #expect(PaletteToken.surfaceList.values.dark == ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E))
        #expect(PaletteToken.statusIdle.values.light == ThemeColor(red: 0x6E, green: 0x6E, blue: 0x73))
        #expect(PaletteToken.statusIdle.values.dark == ThemeColor(red: 0x8E, green: 0x8E, blue: 0x93))
    }
}
