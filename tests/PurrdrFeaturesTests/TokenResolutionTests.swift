import Testing
@testable import PurrdrDesign

/// 解析入口(#1594):每個 token 的每種外觀都解析得出來,而且只看表格。畫面端的入口另由 iOS 的 `TokenOverrideTests` 驗證。
@Suite("色值解析")
struct TokenResolutionTests {
    static let fake = Shade(0x010203, 0x040506, 0x070809, 0x0A0B0C)

    static func expected(_ shade: Shade, _ appearance: Appearance) -> ResolvedColor {
        let value = appearance.highContrast
            ? (appearance.dark ? shade.darkHighContrast : shade.lightHighContrast)
            : (appearance.dark ? shade.dark : shade.light)
        return .rgb(value)
    }

    static func wrong(_ token: Token, _ matches: (Appearance) -> ResolvedColor) -> [Appearance] {
        Appearance.all.filter { token.resolved($0) != matches($0) }
    }

    @Test("每個 token 的 8 種外觀都解析得出值")
    func everyTokenResolves() {
        for token in Token.allCases {
            #expect(Appearance.all.map(token.resolved).count == 8, "\(token.rawValue)")
        }
    }

    @Test("換成假的固定值,解析結果跟著變", arguments: Token.allCases)
    func overrideIsHonoured(token: Token) {
        var spec = token.tableSpec
        spec.source = .fixed(Self.fake)
        TokenOverride.$specs.withValue([token: spec]) {
            #expect(Self.wrong(token) { Self.expected(Self.fake, $0) }.isEmpty)
        }
    }

    @Test("換掉 elevated 的值,深色 sheet 跟著變")
    func elevatedOverrideIsHonoured() {
        var spec = Token.page.tableSpec
        spec.source = .fixed(Self.fake, elevated: .init(dark: 0x111111, darkHighContrast: 0x222222))
        var raised = Self.fake
        (raised.dark, raised.darkHighContrast) = (0x111111, 0x222222)
        TokenOverride.$specs.withValue([.page: spec]) {
            #expect(Self.wrong(.page) { Self.expected($0.elevated ? raised : Self.fake, $0) }.isEmpty)
        }
    }

    @Test("別名跟著目標的值走")
    func aliasFollowsItsTarget() {
        var spec = Token.accent.tableSpec
        spec.source = .fixed(Self.fake)
        TokenOverride.$specs.withValue([.accent: spec]) {
            #expect(Self.wrong(.bubbleUser) { Self.expected(Self.fake, $0) }.isEmpty)
        }
    }

    /// 淡化的 token 在執行期的不透明度(`platformColor` 是兩個平台共用的建構處,iOS 的 `uiColor` 也走它)。
    @Test("解析出的顏色帶著表格的不透明度")
    func platformColorKeepsTheFade() {
        let stub = PlatformColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        for token in Token.allCases {
            for appearance in Appearance.all {
                let alpha = token.platformColor(appearance) { _ in stub }.alphaComponent
                #expect(abs(alpha - token.fade.value(appearance)) < 0.001, "\(token.rawValue) \(appearance)")
            }
        }
        #expect(Token.onMediaDim.fade.light == 0.3 && Token.photoMark.fade.light == 0.75, "淡化值讀不到(測試會變恆真)")
    }
}
