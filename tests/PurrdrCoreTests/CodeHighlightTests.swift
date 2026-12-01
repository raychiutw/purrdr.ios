import Foundation
import PurrdrCore
import Testing

/// 程式碼上色的純邏輯(#769)。
@Suite("程式碼上色")
struct CodeHighlightTests {
    private func segments(_ source: String, _ html: String) -> [CodeHighlightSegment]? {
        guard case .highlighted(let segments) = CodeHighlight.outcome(source: source, html: html) else { return nil }
        return segments
    }

    @Test("關鍵字與數字上色,其餘維持預設色")
    func coloursKeywordAndNumber() {
        let result = segments(
            "let x = 1",
            #"<span class="hljs-keyword">let</span> x = <span class="hljs-number">1</span>"#)
        #expect(result == [
            CodeHighlightSegment(text: "let", kind: .keyword),
            CodeHighlightSegment(text: " x = ", kind: nil),
            CodeHighlightSegment(text: "1", kind: .number),
        ])
    }

    @Test("HTML 跳脫字元還原成原文")
    func decodesEntities() {
        let source = #"a < b && "s" 'c'"#
        let html = #"a &lt; b &amp;&amp; <span class="hljs-string">&quot;s&quot;</span> <span class="hljs-string">&#x27;c&#39;</span>"#
        let result = segments(source, html)
        #expect(result?.map(\.text).joined() == source)
        #expect(result?.contains(CodeHighlightSegment(text: #""s""#, kind: .string)) == true)
    }

    @Test("巢狀的子範圍沿用外層顏色,相鄰同色合併")
    func nestedSpanInheritsParentColour() {
        let result = segments(
            #""a ${x}" y"#,
            #"<span class="hljs-string">"a <span class="hljs-subst">${x}</span>"</span> y"#)
        #expect(result == [
            CodeHighlightSegment(text: #""a ${x}""#, kind: .string),
            CodeHighlightSegment(text: " y", kind: nil),
        ])
    }

    @Test("title 依子種類分成型別與函式")
    func titleSplitsIntoTypeAndFunction() {
        let result = segments(
            "class A f",
            #"class <span class="hljs-title class_">A</span> <span class="hljs-title function_">f</span>"#)
        #expect(result?.compactMap(\.kind) == [.type, .function])
    }

    @Test("多個 class 與 built_in、attr 對應到種類")
    func mapsCommonScopes() {
        #expect(segments("print", #"<span class="hljs-built_in">print</span>"#)?.first?.kind == .builtIn)
        #expect(segments("id", #"<span class="hljs-attr">id</span>"#)?.first?.kind == .attribute)
        #expect(segments("// c", #"<span class="hljs-comment">// c</span>"#)?.first?.kind == .comment)
        #expect(segments("nil", #"<span class="hljs-literal">nil</span>"#)?.first?.kind == .literal)
    }

    @Test("認不得的 class 不上色")
    func unknownScopeStaysDefault() {
        #expect(segments("a", #"<span class="hljs-punctuation">a</span>"#) == [CodeHighlightSegment(text: "a", kind: nil)])
    }

    @Test("中文與表情符號原樣保留")
    func keepsUnicode() {
        let source = "// 😀 好\nx"
        let result = segments(source, "<span class=\"hljs-comment\">// 😀 好</span>\nx")
        #expect(result?.map(\.text).joined() == source)
    }

    @Test("還原的文字與原始碼不同就視為失敗,不上色")
    func mismatchFallsBackToPlain() {
        #expect(CodeHighlight.outcome(source: "let x", html: #"<span class="hljs-keyword">var</span> x"#) == .plain(.failed))
    }

    @Test("標籤不成對或有未知標籤就視為失敗")
    func malformedHtmlFallsBackToPlain() {
        #expect(CodeHighlight.outcome(source: "a", html: "a</span>") == .plain(.failed))
        #expect(CodeHighlight.outcome(source: "a", html: #"<span class="hljs-keyword">a"#) == .plain(.failed))
        #expect(CodeHighlight.outcome(source: "a", html: "<b>a</b>") == .plain(.failed))
    }

    @Test("語言名稱:只取第一個詞、轉小寫、去掉 language- 前綴")
    func normalizesLanguage() {
        #expect(CodeHighlight.normalizedLanguage("Swift") == "swift")
        #expect(CodeHighlight.normalizedLanguage("js title=\"a.js\"") == "js")
        #expect(CodeHighlight.normalizedLanguage("language-python") == "python")
        #expect(CodeHighlight.normalizedLanguage("  ") == nil)
        #expect(CodeHighlight.normalizedLanguage(nil) == nil)
    }

    @Test("沒有語言或太長就不送去上色")
    func skipReasons() {
        #expect(CodeHighlight.skipReason(language: nil, text: "x") == .noLanguage)
        #expect(CodeHighlight.skipReason(language: "", text: "x") == .noLanguage)
        #expect(CodeHighlight.skipReason(language: "swift", text: String(repeating: "a", count: CodeHighlight.maxCharacters + 1)) == .tooLarge)
        #expect(CodeHighlight.skipReason(language: "swift", text: "let x = 1") == nil)
        #expect(CodeHighlight.skipReason(language: "swift", text: String(repeating: "a", count: CodeHighlight.maxCharacters)) == nil)
    }
}
