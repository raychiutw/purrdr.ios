import Foundation
import PurrdrCore
import Testing

/// 數學式進入 Markdown 行內解析與連續文字(#770)。
@Suite("Markdown 數學式")
struct MarkdownMathTests {
    @Test("行內數學式成為 math,底線與星號不被當成強調")
    func inlineMathKeepsUnderscoresAndStars() {
        #expect(Markdown.inlines("設 $a_b * c_d$ 為") == [
            .text("設 "), .math(latex: "a_b * c_d", display: false), .text(" 為"),
        ])
    }

    @Test("反斜線不被跳脫吃掉")
    func backslashesSurvive() {
        #expect(Markdown.inlines(#"\(\frac{1}{2}\) 與 \[\sum_{i}x_i\]"#) == [
            .math(latex: #"\frac{1}{2}"#, display: false), .text(" 與 "), .math(latex: #"\sum_{i}x_i"#, display: true),
        ])
    }

    @Test("兩個錢字號是區塊數學式,段內換行保留在內容裡")
    func displayMathAcrossLines() {
        let blocks = Markdown.parse("$$\nx = 1\n$$")
        #expect(blocks == [.paragraph([.math(latex: "x = 1", display: true)])])
    }

    @Test("貨幣金額維持純文字")
    func currencyStaysText() {
        #expect(Markdown.inlines("要 $5 和 $10") == [.text("要 $5 和 $10")])
    }

    @Test("行內程式碼與程式碼區塊裡的錢字號不是數學式")
    func codeIsNotMath() {
        #expect(Markdown.inlines("用 `$x$` 看") == [.text("用 "), .code("$x$"), .text(" 看")])
        #expect(Markdown.parse("```\n$x$\n```") == [.code(language: nil, text: "$x$")])
    }

    @Test("跳脫的錢字號變成一般錢字號")
    func escapedDollarIsPlain() {
        #expect(Markdown.inlines(#"價格 \$5 與 \$6"#) == [.text("價格 $5 與 $6")])
    }

    @Test("數學式在粗體裡也認得")
    func mathInsideStrong() {
        #expect(Markdown.inlines("**看 $x^2$**") == [.strong([.text("看 "), .math(latex: "x^2", display: false)])])
    }

    @Test("連續文字:數學式是一個附件字元,拷貝為 Markdown 帶回原始碼,朗讀念 LaTeX")
    func textDocumentUsesAttachmentCharacter() throws {
        let document = MarkdownTextDocument(blocks: Markdown.parse("設 $a_b$ 為 **粗**"))

        #expect(document.text == "設 \u{FFFC} 為 粗")
        #expect(document.runs.contains(.init(range: 2..<3, style: [], target: .math(latex: "a_b", display: false))))
        #expect(document.markdown(in: 0..<document.text.utf16.count) == "設 $a_b$ 為 **粗**")
        #expect(try document.paragraphs.element(at: 0).accessibilityText == "設 a_b 為 粗")
        #expect(document.containsMath)
        #expect(!MarkdownTextDocument(blocks: Markdown.parse("沒有")).containsMath)
    }

    @Test("連續文字:區塊數學式拷貝回兩個錢字號")
    func textDocumentDisplaySource() {
        let document = MarkdownTextDocument(blocks: Markdown.parse(#"\[x+1\]"#))

        #expect(document.runs == [.init(range: 0..<1, style: [], target: .math(latex: "x+1", display: true))])
        #expect(document.markdown(in: 0..<1) == "$$x+1$$")
    }

    @Test("相鄰的兩個數學式不併成一段")
    func adjacentMathRunsStaySeparate() {
        let document = MarkdownTextDocument(blocks: Markdown.parse(#"\(x\)\(x\)"#))

        #expect(document.runs.count == 2)
        #expect(document.text == "\u{FFFC}\u{FFFC}")
    }

    @Test("排版不了的數學式留成程式碼樣式的原始碼,其他照常")
    func unsupportedMathFallsBackToSource() {
        let document = MarkdownTextDocument(
            blocks: Markdown.parse("$bad$ 與 $ok$"), mathFailure: { $0 == "bad" ? "unknown" : nil })

        #expect(document.text == "$bad$ 與 \u{FFFC}")
        #expect(document.runs.first == .init(range: 0..<5, style: [.code], target: nil))
        #expect(document.runs.last?.target == .math(latex: "ok", display: false))
    }

    @Test("段落含區塊數學式就整段各自顯示,行內數學式仍併在文字裡")
    func segmentsSplitOnDisplayMath() {
        let blocks = Markdown.parse("前\n\n$$\nx\n$$\n\n後 $y$")
        #expect(Markdown.segments(blocks) == [
            .text([.paragraph([.text("前")])]),
            .block(.paragraph([.math(latex: "x", display: true)])),
            .text([.paragraph([.text("後 "), .math(latex: "y", display: false)])]),
        ])
    }
}

/// 段落裡的區塊數學式獨立成一塊(#770):畫面才能把它放在自己的一行。
@Suite("Markdown 區塊數學式分組")
struct MarkdownDisplayMathGroupingTests {
    @Test("沒有區塊數學式就是一組行內")
    func noDisplayMath() {
        let inlines: [MarkdownInline] = [.text("設 "), .math(latex: "x", display: false), .text(" 為")]
        #expect(Markdown.groupingDisplayMath(inlines) == [.inlines(inlines)])
    }

    @Test("區塊數學式把前後文字分開,中間只剩換行的文字丟掉")
    func displayMathSplitsText() {
        let inlines: [MarkdownInline] = [
            .text("前文\n"), .math(latex: "a", display: true), .text("\n中間\n"), .math(latex: "b", display: true), .text("\n"),
        ]
        #expect(Markdown.groupingDisplayMath(inlines) == [
            .inlines([.text("前文")]), .displayMath("a"), .inlines([.text("中間")]), .displayMath("b"),
        ])
    }

    @Test("整段只有區塊數學式")
    func onlyDisplayMath() {
        #expect(Markdown.groupingDisplayMath([.math(latex: "x", display: true)]) == [.displayMath("x")])
    }

    @Test("行內數學式留在文字組裡")
    func inlineMathStays() {
        let inlines: [MarkdownInline] = [.math(latex: "i", display: false), .text(" 與"), .math(latex: "d", display: true)]
        #expect(Markdown.groupingDisplayMath(inlines) == [
            .inlines([.math(latex: "i", display: false), .text(" 與")]), .displayMath("d"),
        ])
    }
}
