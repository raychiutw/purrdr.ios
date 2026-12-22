import Foundation

/// agent 訊息依顯示方式分段(#768):相鄰的段落、標題、清單併成一個文字元件,其餘區塊各自顯示。
/// 聊天泡泡範圍(#1559)也就是這個分段:`.text` 在 Agent 泡泡內,`.block` 在泡泡外。
public enum MarkdownSegment: Sendable, Equatable {
    case text([MarkdownBlock])
    case block(MarkdownBlock)

}

extension Markdown {
    /// 把區塊分成文字段與各自顯示的區塊。
    public static func segments(_ blocks: [MarkdownBlock]) -> [MarkdownSegment] {
        var segments: [MarkdownSegment] = []
        var pendingText: [MarkdownBlock] = []
        func flushText() {
            guard !pendingText.isEmpty else { return }
            segments.append(.text(pendingText))
            pendingText = []
        }
        for block in blocks {
            switch block {
            case .paragraph(let inlines) where inlines.contains(where: \.isDisplayMath):
                // 段落裡的文字照樣是文字段,只有區塊數學式自成一塊(#1559:泡泡只包文字)。
                for group in groupingDisplayMath(inlines) {
                    switch group {
                    case .inlines(let items):
                        pendingText.append(.paragraph(items))
                    case .displayMath(let latex):
                        flushText()
                        segments.append(.block(.paragraph([.math(latex: latex, display: true)])))
                    }
                }
            case .paragraph, .heading, .list:
                pendingText.append(block)
            case .quote, .rule, .code, .table:
                flushText()
                segments.append(.block(block))
            }
        }
        flushText()
        return segments
    }
}

/// 一段連續文字的顯示內容(#768):一個文字元件顯示的字串、樣式範圍與段落,範圍一律以 UTF-16 計(對應 `NSRange`)。
public struct MarkdownTextDocument: Sendable, Equatable {
    public struct Style: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let strong = Style(rawValue: 1 << 0)
        public static let emphasis = Style(rawValue: 1 << 1)
        public static let code = Style(rawValue: 1 << 2)
    }

    public enum Target: Sendable, Equatable {
        case link(String)
        case hostPath(String)
        case math(latex: String, display: Bool)

        var isMath: Bool {
            if case .math = self { return true }
            return false
        }
    }

    public struct Run: Sendable, Equatable {
        public var range: Range<Int>
        public var style: Style
        public var target: Target?

        public init(range: Range<Int>, style: Style, target: Target?) {
            self.range = range
            self.style = style
            self.target = target
        }
    }

    public enum ParagraphKind: Sendable, Equatable {
        case paragraph
        case heading(level: Int)
        /// `continuesList`:下一段是同一個清單的項目(段距較小,拷貝時只隔一個換行)。
        case listItem(continuesList: Bool)
    }

    public struct Paragraph: Sendable, Equatable {
        /// 整段(含清單記號,不含段尾換行)。
        public var range: Range<Int>
        /// 內容開始處(清單記號之後)。
        public var contentStart: Int
        public var kind: ParagraphKind
        /// VoiceOver 念的文字。
        public var accessibilityText: String
        /// 選取從內容開頭之前開始時,拷貝要加上的 Markdown 記號(`## `、`- `、`3. `)。
        var markdownPrefix: String
    }

    /// 段內換行:文字元件以 `\n` 分段落樣式,段內的換行要用不分段的 U+2028。
    static let lineSeparator: Character = "\u{2028}"

    public private(set) var text = ""
    public private(set) var runs: [Run] = []
    public private(set) var paragraphs: [Paragraph] = []
    /// 有換成附件的數學式(外觀變了要重排圖片)。
    public var containsMath: Bool { runs.contains { $0.target?.isMath == true } }
    private var length = 0
    /// 排不了版的數學式(LaTeX):文字裡留原始碼,不換成附件。
    private var unsupportedMath: Set<String> = []

    /// 數學式在文字裡是一個附件字元,畫面層換成排好的圖。
    static let attachmentCharacter = "\u{FFFC}"

    /// `mathFailure`:排不了版的數學式回傳原因,文字裡改留原始碼(預設全都排得了)。
    public init(blocks: [MarkdownBlock], mathFailure: (String) -> String? = { _ in nil }) {
        unsupportedMath = Set(Self.mathSources(in: blocks).filter { mathFailure($0) != nil })
        for block in blocks {
            switch block {
            case .paragraph(let inlines):
                appendParagraph(inlines, kind: .paragraph, marker: nil, markdownPrefix: "")
            case .heading(let level, let inlines):
                appendParagraph(inlines, kind: .heading(level: level), marker: nil, markdownPrefix: String(repeating: "#", count: max(1, level)) + " ")
            case .list(let ordered, let start, let items):
                for (index, item) in items.enumerated() {
                    let marker = ordered ? "\(start + index)." : "•"
                    appendParagraph(
                        item, kind: .listItem(continuesList: index < items.count - 1), marker: marker,
                        markdownPrefix: ordered ? "\(start + index). " : "- ")
                }
            case .quote, .rule, .code, .table:
                continue
            }
        }
    }

    private mutating func appendText(_ piece: String) {
        text += piece
        length += piece.utf16.count
    }

    private mutating func appendParagraph(_ inlines: [MarkdownInline], kind: ParagraphKind, marker: String?, markdownPrefix: String) {
        if !paragraphs.isEmpty { appendText("\n") }
        let start = length
        if let marker { appendText(marker + "\t") }
        let contentStart = length
        appendInlines(inlines, style: [], target: nil)
        let paragraphText = String(text.utf16.dropFirst(start)) ?? ""
        let spoken = spokenText(paragraphText, paragraphStart: start)
        paragraphs.append(Paragraph(range: start..<length, contentStart: contentStart, kind: kind, accessibilityText: spoken, markdownPrefix: markdownPrefix))
    }

    private mutating func appendInlines(_ inlines: [MarkdownInline], style: Style, target: Target?) {
        for inline in inlines {
            switch inline {
            case .text(let content):
                appendRun(content.replacingOccurrences(of: "\n", with: String(Self.lineSeparator)), style: style, target: target)
            case .code(let content):
                appendRun(content, style: style.union(.code), target: target)
            case .strong(let children):
                appendInlines(children, style: style.union(.strong), target: target)
            case .emphasis(let children):
                appendInlines(children, style: style.union(.emphasis), target: target)
            case .link(let children, let url):
                appendInlines(children, style: style, target: .link(url))
            case .hostPath(let children, let path):
                appendInlines(children, style: style, target: .hostPath(path))
            case .math(let latex, let display):
                if unsupportedMath.contains(latex) {
                    appendRun(Self.mathSource(latex: latex, display: display), style: style.union(.code), target: target)
                } else {
                    appendRun(Self.attachmentCharacter, style: style, target: .math(latex: latex, display: display))
                }
            }
        }
    }

    static func mathSource(latex: String, display: Bool) -> String {
        display ? "$$" + latex + "$$" : "$" + latex + "$"
    }

    /// 區塊裡所有數學式的 LaTeX(含粗體、連結裡的)。
    private static func mathSources(in blocks: [MarkdownBlock]) -> [String] {
        func collect(_ inlines: [MarkdownInline]) -> [String] {
            inlines.flatMap { inline -> [String] in
                switch inline {
                case .math(let latex, _): [latex]
                case .strong(let children), .emphasis(let children), .link(let children, _), .hostPath(let children, _): collect(children)
                case .text, .code: []
                }
            }
        }
        return blocks.flatMap { block -> [String] in
            switch block {
            case .paragraph(let inlines), .heading(_, let inlines): collect(inlines)
            case .list(_, _, let items): items.flatMap(collect)
            case .quote, .rule, .code, .table: []
            }
        }
    }

    /// VoiceOver 念的段落文字:附件字元念成 LaTeX,tab 與段內換行還原。
    private func spokenText(_ paragraphText: String, paragraphStart: Int) -> String {
        var latexes = runs.filter { $0.range.lowerBound >= paragraphStart }.compactMap { run -> String? in
            if case .math(let latex, _)? = run.target { return latex }
            return nil
        }[...]
        var spoken = ""
        for character in paragraphText {
            if String(character) == Self.attachmentCharacter, let latex = latexes.popFirst() {
                spoken += latex
            } else {
                spoken.append(character)
            }
        }
        return spoken.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: String(Self.lineSeparator), with: "\n")
    }

    private mutating func appendRun(_ content: String, style: Style, target: Target?) {
        guard !content.isEmpty else { return }
        let start = length
        appendText(content)
        if let last = runs.last, last.range.upperBound == start, last.style == style, last.target == target, target?.isMath != true {
            runs[runs.count - 1].range = last.range.lowerBound..<length
        } else {
            runs.append(Run(range: start..<length, style: style, target: target))
        }
    }

    // MARK: - 拷貝為 Markdown

    /// 選取範圍轉回 Markdown(「拷貝為 Markdown」)。
    public func markdown(in range: Range<Int>) -> String {
        var output = ""
        var previous: Paragraph?
        for paragraph in paragraphs where paragraph.range.overlaps(range) || (paragraph.range.isEmpty && range.contains(paragraph.range.lowerBound)) {
            let content = inlineMarkdown(in: max(range.lowerBound, paragraph.contentStart)..<min(range.upperBound, paragraph.range.upperBound))
            guard !content.isEmpty else { continue }
            if let previous {
                output += previous.kind == .listItem(continuesList: true) ? "\n" : "\n\n"
            }
            if range.lowerBound <= paragraph.contentStart { output += paragraph.markdownPrefix }
            output += content
            previous = paragraph
        }
        return output
    }

    private struct Piece {
        var text: String
        var style: Style
        var target: Target?
    }

    private func inlineMarkdown(in range: Range<Int>) -> String {
        guard !range.isEmpty else { return "" }
        let pieces = runs.compactMap { run -> Piece? in
            let clipped = run.range.clamped(to: range)
            guard !clipped.isEmpty else { return nil }
            let piece: String
            if case .math(let latex, let display)? = run.target {
                piece = Self.mathSource(latex: latex, display: display)
            } else {
                piece = substring(clipped).replacingOccurrences(of: String(Self.lineSeparator), with: "\n")
            }
            return Piece(text: piece, style: run.style, target: run.target)
        }
        var output = ""
        var index = 0
        while index < pieces.count {
            let target = pieces[index].target
            var inner = ""
            while index < pieces.count, pieces[index].target == target {
                inner += Self.emphasized(pieces[index])
                index += 1
            }
            if case .link(let url) = target {
                output += "[\(inner)](\(url))"
            } else {
                output += inner
            }
        }
        return output
    }

    private func substring(_ range: Range<Int>) -> String {
        let utf16 = text.utf16
        let start = utf16.index(utf16.startIndex, offsetBy: range.lowerBound)
        let end = utf16.index(start, offsetBy: range.count)
        return String(utf16[start..<end]) ?? ""
    }

    /// 行內記號包住文字;前後空白留在記號外,`** b**` 不是合法的粗體。
    private static func emphasized(_ piece: Piece) -> String {
        var core = piece.text
        if piece.style.contains(.code) {
            let fence = String(repeating: "`", count: longestBacktickRun(in: core) + 1)
            let padding = core.hasPrefix("`") || core.hasSuffix("`") ? " " : ""
            core = fence + padding + core + padding + fence
        }
        let marker = (piece.style.contains(.strong) ? "**" : "") + (piece.style.contains(.emphasis) ? "*" : "")
        guard !marker.isEmpty else { return core }
        let leading = core.prefix(while: \.isWhitespace)
        let afterLeading = core.dropFirst(leading.count)
        let trailingCount = afterLeading.reversed().prefix(while: \.isWhitespace).count
        let body = afterLeading.dropLast(trailingCount)
        guard !body.isEmpty else { return core }
        return String(leading) + marker + String(body) + marker + String(afterLeading.suffix(trailingCount))
    }

    private static func longestBacktickRun(in text: String) -> Int {
        var longest = 0
        var current = 0
        for character in text {
            current = character == "`" ? current + 1 : 0
            longest = max(longest, current)
        }
        return longest
    }
}

/// 段落行內內容依區塊數學式分組(#770)。
public enum MarkdownInlineGroup: Sendable, Equatable {
    case inlines([MarkdownInline])
    case displayMath(String)
}

extension Markdown {
    /// 把段落的行內內容在區塊數學式處切開。
    public static func groupingDisplayMath(_ inlines: [MarkdownInline]) -> [MarkdownInlineGroup] {
        var groups: [MarkdownInlineGroup] = []
        var pending: [MarkdownInline] = []
        var hasDisplay = false
        func flush(isLast: Bool) {
            if hasDisplay {
                if case .text(let text)? = pending.last, !isLast { pending[pending.count - 1] = .text(text.droppingTrailingWhitespace()) }
                if case .text(let text)? = pending.first, groups.last != nil { pending[0] = .text(text.trimmingLeadingWhitespace()) }
            }
            pending.removeAll { $0 == .text("") }
            if !pending.isEmpty { groups.append(.inlines(pending)) }
            pending = []
        }
        for inline in inlines {
            if case .math(let latex, true) = inline {
                hasDisplay = true
                flush(isLast: false)
                groups.append(.displayMath(latex))
            } else {
                pending.append(inline)
            }
        }
        flush(isLast: true)
        return hasDisplay ? groups : [.inlines(inlines)]
    }
}

private extension String {
    func droppingTrailingWhitespace() -> String {
        String(reversed().drop(while: \.isWhitespace).reversed())
    }

    func trimmingLeadingWhitespace() -> String {
        String(drop(while: \.isWhitespace))
    }
}

extension MarkdownInline {
    /// 段落最外層的區塊數學式。
    var isDisplayMath: Bool {
        if case .math(_, true) = self { return true }
        return false
    }
}
