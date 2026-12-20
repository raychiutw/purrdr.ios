import Foundation

/// 訊息的純文字(#1523):只留畫面上看得到的字。「複製」與「分享」共用,是唯一的轉換規則。
///
/// - 段落、標題、引用只留文字,清單保留項目符號或編號。
/// - 程式碼區塊只留內容;Mermaid 本來就是原始碼。
/// - 表格每列一行,欄位以 Tab 分隔。
/// - 數學式放原始碼(行內 `$…$`、區塊 `$$…$$`),連結留顯示文字。
/// - Markdown 圖片與水平線不輸出。
public enum MessagePlainText {
    public static func make(markdown: String) -> String {
        make(blocks: Markdown.parse(markdown))
    }

    /// 使用者訊息(#1526):只有使用者打的字(主機排好的 `uploads` 文字,不含上傳路徑與圖片),原樣不當 Markdown 轉換。
    public static func make(user bubble: UserBubble) -> String {
        bubble.displayText
    }

    public static func make(blocks: [MarkdownBlock]) -> String {
        blocks.map(text(of:)).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func text(of block: MarkdownBlock) -> String {
        switch block {
        case .paragraph(let inlines), .heading(_, let inlines):
            return text(of: inlines)
        case .list(let ordered, let start, let items):
            return items.enumerated().map { index, item in
                (ordered ? "\(start + index). " : "• ") + text(of: item)
            }.joined(separator: "\n")
        case .quote(let blocks):
            return make(blocks: blocks)
        case .rule:
            return ""
        case .code(_, let text):
            return text
        case .table(let table):
            return ([table.header] + table.rows).map { row in
                row.map { text(of: $0) }.joined(separator: "\t")
            }.joined(separator: "\n")
        }
    }

    private static func text(of inlines: [MarkdownInline]) -> String {
        var result = ""
        for (index, inline) in inlines.enumerated() {
            switch inline {
            case .text(let text):
                // `![說明](網址)` 是圖片:連結的文字與前面的 `!` 一起略過。
                if text.hasSuffix("!"), index + 1 < inlines.count, case .link = inlines[index + 1] {
                    result += text.dropLast()
                } else {
                    result += text
                }
            case .code(let code):
                result += code
            case .strong(let children), .emphasis(let children):
                result += Self.text(of: children)
            case .link(let children, _):
                if index > 0, case .text(let previous) = inlines[index - 1], previous.hasSuffix("!") { continue }
                result += Self.text(of: children)
            case .hostPath(let children, _):
                result += Self.text(of: children)
            case .math(let latex, let display):
                result += display ? "$$\(latex)$$" : "$\(latex)$"
            }
        }
        return result
    }
}
