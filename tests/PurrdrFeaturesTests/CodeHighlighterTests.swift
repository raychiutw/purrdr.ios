import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 程式碼上色的 JavaScriptCore 執行與配色(#769);JavaScriptCore 只在 Apple 平台,CI 的 macOS 跑。
@Suite("程式碼上色畫面層")
struct CodeHighlighterTests {
    @Test("每個種類的顏色深淺色與增加對比都達標(4.5:1／7:1)")
    func paletteIsReadable() {
        for kind in CodeSyntaxPalette.allKinds {
            AccessibleColorsTests.expectReadable(CodeSyntaxPalette.palette(for: kind))
        }
    }

    /// 程式碼區塊的底是 `surface-raised`(#1560):四種外觀各對它算;深色 sheet(elevated)抬高一階(#1562)也要過。
    @Test("語法上色對程式碼區塊底 4.5:1(增加對比 7:1),含 elevated", arguments: CodeSyntaxPalette.allKinds)
    func readableOnCodeBlock(kind: CodeTokenKind) {
        let syntax = CodeSyntaxPalette.palette(for: kind)
        for block in [PaletteToken.surfaceRaised.values, Self.elevatedRaised] {
            for appearance in PaletteTests.Appearance.allCases {
                let ratio = appearance.value(of: syntax).contrastRatio(with: appearance.value(of: block))
                #expect(ratio >= (appearance.isHighContrast ? 7.0 : 4.5), "\(kind) \(appearance) 只有 \(ratio)")
            }
        }
    }

    /// #1562 的 `PaletteToken.elevatedValues` 合入後改讀它;目前先照它的值(深色抬高一階,淺色相同)。
    static let elevatedRaised: ContrastPalette = {
        var values = PaletteToken.surfaceRaised.values
        values.dark = ThemeColor(red: 0x26, green: 0x26, blue: 0x28)
        values.darkHighContrast = ThemeColor(red: 0x2E, green: 0x2E, blue: 0x30)
        return values
    }()

    @Test("Swift 程式碼上色,拼回來與原文相同")
    func highlightsSwift() async {
        let source = "let answer = 42 // 好"
        let outcome = await CodeHighlighter.shared.highlight(language: "swift", code: source)
        guard case .highlighted(let segments) = outcome else {
            Issue.record("沒有上色:\(outcome)")
            return
        }
        #expect(segments.map(\.text).joined() == source)
        #expect(segments.contains { $0.kind == .keyword && $0.text == "let" })
        #expect(segments.contains { $0.kind == .number && $0.text == "42" })
        #expect(segments.contains { $0.kind == .comment })
    }

    @Test("語言別名(js、py)也認得")
    func resolvesAliases() async {
        let outcome = await CodeHighlighter.shared.highlight(language: "js", code: "const a = 1")
        guard case .highlighted(let segments) = outcome else {
            Issue.record("沒有上色:\(outcome)")
            return
        }
        #expect(segments.contains { $0.kind == .keyword && $0.text == "const" })
    }

    @Test("認不得的語言與沒有語言都顯示原文")
    func unknownLanguageStaysPlain() async {
        let unknown = await CodeHighlighter.shared.highlight(language: "no-such-language", code: "x")
        #expect(unknown == .plain(.unsupportedLanguage))
        let none = await CodeHighlighter.shared.highlight(language: nil, code: "x")
        #expect(none == .plain(.noLanguage))
    }

    @Test("太長的程式碼不上色")
    func tooLargeStaysPlain() async {
        let huge = String(repeating: "a", count: CodeHighlight.maxCharacters + 1)
        let outcome = await CodeHighlighter.shared.highlight(language: "swift", code: huge)
        #expect(outcome == .plain(.tooLarge))
    }

    @Test("含 HTML 特殊字元與尖括號的程式碼還原正確")
    func preservesSpecialCharacters() async {
        let source = "if a < b && c > d { print(\"<b>&amp;</b>\") }"
        let outcome = await CodeHighlighter.shared.highlight(language: "swift", code: source)
        guard case .highlighted(let segments) = outcome else {
            Issue.record("沒有上色:\(outcome)")
            return
        }
        #expect(segments.map(\.text).joined() == source)
    }
}
