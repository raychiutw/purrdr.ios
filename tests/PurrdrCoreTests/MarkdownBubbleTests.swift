import Testing
@testable import PurrdrCore

/// Agent 訊息的泡泡範圍(#1559):連續文字段各自一個泡泡;程式碼區塊、表格、引用、水平線與區塊數學式在泡泡外。
/// 工具步驟與卡片不是訊息的 Markdown,不經這條規則(畫面上沒有泡泡由 iOS 的 `ChatBubbleLayoutTests` 驗)。
@Suite("聊天泡泡範圍")
struct MarkdownBubbleTests {
    /// 每一段寫成「泡泡」或「外」加段內區塊的種類。
    private func layout(_ markdown: String) -> [String] {
        Markdown.segments(Markdown.parse(markdown)).map { segment in
            switch segment {
            case .text(let blocks): "泡泡:" + blocks.map(Self.kind).joined(separator: "+")
            case .block(let block): "外:" + Self.kind(block)
            }
        }
    }

    private static func kind(_ block: MarkdownBlock) -> String {
        switch block {
        case .paragraph(let inlines):
            inlines.contains { if case .code = $0 { true } else { false } } ? "段落(行內碼)"
                : inlines.contains { if case .math(_, true) = $0 { true } else { false } } ? "區塊數學式" : "段落"
        case .heading: "標題"
        case .list: "清單"
        case .quote: "引用"
        case .rule: "水平線"
        case .code: "程式碼"
        case .table: "表格"
        }
    }

    @Test("泡泡只包文字", arguments: [
        ("只有一段。", ["泡泡:段落"]),
        ("## 標題\n\n內文\n\n- 一\n- 二", ["泡泡:標題+段落+清單"]),
        ("改這裡:\n\n```swift\nlet x = 1\n```\n\n好了。", ["泡泡:段落", "外:程式碼", "泡泡:段落"]),
        ("前\n\n| A |\n|---|\n| 1 |\n\n> 引用\n\n後", ["泡泡:段落", "外:表格", "外:引用", "泡泡:段落"]),
        ("前\n\n---\n\n後", ["泡泡:段落", "外:水平線", "泡泡:段落"]),
        ("跑 `swift test` 就好。", ["泡泡:段落(行內碼)"]),
        ("前文\n\n結果 $$x$$ 如上", ["泡泡:段落+段落", "外:區塊數學式", "泡泡:段落"]),
        ("```\nonly code\n```", ["外:程式碼"]),
        ("| A |\n|---|\n| 1 |", ["外:表格"]),
        ("", []),
    ])
    func bubbleRange(markdown: String, expected: [String]) {
        #expect(layout(markdown) == expected)
    }

    @Test("只有工具步驟或卡片的輪次沒有泡泡:沒有任何 Agent 文字項目")
    func toolOnlyTurnHasNoBubble() {
        let items = Conversation.items(from: [
            TranscriptMessage(id: "a", role: .assistant, date: nil, parts: [
                .toolCall(id: "t1", name: "Bash", input: "ls", path: nil),
                .toolCall(id: "t2", name: "Write", input: "notes.csv", path: "/notes.csv"),
            ]),
            TranscriptMessage(id: "r", role: .user, date: nil, parts: [
                .toolResult(callID: "t1", text: "ok", isError: false),
                .toolResult(callID: "t2", text: "ok", isError: false),
            ]),
        ])
        #expect(!items.isEmpty)
        #expect(!items.contains { if case .agentText = $0 { true } else { false } })
    }
}
