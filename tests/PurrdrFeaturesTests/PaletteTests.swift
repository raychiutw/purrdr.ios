import Foundation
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
    ] + [PaletteToken.surfaceChat, .surfaceCard, .surfaceRaised].map {
        Exception(token: .usageAmple, background: $0, appearance: .light,
                  reason: "使用者 2026-12-17 對 App 綠的決定(#1416):用量環「充足」沿用 App 綠,淺色一般外觀約 2.2～2.5:1(百分比另有文字)")
    }

    static let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)

    @Test("token 名稱就是色票清單的 34 個")
    func names() {
        let expected = """
        page surface-chat surface-card surface-field surface-list surface-selected surface-inset surface-raised separator ink ink-secondary \
        accent on-accent accent-text bubble-user on-bubble-user bubble-agent on-bubble-agent status-working status-needs-you \
        status-idle destructive usage-ample usage-low usage-depleted badge disabled-fill quote-bar avatar-1 avatar-2 avatar-3 avatar-4 avatar-5 avatar-6
        """.split(separator: " ").map(String.init)
        #expect(PaletteToken.allCases.map(\.rawValue) == expected)
    }

    @Test("例外的底色要是該 token 標註的底色,否則例外永遠不會被算到")
    func exceptionsNameDeclaredBackgrounds() {
        for exception in Self.exceptions {
            #expect(exception.token.backgrounds.contains(exception.background),
                    "\(exception.token.rawValue) 的底色沒有 \(exception.background.rawValue)")
        }
    }

    @Test("連結色要宣告會出現在 Agent 泡泡上,對比才算得到(#1559)")
    func linkColorDeclaresBubbleBackground() {
        #expect(PaletteToken.accentText.backgrounds.contains(.bubbleAgent))
    }

    /// 泡泡裡的行內程式碼、泡泡外的區塊與卡片都只靠底色差分辨(#1560):四種外觀各算一次。
    @Test("區塊底與它下面的底分得出來", arguments: [
        (PaletteToken.surfaceInset, PaletteToken.bubbleAgent), (.surfaceRaised, .surfaceChat),
    ])
    func surfacesAreDistinguishable(surface: PaletteToken, base: PaletteToken) {
        for appearance in Appearance.allCases {
            let ratio = appearance.value(of: surface.values).contrastRatio(with: appearance.value(of: base.values))
            #expect(ratio >= 1.1, "\(surface.rawValue) 對 \(base.rawValue) \(appearance) 只有 \(ratio)")
        }
    }

    @Test("卡片上的狀態圖示與錯誤字要宣告會出現在 `surface-raised`,對比才算得到(#1560)", arguments: [
        PaletteToken.statusWorking, .statusNeedsYou, .statusIdle, .destructive,
    ])
    func statusColorsDeclareRaisedBackground(token: PaletteToken) {
        #expect(token.backgrounds.contains(.surfaceRaised))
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

    /// 畫面上綠底與符號用的就是這一對(`PaletteColorUsageTests` 守住),四種外觀各算一次。
    @Test("綠底與上面的符號:淺色(含增加對比)黑字對 #6DB19A、深色白字、深色增加對比白字對較深的綠", arguments: [
        (Appearance.light, "6DB19A", "000000", 8.4), (.lightHighContrast, "6DB19A", "000000", 8.4),
        (.dark, "6DB19A", "FFFFFF", 2.4), (.darkHighContrast, "175842", "FFFFFF", 4.5),
    ])
    func accentPair(appearance: Appearance, fill: String, symbol: String, minimum: Double) {
        func hex(_ color: ThemeColor) -> String { String(format: "%02X%02X%02X", color.red, color.green, color.blue) }
        let accent = appearance.value(of: PaletteToken.accent.values)
        let onAccent = appearance.value(of: PaletteToken.onAccent.values)
        #expect(hex(accent) == fill && hex(onAccent) == symbol)
        #expect(onAccent.contrastRatio(with: accent) >= minimum)
        #expect(PaletteToken.bubbleUser.values.value(isDark: appearance == .dark || appearance == .darkHighContrast, highContrast: appearance.isHighContrast) == accent)
        #expect(appearance.value(of: PaletteToken.onBubbleUser.values) == onAccent)
    }

    static func composite(_ top: ThemeColor, over bottom: ThemeColor, alpha: Double) -> ThemeColor {
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) * alpha + Double(b) * (1 - alpha)).rounded()) }
        return ThemeColor(red: mix(top.red, bottom.red), green: mix(top.green, bottom.green), blue: mix(top.blue, bottom.blue))
    }

    /// 用量環的軌道是半透明的系統 `tertiarySystemFill`(118,118,128;淺色 α.12、深色 α.24),疊在實際底上算。
    @Test("用量環三級對疊出來的軌道 ≥ 3:1", arguments: [PaletteToken.usageAmple, .usageLow, .usageDepleted])
    func usageOnTrack(token: PaletteToken) {
        #expect(token.role == .graphic)
        #expect(Set(token.backgrounds).isSuperset(of: [.surfaceChat, .surfaceCard, .surfaceRaised]))
        let fill = ThemeColor(red: 118, green: 118, blue: 128)
        for appearance in Appearance.allCases {
            // #1416 的知情取捨:充足的淺色一般外觀不查。
            if token == .usageAmple && appearance == .light { continue }
            let isDark = appearance == .dark || appearance == .darkHighContrast
            for background in token.backgrounds {
                let track = Self.composite(fill, over: appearance.value(of: background.values), alpha: isDark ? 0.24 : 0.12)
                let ratio = appearance.value(of: token.values).contrastRatio(with: track)
                #expect(ratio >= 3, "\(token.rawValue) 對 \(background.rawValue) 上的軌道 \(appearance) 只有 \(ratio)")
            }
        }
    }

    /// 請求卡是系統玻璃(`floatingGlass`),疊出來的顏色算不出來,所以取模擬器截圖上量到的卡片底範圍
    /// (聊天底後面;捲到別的內容上時系統自己調整)。卡上的列、預覽與輸入框是不透明色票,由 `contrast` 算。
    static let glassCards: [(Appearance, [String])] = [
        (.light, ["FAFAFA", "FDFDFD"]), (.lightHighContrast, ["FBFBFB", "FEFEFE"]),
        (.dark, ["1F1F1F", "232323"]), (.darkHighContrast, ["1D1D1D", "1F1F1F"]),
    ]

    @Test("玻璃請求卡上直接寫的字與圖示對量到的卡片底達標", arguments: [
        PaletteToken.ink, .inkSecondary, .accentText, .statusNeedsYou, .destructive,
    ])
    func textOnGlassCard(token: PaletteToken) {
        for (appearance, fills) in Self.glassCards {
            for hex in fills {
                guard let fill = ThemeColor(hex: "#" + hex) else { Issue.record("色碼 \(hex)"); continue }
                let ratio = appearance.value(of: token.values).contrastRatio(with: fill)
                let minimum = appearance.isHighContrast ? 7.0 : 4.5
                #expect(ratio >= minimum, "\(token.rawValue) 對玻璃卡 \(hex) \(appearance) 只有 \(ratio)")
            }
        }
    }

    @Test("淺色紅字對清單列灰要 ≥ 4.5:1(#C70014)")
    func destructiveLight() {
        #expect(PaletteToken.destructive.values.light == ThemeColor(red: 0xC7, green: 0x00, blue: 0x14))
    }

    @Test("spec 指定的值:清單列底與灰色狀態點")
    func decidedValues() {
        #expect(PaletteToken.surfaceList.values.light == ThemeColor(red: 0xE3, green: 0xE3, blue: 0xE8))
        #expect(PaletteToken.surfaceList.values.dark == ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E))
        #expect(PaletteToken.statusIdle.values.light == ThemeColor(red: 0x6E, green: 0x6E, blue: 0x73))
        #expect(PaletteToken.statusIdle.values.dark == ThemeColor(red: 0x8E, green: 0x8E, blue: 0x93))
    }

    /// (外觀, 是否 elevated):深色 sheet 是 elevated 層次。
    static let levels = Appearance.allCases.flatMap { [($0, false), ($0, true)] }

    static func value(_ token: PaletteToken, _ appearance: Appearance, elevated: Bool) -> ThemeColor {
        appearance.value(of: elevated ? token.elevatedValues : token.values)
    }

    @Test("底色對它放在上面的底分得出來(四種外觀 × 一般與 elevated)", arguments: PaletteToken.allCases)
    func surfaceStandsOut(token: PaletteToken) {
        let (underlays, minimum) = token.underlays
        for underlay in underlays {
            for (appearance, elevated) in Self.levels {
                let ratio = Self.value(token, appearance, elevated: elevated)
                    .contrastRatio(with: Self.value(underlay, appearance, elevated: elevated))
                #expect(ratio >= minimum, "\(token.rawValue) 在 \(underlay.rawValue) 上 \(appearance) elevated=\(elevated) 只有 \(ratio)")
            }
        }
    }

    /// elevated 不只是 sheet:iPad 分割檢視、Slide Over、popover 裡的聊天也可能是。
    @Test("elevated 下的聊天:泡泡、行內程式碼與選取列分得出來,字仍到門檻")
    func elevatedChat() {
        let pairs: [(PaletteToken, PaletteToken)] = [
            (.bubbleAgent, .surfaceChat), (.bubbleUser, .surfaceChat), (.surfaceInset, .bubbleAgent), (.surfaceSelected, .surfaceList),
        ]
        let texts: [(PaletteToken, PaletteToken)] = [
            (.onBubbleAgent, .bubbleAgent), (.onBubbleAgent, .surfaceInset), (.accentText, .bubbleAgent),
            (.ink, .surfaceSelected), (.inkSecondary, .surfaceSelected),
        ]
        for appearance in [Appearance.dark, .darkHighContrast] {
            for (top, bottom) in pairs {
                let ratio = Self.value(top, appearance, elevated: true)
                    .contrastRatio(with: Self.value(bottom, appearance, elevated: true))
                #expect(ratio >= 1.1, "\(top.rawValue) 在 \(bottom.rawValue) 上 \(appearance) 只有 \(ratio)")
            }
            for (text, background) in texts {
                let ratio = Self.value(text, appearance, elevated: true)
                    .contrastRatio(with: Self.value(background, appearance, elevated: true))
                #expect(ratio >= (appearance.isHighContrast ? 7 : 4.5), "\(text.rawValue) 對 \(background.rawValue) \(appearance) 只有 \(ratio)")
            }
        }
    }

    @Test("清單列、欄位與區塊底都有宣告放在哪些底上", arguments: [
        PaletteToken.surfaceList, .surfaceField, .surfaceSelected, .surfaceRaised, .surfaceInset,
    ])
    func surfacesDeclareUnderlays(token: PaletteToken) {
        #expect(!token.underlays.tokens.isEmpty)
    }

    @Test("點按高亮在每種列底上都看得出來", arguments: [PaletteToken.surfaceList, .surfaceSelected, .surfaceField])
    func pressedStandsOut(row: PaletteToken) {
        for (appearance, elevated) in Self.levels {
            let ratio = Self.value(ListRowSurfaceBackground.pressed, appearance, elevated: elevated)
                .contrastRatio(with: Self.value(row, appearance, elevated: elevated))
            #expect(ratio >= 1.12, "\(row.rawValue) \(appearance) elevated=\(elevated) 只有 \(ratio)")
        }
    }

    @Test("sheet(elevated)的列底上,字仍到門檻", arguments: PaletteToken.allCases.filter { $0.role == .text || $0.role == .graphic })
    func elevatedContrast(token: PaletteToken) {
        let raised: Set<PaletteToken> = [.surfaceList, .surfaceSelected, .surfaceField, .surfaceRaised, .disabledFill]
        for background in token.backgrounds where raised.contains(background) {
            for appearance in [Appearance.dark, .darkHighContrast] {
                let ratio = Self.value(token, appearance, elevated: true)
                    .contrastRatio(with: Self.value(background, appearance, elevated: true))
                let minimum = token.role == .graphic ? 3.0 : appearance.isHighContrast ? 7.0 : 4.5
                #expect(ratio >= minimum, "\(token.rawValue) 對 \(background.rawValue) \(appearance) elevated 只有 \(ratio)")
            }
        }
    }
}
