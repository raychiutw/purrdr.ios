import Foundation
import PurrdrCore
import Testing

/// 數學式辨識(#770):四種分隔符號,避開程式碼與貨幣金額。
@Suite("數學式辨識")
struct MathSpanDetectorTests {
    private func latexList(_ text: String) -> [String] {
        MathSpanDetector.spans(in: text).map(\.latex)
    }

    private func source(of span: MathSpan, in text: String) -> String {
        let units = Array(text.utf16)
        return String(decoding: units[span.range], as: UTF16.self)
    }

    @Test("單個錢字號包起來是行內數學式,範圍含分隔符號")
    func dollarInline() throws {
        let text = "能量 $E=mc^2$ 守恆"
        let spans = MathSpanDetector.spans(in: text)
        #expect(spans.count == 1)
        #expect(try spans.element(at: 0).kind == .inline)
        #expect(try spans.element(at: 0).latex == "E=mc^2")
        #expect(try source(of: spans.element(at: 0), in: text) == "$E=mc^2$")
    }

    @Test("兩個錢字號是區塊,可以跨行")
    func doubleDollarDisplay() throws {
        let text = #"前文\#n$$\#n\int_0^1 x\,dx\#n$$\#n後文"#
        let spans = MathSpanDetector.spans(in: text)
        #expect(spans.count == 1)
        #expect(try spans.element(at: 0).kind == .display)
        #expect(try spans.element(at: 0).latex == #"\int_0^1 x\,dx"#)
    }

    @Test("括號分隔符號:圓括號是行內、方括號是區塊")
    func bracketDelimiters() {
        let inline = MathSpanDetector.spans(in: #"設 \(x+1\) 為正"#)
        #expect(inline.map(\.kind) == [.inline])
        #expect(inline.map(\.latex) == ["x+1"])
        let display = MathSpanDetector.spans(in: #"\[\frac{a}{b}\]"#)
        #expect(display.map(\.kind) == [.display])
        #expect(display.map(\.latex) == [#"\frac{a}{b}"#])
    }

    @Test("貨幣金額不是數學式")
    func currencyIsNotMath() {
        #expect(latexList("這個要 $5,另一個要 $10。").isEmpty)
        #expect(latexList("$5 and $10").isEmpty)
        #expect(latexList("price $5-$10 total").isEmpty)
        #expect(latexList("只有一個 $ 符號").isEmpty)
        #expect(latexList("花了 $100").isEmpty)
    }

    @Test("貨幣與數學式混在一起,只認數學式")
    func currencyAndMathTogether() {
        #expect(latexList("花了 $5,其中 $x^2$ 是變數,另外 $10。") == ["x^2"])
    }

    @Test("開頭後面或結尾前面是空白就不算")
    func spaceInsideDelimitersRejected() {
        #expect(latexList("a $ x $ b").isEmpty)
        #expect(latexList("a $x $ b").isEmpty)
        #expect(latexList("a $ x$ b").isEmpty)
    }

    @Test("結尾後面接數字就不算")
    func closingFollowedByDigitRejected() {
        #expect(latexList("$a$1").isEmpty)
    }

    @Test("行內錢字號不跨行")
    func inlineDollarDoesNotCrossLines() {
        #expect(latexList("$a\nb$").isEmpty)
    }

    @Test("沒有結尾就不算,不會吃掉後面的文字")
    func unclosedIsPlainText() {
        #expect(latexList("$$ 沒有結尾").isEmpty)
        #expect(latexList(#"\(x+1 沒有結尾"#).isEmpty)
        #expect(latexList(#"\[x 沒有結尾"#).isEmpty)
    }

    @Test("空內容不算")
    func emptyContentRejected() {
        #expect(latexList("$$$$").isEmpty)
        #expect(latexList(#"\(\)"#).isEmpty)
        #expect(latexList(#"\(  \)"#).isEmpty)
    }

    @Test("跳脫的錢字號不是分隔符號")
    func escapedDollarIgnored() {
        #expect(latexList(#"價格 \$5 與 \$6 都是"#).isEmpty)
        #expect(latexList(#"\$x$ 與 $y$"#) == ["y"])
    }

    @Test("行內程式碼裡的數學式不算")
    func inlineCodeSkipped() {
        #expect(latexList("用 `$HOME` 與 `$PATH` 當變數").isEmpty)
        #expect(latexList("`$x$` 與 $y$") == ["y"])
        #expect(latexList("``a ` $x$ b`` 與 $y$") == ["y"])
    }

    @Test("圍欄程式碼區塊裡的數學式不算")
    func fencedCodeSkipped() {
        let text = "```sh\necho $A and $B$\n```\n$z$"
        #expect(latexList(text) == ["z"])
        let tilde = "~~~\n$x$\n~~~\n$y$"
        #expect(latexList(tilde) == ["y"])
    }

    @Test("沒有結尾的圍欄之後整段都是程式碼")
    func unclosedFenceSwallowsRest() {
        #expect(latexList("```\n$x$\n$y$").isEmpty)
    }

    @Test("多個數學式依序回傳,範圍不重疊")
    func multipleInOrder() throws {
        let text = #"$a$ 與 \(b\) 與 $$c$$"#
        let spans = MathSpanDetector.spans(in: text)
        #expect(spans.map(\.latex) == ["a", "b", "c"])
        #expect(spans.map(\.kind) == [.inline, .inline, .display])
        #expect(try spans.element(at: 0).range.upperBound <= spans.element(at: 1).range.lowerBound)
        #expect(try spans.element(at: 1).range.upperBound <= spans.element(at: 2).range.lowerBound)
    }

    @Test("範圍以 UTF-16 計,前面有中文與表情符號也對得上")
    func rangesAreUTF16() throws {
        let text = "數學😀 $x$ 完"
        let spans = MathSpanDetector.spans(in: text)
        #expect(spans.count == 1)
        #expect(try source(of: spans.element(at: 0), in: text) == "$x$")
    }

    @Test("區塊內跳脫的錢字號不會提早結束")
    func displayContainsEscapedDollar() {
        #expect(latexList(#"$$a \text{ costs \$5}$$"#) == [#"a \text{ costs \$5}"#])
    }

    @Test("頭尾空白與換行被去掉")
    func latexIsTrimmed() {
        #expect(latexList("$$  \n x \n  $$") == ["x"])
        #expect(latexList(#"\( x \)"#) == ["x"])
    }
}
