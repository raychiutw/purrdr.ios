import Foundation
import PurrdrCore
import Testing

/// 連續文字併成一個文字元件(#768):哪些區塊併成一段、顯示文字與 Markdown 之間的對應。
@Suite("Markdown 連續文字")
struct MarkdownTextDocumentTests {
    @Test("段落、標題、清單相鄰就併成一段;程式碼、表格、引用、水平線各自一段")
    func groupsConsecutiveTextBlocks() {
        let blocks = Markdown.parse("""
        ## 計畫
        先跑測試。

        - 一
        - 二

        ```swift
        let x = 1
        ```
        接著改程式。

        | A |
        |---|
        | 1 |

        > 引用

        ---
        最後一段。
        """)

        let segments = Markdown.segments(blocks)

        #expect(segments == [
            .text([
                .heading(level: 2, [.text("計畫")]),
                .paragraph([.text("先跑測試。")]),
                .list(ordered: false, start: 1, items: [[.text("一")], [.text("二")]]),
            ]),
            .block(.code(language: "swift", text: "let x = 1")),
            .text([.paragraph([.text("接著改程式。")])]),
            .block(.table(MarkdownTable(alignments: [.leading], header: [[.text("A")]], rows: [[[.text("1")]]]))),
            .block(.quote([.paragraph([.text("引用")])])),
            .block(.rule),
            .text([.paragraph([.text("最後一段。")])]),
        ])
    }

    @Test("顯示文字:一段一行,清單項目是記號加 tab,段內換行用 U+2028")
    func displayText() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("""
        ## Plan
        Run **tests**
        now

        3. a
        4. b
        """))

        #expect(document.text == "Plan\nRun tests\u{2028}now\n3.\ta\n4.\tb")
        #expect(document.paragraphs.map(\.accessibilityText) == ["Plan", "Run tests\nnow", "3. a", "4. b"])
        #expect(document.paragraphs.map(\.kind) == [
            .heading(level: 2), .paragraph, .listItem(continuesList: true), .listItem(continuesList: false),
        ])
    }

    @Test("樣式與連結的範圍以 UTF-16 計")
    func runsUseUTF16Offsets() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("🐱 **貓** [看](https://example.com/a) `x`"))

        #expect(document.runs == [
            .init(range: 0..<3, style: [], target: nil),
            .init(range: 3..<4, style: [.strong], target: nil),
            .init(range: 4..<5, style: [], target: nil),
            .init(range: 5..<6, style: [], target: .link("https://example.com/a")),
            .init(range: 6..<7, style: [], target: nil),
            .init(range: 7..<8, style: [.code], target: nil),
        ])
    }

    @Test("主機路徑是可點的目標")
    func hostPathTarget() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("Open /Users/demo/a.swift now"))

        #expect(document.runs.contains(.init(range: 5..<24, style: [], target: .hostPath("/Users/demo/a.swift"))))
    }

    @Test("全選拷貝為 Markdown:標題、粗體、段內換行、清單起始號都保留")
    func copiesWholeDocumentAsMarkdown() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("""
        ## Plan
        Run **tests**
        now

        3. a
        4. *b*
        """))

        #expect(document.markdown(in: 0..<document.text.utf16.count) == "## Plan\n\nRun **tests**\nnow\n\n3. a\n4. *b*")
    }

    @Test("跨段選取:從段落中間開始不加段落記號,選到下一段開頭就帶清單記號")
    func copiesSelectionAcrossParagraphs() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("""
        Run **tests** now

        3. alpha
        4. beta
        """))
        // 「Run tests now\n3.\talpha\n4.\tbeta」:從 tests 的 "ts" 選到 alpha 的 "al"。
        let selection = 7..<19

        #expect(document.markdown(in: selection) == "**ts** now\n\n3. al")
    }

    @Test("選取從清單項目文字中間開始:不帶記號")
    func selectionInsideListItemOmitsMarker() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("- alpha\n- beta"))
        // 「•\talpha\n•\tbeta」
        #expect(document.markdown(in: 3..<14) == "lpha\n- beta")
    }

    @Test("連結、行內 code、主機路徑拷貝回原本的寫法")
    func copiesLinksCodeAndPaths() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("See [RFC 4180](https://example.com/rfc) and `foo()` in `/Users/demo/a.swift`."))

        #expect(document.markdown(in: 0..<document.text.utf16.count)
            == "See [RFC 4180](https://example.com/rfc) and `foo()` in `/Users/demo/a.swift`.")
    }

    @Test("粗體的選取邊界落在空白:空白放在記號外面")
    func emphasisKeepsWhitespaceOutsideMarkers() {
        let document = MarkdownTextDocument(blocks: [.paragraph([.text("a "), .strong([.text("b c")]), .text(" d")])])
        // 「a b c d」:選「b 」(b 與後面的空白都是粗體裡的字)
        #expect(document.markdown(in: 2..<4) == "**b** ")
    }

    @Test("相鄰同樣式的片段合成一段:拷貝不會出現 `****`")
    func adjacentRunsWithSameStyleMerge() {
        let document = MarkdownTextDocument(blocks: [.paragraph([.strong([.text("a")]), .strong([.text("b")]), .text("c"), .text("d")])])

        #expect(document.runs == [.init(range: 0..<2, style: [.strong], target: nil), .init(range: 2..<4, style: [], target: nil)])
        #expect(document.markdown(in: 0..<4) == "**ab**cd")
    }

    @Test("只選到段落之間的換行:沒有內容")
    func selectingOnlySeparatorIsEmpty() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("one\n\ntwo"))

        #expect(document.markdown(in: 3..<4) == "")
    }

    @Test("只選到清單記號:沒有內容,也不輸出記號")
    func selectingOnlyListMarkerIsEmpty() {
        let document = MarkdownTextDocument(blocks: Markdown.parse("- alpha\n- beta"))
        // 「•\talpha\n•\tbeta」:選第一項的「alpha」加第二項的「•\t」
        #expect(document.markdown(in: 2..<10) == "- alpha")
    }
}
