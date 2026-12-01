import Foundation

/// agent 訊息依顯示方式分段(#768):相鄰的段落、標題、清單併成一個文字元件,其餘區塊各自顯示。
public enum MarkdownSegment: Sendable, Equatable {
    case text([MarkdownBlock])
    case block(MarkdownBlock)
}

extension Markdown {
    /// 把區塊分成文字段與各自顯示的區塊。
    public static func segments(_ blocks: [MarkdownBlock]) -> [MarkdownSegment] {
        []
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
    }

    public private(set) var text = ""
    public private(set) var runs: [Run] = []
    public private(set) var paragraphs: [Paragraph] = []

    public init(blocks: [MarkdownBlock]) {}

    /// 選取範圍轉回 Markdown(「拷貝為 Markdown」)。
    public func markdown(in range: Range<Int>) -> String {
        ""
    }
}
