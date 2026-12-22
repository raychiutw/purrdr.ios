import PurrdrCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// agent 文字的 markdown(行為規格 F5.10)。全寬、內容層、不用 Liquid Glass。
struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    /// iOS 第一段文字 VoiceOver 開頭念的作者(「Agent:」,#768 起依段落朗讀)。
    var authorPrefix: String?
    /// iOS 每段文字的 accessibility identifier。
    var paragraphIdentifier: String?

    /// 解析結果由呼叫端給(對話列表用時間軸的快取,同一則文字只解析一次)。
    init(blocks: [MarkdownBlock], authorPrefix: String? = nil, paragraphIdentifier: String? = nil) {
        self.blocks = blocks
        self.authorPrefix = authorPrefix
        self.paragraphIdentifier = paragraphIdentifier
    }

    /// 有程式碼區塊或表格(含引言裡的)。
    var hasStructuredBlocks: Bool {
        func structured(_ block: MarkdownBlock) -> Bool {
            switch block {
            case .code, .table: true
            case .quote(let inner): inner.contains(where: structured)
            case .paragraph, .heading, .list, .rule: false
            }
        }
        return blocks.contains(where: structured)
    }

    /// 有可點的主機路徑(#229):合併成一個元素時 iOS 27 不再把文字裡的連結交給 VoiceOver 與 UI 測試(#251)。
    var hasHostPaths: Bool {
        func inline(_ items: [MarkdownInline]) -> Bool {
            items.contains { item in
                switch item {
                case .hostPath: true
                case .strong(let children), .emphasis(let children), .link(let children, _): inline(children)
                case .text, .code, .math: false
                }
            }
        }
        func mentions(_ block: MarkdownBlock) -> Bool {
            switch block {
            case .paragraph(let items), .heading(_, let items): inline(items)
            case .list(_, _, let items): items.contains(where: inline)
            case .quote(let inner): inner.contains(where: mentions)
            case .rule, .code, .table: false
            }
        }
        return blocks.contains(where: mentions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            #if canImport(UIKit)
            // 連續文字併成一個 UITextView(#768):跨段選取、拷貝為 Markdown;程式碼、表格、引用、水平線照舊。
            ForEach(Array(Markdown.segments(blocks).enumerated()), id: \.offset) { index, segment in
                switch segment {
                case .text(let textBlocks):
                    MarkdownTextSegmentView(
                        document: MarkdownTextDocument(blocks: textBlocks, mathFailure: MathTypesetting.failureReason),
                        authorPrefix: index == 0 ? authorPrefix : nil,
                        accessibilityIdentifier: paragraphIdentifier,
                        inBubble: true)
                        .chatBubble(.agent)
                        .bubbleWidthLimit(.agent)
                case .block(let block):
                    BlockView(block: block)
                }
            }
            #else
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                BlockView(block: block)
            }
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 表格、引用裡的連結與按鈕:綠色字用 `accent-text`。
        .tint(.palette(.accentText))
    }
}

/// 訊息選單(#1523):對話列表由 UIKit 呈現(`messageMenuInList`),其他畫面(Subagent 等)在訊息上掛同一組項目。
/// 項目規則只在核心的 `ChatListMenuPlan.messageItems`。
struct MessageMenu: ViewModifier {
    let plainText: String
    @Environment(\.messageMenuInList) private var inList
    @Environment(\.quoteReply) private var quoteReply
    @Environment(\.agentMessageMarkdown) private var messageMarkdown

    func body(content: Content) -> some View {
        // 其他畫面(Subagent 等)沒有輸入框:沒注入 `quoteReply` 就沒有回覆。
        let items = ChatListMenuPlan.messageItems(plainText: plainText, canReply: quoteReply != nil && messageMarkdown != nil, canSelectText: false)
        if inList || items.isEmpty {
            content
        } else {
            content.contextMenu {
                ForEach(items, id: \.self) { item in
                    switch item {
                    case .reply:
                        Button("Reply", systemImage: "arrowshape.turn.up.left") {
                            if let messageMarkdown { quoteReply?.quote(messageMarkdown) }
                        }
                    case .shareMessage: ShareLink(item: plainText)
                    case .copyMessage: Button("Copy Message", systemImage: "document.on.document") { Clipboard.copy(plainText) }
                    case .selectMessage, .details, .revealInFiles, .copyPath, .copyContent, .share, .copyOutput, .copyCommand, .cancelSending:
                        EmptyView()  // 這些不是訊息的項目(`ChatListMenuPlan.messageItems` 不會給)
                    }
                }
            }
        }
    }
}

extension View {
    func messageMenu(plainText: String) -> some View { modifier(MessageMenu(plainText: plainText)) }
}

private struct BlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .paragraph(let inlines):
            ParagraphView(inlines: inlines)
        case .heading(let level, let inlines):
            InlineText(inlines)
                .font(.purrdr(.heading(level: level)))
                .accessibilityAddTraits(.isHeader)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered ? "\(start + index)." : "•")
                            .monospacedDigit()
                            .foregroundStyle(.palette(.inkSecondary))
                        InlineText(item)
                    }
                }
            }
        case .quote(let blocks):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.palette(.quoteBar))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                        BlockView(block: block)
                    }
                }
                .foregroundStyle(.palette(.inkSecondary))
            }
        case .rule:
            Divider()
        case .code(let language, let text):
            #if canImport(UIKit)
            if MermaidRender.isMermaid(language: language) {
                MermaidBlockView(source: text)
                    .blockTextAnchor(text)
            } else {
                CodeBlockView(language: language, code: text)
                    .blockTextAnchor(text)
            }
            #else
            CodeBlockView(language: language, code: text)
            #endif
        case .table(let table):
            #if canImport(UIKit)
            TableView(table: table)
                .blockTextAnchor(MessagePlainText.make(blocks: [block]), monospaced: false)
            #else
            TableView(table: table)
            #endif
        }
    }
}

/// 段落:區塊數學式(#770)獨立成一塊,其餘文字照舊。
private struct ParagraphView: View {
    let inlines: [MarkdownInline]

    var body: some View {
        let groups = Markdown.groupingDisplayMath(inlines)
        if groups.count == 1, case .inlines(let only) = groups[0] {
            InlineText(only)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    switch group {
                    case .inlines(let items): ParagraphText(inlines: items)
                    case .displayMath(let latex):
                        #if canImport(UIKit)
                        MathBlockView(latex: latex).blockTextAnchor("$$\(latex)$$")
                        #else
                        MathBlockView(latex: latex)
                        #endif
                    }
                }
            }
        }
    }
}

/// 段落裡的一段文字:iOS 用合併文字元件(行內數學式在裡面換成附件),其他平台照舊。
private struct ParagraphText: View {
    let inlines: [MarkdownInline]

    var body: some View {
        #if canImport(UIKit)
        MarkdownTextSegmentView(
            document: MarkdownTextDocument(blocks: [.paragraph(inlines)], mathFailure: MathTypesetting.failureReason),
            authorPrefix: nil, accessibilityIdentifier: nil, inBubble: false)
        #else
        InlineText(inlines)
        #endif
    }
}

/// 行內文字：連結只會是 http(s)(解析時已過濾)與主機路徑(#229);行內 code 用等寬字加中性淡底(#351;原型的 `.md code`)。
struct InlineText: View {
    let inlines: [MarkdownInline]

    init(_ inlines: [MarkdownInline]) {
        self.inlines = inlines
    }

    var body: some View {
        Text(Self.attributed(inlines))
            .textSelection(.enabled)
            // 連結顏色跟 tint 走，也就是主色(ADR-0011)。
            .fixedSize(horizontal: false, vertical: true)
    }

    static func attributed(_ inlines: [MarkdownInline], bold: Bool = false, italic: Bool = false) -> AttributedString {
        var result = AttributedString()
        for inline in inlines {
            switch inline {
            case .text(let text):
                var run = AttributedString(text)
                run.inlinePresentationIntent = intent(bold: bold, italic: italic)
                result += run
            case .math(let latex, let display):
                // 暫以原始碼顯示;合併文字元件(#768)換上 MathAttachment。
                var run = AttributedString(display ? "$$\(latex)$$" : "$\(latex)$")
                run.inlinePresentationIntent = intent(bold: bold, italic: italic).union(.code)
                result += run
            case .code(let code):
                var run = AttributedString(code)
                run.inlinePresentationIntent = intent(bold: bold, italic: italic).union(.code)
                run.backgroundColor = .palette(.surfaceRaised)
                result += run
            case .strong(let children):
                result += attributed(children, bold: true, italic: italic)
            case .emphasis(let children):
                result += attributed(children, bold: bold, italic: true)
            case .link(let children, let url):
                var run = attributed(children, bold: bold, italic: italic)
                run.link = URL(string: url)
                run.underlineStyle = .single
                result += run
            case .hostPath(let children, let path):
                // 點了由 `AgentMessageView` 的 openURL 攔下，在 app 內開(#229)。
                var run = attributed(children, bold: bold, italic: italic)
                run.link = HostPathMention.linkURL(for: path)
                run.underlineStyle = .single
                result += run
            }
        }
        return result
    }

    private static func intent(bold: Bool, italic: Bool) -> InlinePresentationIntent {
        var intent: InlinePresentationIntent = []
        if bold { intent.insert(.stronglyEmphasized) }
        if italic { intent.insert(.emphasized) }
        return intent
    }
}

/// 程式碼區塊：等寬、跟隨 Dynamic Type、**永不換行**而是在自己的容器內橫捲、可選取;頂列語言 + 複製鈕。
struct CodeBlockView: View {
    let language: String?
    let code: String
    @State private var copied: String?
    /// 上色結果;只在 `code` 沒變時採用,串流中內容變了就先顯示原文,字型不變所以版面不跳動。
    @State private var highlighted: HighlightedCode?
    @State private var isPreviewing = false

    private struct HighlightedCode {
        var code: String
        var text: AttributedString
    }

    private var displayText: AttributedString {
        if let highlighted, highlighted.code == code { return highlighted.text }
        return AttributedString(code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? String(localized: "Code"))
                    .font(.caption)
                    .foregroundStyle(.palette(.inkSecondary))
                Spacer()
                #if canImport(UIKit)
                if HTMLPreviewEligibility.canPreview(language: language, code: code) {
                    Button("Preview") { isPreviewing = true }
                        .font(.caption)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("conversation.code.preview")
                }
                #endif
                // 空的區塊不提供複製：複製空字串會清空剪貼簿(R-V04)。
                if !code.isEmpty {
                    Button {
                        Clipboard.copy(Self.copyText(code))
                        copied = code
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            if copied == code { copied = nil }
                        }
                    } label: {
                        Label(copied == code ? "Copied" : "Copy Code", systemImage: copied == code ? "checkmark" : "document.on.document")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("conversation.code.copy")
                }
            }
            .padding(.leading, 12)
            Divider()
            ScrollView(.horizontal) {
                Text(displayText)
                    .font(.purrdr(.codeBlock))
                    .fixedSize(horizontal: true, vertical: false)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .accessibilityIdentifier("conversation.code")
            .task(id: HighlightRequest(language: language, code: code)) {
                let outcome = await CodeHighlighter.shared.highlight(language: language, code: code)
                guard case .highlighted(let segments) = outcome else {
                    highlighted = nil
                    return
                }
                highlighted = HighlightedCode(code: code, text: Self.attributed(segments))
            }
        }
        .background(.palette(.surfaceRaised), in: ContentFrame.shape)
        .clipShape(ContentFrame.shape)
        .overlay(ContentFrame.shape.strokeBorder(.palette(.separator)))
        #if canImport(UIKit)
        .fullScreenCover(isPresented: $isPreviewing) { HTMLPreviewSheet(html: code).interruptionTask() }
        #endif
    }

    private struct HighlightRequest: Equatable {
        var language: String?
        var code: String
    }

    private static func attributed(_ segments: [CodeHighlightSegment]) -> AttributedString {
        var result = AttributedString()
        for segment in segments {
            var run = AttributedString(segment.text)
            if let kind = segment.kind { run.foregroundColor = CodeSyntaxPalette.color(for: kind) }
            result += run
        }
        return result
    }

    /// 複製的程式碼去掉結尾換行、CRLF 轉 LF。
    static func copyText(_ code: String) -> String {
        var text = code.replacingOccurrences(of: "\r\n", with: "\n")
        while text.hasSuffix("\n") { text.removeLast() }
        return text
    }
}

/// GFM 表格：逐欄對齊;寬於螢幕時在自己的容器內橫捲(頁面永不橫捲)。
struct TableView: View {
    let table: MarkdownTable
    /// 框的寬度:表格至少撐滿框，更寬才在框內橫捲。
    @State private var frameWidth: CGFloat = 0

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.header.enumerated()), id: \.offset) { column, cell in
                        InlineText(cell)
                            .font(.footnote.bold())
                            .foregroundStyle(.palette(.inkSecondary))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: frameAlignment(column))
                            .background(.palette(.surfaceRaised))
                            .accessibilityAddTraits(.isHeader)
                            .gridColumnAlignment(alignment(column))
                    }
                }
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    Divider()
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                            InlineText(cell)
                                .font(.footnote.monospacedDigit())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: frameAlignment(column))
                        }
                    }
                }
            }
            .frame(minWidth: frameWidth, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { frameWidth = $0 }
        .clipShape(ContentFrame.shape)
        .overlay(ContentFrame.shape.strokeBorder(.palette(.separator)))
        .accessibilityIdentifier("conversation.table")
    }

    private func frameAlignment(_ column: Int) -> Alignment {
        guard column < table.alignments.count else { return .leading }
        switch table.alignments[column] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func alignment(_ column: Int) -> HorizontalAlignment {
        guard column < table.alignments.count else { return .leading }
        switch table.alignments[column] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

/// 表格與程式碼區塊共用的圓角框(#351):12pt 圓角加分隔線描邊。
enum ContentFrame {
    static let shape = RoundedRectangle(cornerRadius: 12)
}

/// 系統剪貼簿。
enum Clipboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
