import Foundation
import PurrdrCore
@testable import PurrdrDesign
@testable import PurrdrFeatures
import Testing

/// 色票(#1556、#1557)的畫面端決定。每個 token 對底色的對比與分得出來由 `TokenContrastTests` 對表格驗(#1595)。
@Suite("色票")
struct PaletteTests {
    enum Appearance: CaseIterable {
        case light, dark, lightHighContrast, darkHighContrast
        var isHighContrast: Bool { self == .lightHighContrast || self == .darkHighContrast }
        func value(of palette: TokenValues) -> ThemeColor {
            switch self {
            case .light: palette.light
            case .dark: palette.dark
            case .lightHighContrast: palette.lightHighContrast
            case .darkHighContrast: palette.darkHighContrast
            }
        }
    }

    static let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)

    @Test("token 名稱就是色票清單(語法色除外)")
    func names() {
        let expected = """
        page surface-chat surface-card surface-field surface-list surface-selected surface-inset surface-raised separator ink ink-secondary \
        accent on-accent accent-text bubble-user on-bubble-user bubble-agent on-bubble-agent status-working status-needs-you \
        status-idle destructive usage-ample usage-low usage-depleted badge disabled-fill quote-bar avatar-1 avatar-2 avatar-3 avatar-4 avatar-5 avatar-6 \
        switch-on tab-selected data-usage-wifi data-usage-cellular data-usage-other usage-track accent-wash accent-wash-strong search-highlight \
        needs-you-wash pressed-wash usage-track-ink media-backdrop on-media on-media-secondary on-media-caption on-media-dim photo-mark paper \
        on-fill avatar-dot-ring swipe-neutral terminal-key terminal-key-pressed terminal-key-locked terminal-key-locked-pressed \
        terminal-key-ink-dimmed ink-placeholder capsule-wash destructive-wash diff-added-wash diff-removed-wash
        """.split(separator: " ").map(String.init)
        #expect(Token.paletteCases.map(\.rawValue) == expected)
    }

    @Test("連結色要宣告會出現在 Agent 泡泡上,對比才算得到(#1559)")
    func linkColorDeclaresBubbleBackground() {
        #expect(Token.accentText.backgrounds.contains(.bubbleAgent))
    }

    /// 泡泡裡的行內程式碼、泡泡外的區塊與卡片都只靠底色差分辨(#1560):四種外觀各算一次。
    @Test("區塊底與它下面的底分得出來", arguments: [
        (Token.surfaceInset, Token.bubbleAgent), (.surfaceRaised, .surfaceChat),
    ])
    func surfacesAreDistinguishable(surface: Token, base: Token) {
        for appearance in Appearance.allCases {
            let ratio = appearance.value(of: surface.values).contrastRatio(with: appearance.value(of: base.values))
            #expect(ratio >= 1.1, "\(surface.rawValue) 對 \(base.rawValue) \(appearance) 只有 \(ratio)")
        }
    }

    @Test("卡片上的狀態圖示與錯誤字要宣告會出現在 `surface-raised`,對比才算得到(#1560)", arguments: [
        Token.statusWorking, .statusNeedsYou, .statusIdle, .destructive,
    ])
    func statusColorsDeclareRaisedBackground(token: Token) {
        #expect(token.backgrounds.contains(.surfaceRaised))
    }

    /// 畫面上綠底與符號用的就是這一對(`PaletteColorUsageTests` 守住);對比由 `TokenContrastTests` 驗。
    @Test("綠底與上面的符號:淺色黑、深色白(含增加對比);使用者泡泡跟著同一對")
    func accentPair() {
        let black = ThemeColor(red: 0, green: 0, blue: 0)
        let onAccent = Token.onAccent.values
        #expect(onAccent.light == black && onAccent.lightHighContrast == black)
        #expect(onAccent.dark == Self.white && onAccent.darkHighContrast == Self.white)
        for appearance in Appearance.allCases {
            #expect(appearance.value(of: Token.bubbleUser.values) == appearance.value(of: Token.accent.values))
            #expect(appearance.value(of: Token.onBubbleUser.values) == appearance.value(of: onAccent))
        }
    }

    @Test("清單列底與欄位、卡片是同一個灰:淺色同欄位灰、深色同卡片灰")
    func listRowFollowsFieldAndCard() {
        #expect(Token.surfaceList.values.light == Token.surfaceField.values.light)
        #expect(Token.surfaceList.values.dark == Token.surfaceCard.values.dark)
    }

    static func composite(_ top: ThemeColor, over bottom: ThemeColor, alpha: Double) -> ThemeColor {
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) * alpha + Double(b) * (1 - alpha)).rounded()) }
        return ThemeColor(red: mix(top.red, bottom.red), green: mix(top.green, bottom.green), blue: mix(top.blue, bottom.blue))
    }

    /// 請求卡是系統玻璃(`floatingGlass`),疊出來的顏色算不出來,所以取模擬器截圖上量到的卡片底範圍
    /// (聊天底後面;捲到別的內容上時系統自己調整)。卡上的列、預覽與輸入框是不透明色票,由 `contrast` 算。
    static let glassCards: [(Appearance, [String])] = [
        (.light, ["FAFAFA", "FDFDFD"]), (.lightHighContrast, ["FBFBFB", "FEFEFE"]),
        (.dark, ["1F1F1F", "232323"]), (.darkHighContrast, ["1D1D1D", "1F1F1F"]),
    ]

    @Test("玻璃請求卡上直接寫的字與圖示對量到的卡片底達標", arguments: [
        Token.ink, .inkSecondary, .accentText, .statusNeedsYou, .destructive,
    ])
    func textOnGlassCard(token: Token) {
        for (appearance, fills) in Self.glassCards {
            for hex in fills {
                guard let fill = ThemeColor(hex: "#" + hex) else { Issue.record("色碼 \(hex)"); continue }
                let ratio = appearance.value(of: token.values).contrastRatio(with: fill)
                let minimum = appearance.isHighContrast ? 7.0 : 4.5
                #expect(ratio >= minimum, "\(token.rawValue) 對玻璃卡 \(hex) \(appearance) 只有 \(ratio)")
            }
        }
    }

    /// (外觀, 是否 elevated):深色 sheet 是 elevated 層次。
    static let levels = Appearance.allCases.flatMap { [($0, false), ($0, true)] }

    static func value(_ token: Token, _ appearance: Appearance, elevated: Bool) -> ThemeColor {
        appearance.value(of: elevated ? token.elevatedValues : token.values)
    }

    /// elevated 不只是 sheet:iPad 分割檢視、Slide Over、popover 裡的聊天也可能是。
    @Test("elevated 下的聊天:泡泡、行內程式碼與選取列分得出來,字仍到門檻")
    func elevatedChat() {
        let pairs: [(Token, Token)] = [
            (.bubbleAgent, .surfaceChat), (.bubbleUser, .surfaceChat), (.surfaceInset, .bubbleAgent), (.surfaceSelected, .surfaceList),
        ]
        let texts: [(Token, Token)] = [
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
        Token.surfaceList, .surfaceField, .surfaceSelected, .surfaceRaised, .surfaceInset,
    ])
    func surfacesDeclareUnderlays(token: Token) {
        #expect(!token.underlays.tokens.isEmpty)
    }

    @Test("點按高亮在每種列底上都看得出來", arguments: [Token.surfaceList, .surfaceSelected, .surfaceField])
    func pressedStandsOut(row: Token) {
        for (appearance, elevated) in Self.levels {
            let ratio = Self.value(Token.separator, appearance, elevated: elevated)
                .contrastRatio(with: Self.value(row, appearance, elevated: elevated))
            #expect(ratio >= 1.12, "\(row.rawValue) \(appearance) elevated=\(elevated) 只有 \(ratio)")
        }
    }
}
