#if canImport(UIKit)
import PurrdrCore
import PurrdrDesign
import SwiftUI
import UIKit

/// 一段連續文字(段落、標題、清單)併成一個 `UITextView`(#768,ADR-0014 更新 2026-12-01):可以跨段選取,選單多「拷貝為 Markdown」。
/// 分段與 Markdown 對應在核心的 `MarkdownTextDocument`,這裡只把它套到 UIKit。
struct MarkdownTextSegmentView: UIViewRepresentable {
    let document: MarkdownTextDocument
    /// 第一段 VoiceOver 開頭念的作者(「Agent:」);其他段不念。
    var authorPrefix: String?
    var accessibilityIdentifier: String?
    /// 在 Agent 泡泡裡:行內程式碼底用 `surface-inset`,寬度依文字(泡泡跟著文字寬)。
    var inBubble: Bool
    @Environment(\.agentMessageMarkdown) private var messageMarkdown

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MarkdownSegmentTextView {
        // iOS 16 起預設就是 TextKit 2;不碰 `layoutManager`,免得退回 TextKit 1。
        let view = MarkdownSegmentTextView(frame: .zero, textContainer: nil)
        view.configureForReading()
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MarkdownSegmentTextView, context: Context) {
        let openURL = context.environment.openURL
        context.coordinator.document = document
        context.coordinator.openURL = openURL
        view.openURL = openURL
        view.authorPrefix = authorPrefix
        // 訊息文字(有訊息原文):長按交給訊息選單(#1523),點兩下照舊選取。
        view.leavesLongPressToMessageMenu = messageMarkdown != nil
        view.paragraphIdentifier = accessibilityIdentifier
        view.isInBubble = inBubble
        let category = UIContentSizeCategory(context.environment.dynamicTypeSize)
        view.show(document, category: category)
    }

    /// 只依寬度回答高度:同一寬度與字級一定得到同一高度,列表的位移補償才不會被文字元件的探問擾動。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarkdownSegmentTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? UIView.layoutFittingExpandedSize.width
        let fitted = uiView.readingSize(forWidth: width, shrinkWrap: inBubble)
        if inBubble { return CGSize(width: min(fitted.width, width), height: fitted.height) }
        return CGSize(width: proposal.width ?? fitted.width, height: fitted.height)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var document: MarkdownTextDocument?
        var openURL: OpenURLAction?

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            // 交給 SwiftUI 的 openURL:主機路徑由 `AgentMessageView` 在 app 內開,其他照系統。
            guard let openURL else { return defaultAction }
            return UIAction { _ in openURL(url) }
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let document, range.length > 0 else { return UIMenu(children: suggestedActions) }
            let selection = range.location..<(range.location + range.length)
            let copyMarkdown = UIAction(title: String(localized: "Copy as Markdown"), image: UIImage(systemName: "doc.text")) { _ in
                Clipboard.copy(document.markdown(in: selection))
            }
            // 緊接在系統的「拷貝」那組後面(第一頁看得到),不放到最後一頁(#830)。
            var children = suggestedActions
            let editGroup = children.firstIndex { ($0 as? UIMenu)?.identifier == .standardEdit }
            let next = editGroup.map { $0 + 1 } ?? children.endIndex
            children.insert(copyMarkdown, at: next)
            return UIMenu(children: children)
        }
    }
}

/// 使用者訊息的文字(#1526):與 Agent 回覆同一個文字元件,可選取其中一段;文字原樣顯示(不當 Markdown),
/// 指令(`/名稱`、`$名稱`)以粗體標示。長按交給訊息選單,點兩下照舊選取。
struct UserMessageTextView: UIViewRepresentable {
    let text: String
    /// 要標示的指令範圍(UTF-16,對應 `text`)。
    var commandRanges: [NSRange] = []
    /// 動作由文字元件提供(泡泡是 `.contain`);`.combine` 時為 false。
    var providesActions = true

    func makeUIView(context: Context) -> MarkdownSegmentTextView {
        let view = MarkdownSegmentTextView(frame: .zero, textContainer: nil)
        view.configureForReading()
        view.leavesLongPressToMessageMenu = true
        view.textTint = ChatBubbleKind.user.tint.uiColor
        return view
    }

    func updateUIView(_ view: MarkdownSegmentTextView, context: Context) {
        view.providesMessageActions = providesActions
        view.showPlain(text, commandRanges: commandRanges, category: UIContentSizeCategory(context.environment.dynamicTypeSize))
    }

    /// 泡泡依文字寬度:短訊息不撐成滿版,長訊息最多用到可用寬。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarkdownSegmentTextView, context: Context) -> CGSize? {
        let available = proposal.width ?? UIView.layoutFittingExpandedSize.width
        let size = uiView.readingSize(forWidth: available, shrinkWrap: true)
        return CGSize(width: min(size.width, available), height: size.height)
    }
}

/// 不可編輯、可選取、不自己捲動;內距歸零(#766 原型的 tuned 設定),TextKit 2。
/// VoiceOver 依段落朗讀:每段一個元素,段內的連結與主機路徑各自一個可點的元素。
final class MarkdownSegmentTextView: UITextView {
    private let selectionMenu = SelectionMenuPresenter()
    var openURL: OpenURLAction?
    /// 連結與選取範圍的顏色;使用者泡泡(綠底)換成泡泡上的字色。
    var textTint: UIColor = PaletteColor.accentText.uiColor {
        didSet { tintColorDidChange() }
    }
    /// 在泡泡裡(決定行內程式碼的底色)。這個類別只能用 `init(frame:textContainer:)` 建立
    /// (`SegmentTextViewInitGuardTests`):`init(usingTextLayoutManager:)` 不執行屬性初值。
    var isInBubble = true
    /// 長按不進入文字選取(#1523):由外層(列表或 SwiftUI)的訊息選單接手;點兩下與拖曳把手的選取不受影響。
    var leavesLongPressToMessageMenu = false
    var authorPrefix: String? {
        didSet { if oldValue != authorPrefix { cachedElements = nil } }
    }
    var paragraphIdentifier: String? {
        didSet { if oldValue != paragraphIdentifier { cachedElements = nil } }
    }
    private var shownDocument: MarkdownTextDocument?
    private var shownCategory: UIContentSizeCategory?
    private var shownStyle: UIUserInterfaceStyle?
    private var cachedElements: [Any]?
    private var elementsWidth: CGFloat = 0

    /// 不是輸入元件:連結色與拷貝的選取範圍跟著 tint。
    override var tintColor: UIColor! {
        get { textTint }
        set { super.tintColor = newValue }
    }

    func configureForReading() {
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        isAccessibilityElement = false
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // 數學式附件是依外觀烘焙的圖,深淺色切換要重排。
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: MarkdownSegmentTextView, _: UITraitCollection) in
            if let document = view.shownDocument, let category = view.shownCategory { view.show(document, category: category) }
        }
    }

    func show(_ document: MarkdownTextDocument, category: UIContentSizeCategory) {
        let style = traitCollection.userInterfaceStyle
        guard document != shownDocument || category != shownCategory || (document.containsMath && style != shownStyle) else { return }
        shownDocument = document
        shownCategory = category
        shownStyle = style
        let traits = traitCollection.modifyingTraits { $0.preferredContentSizeCategory = category }
        apply(MarkdownTextAttributes.attributedString(for: document, traits: traits, codeBackground: .appInlineCode(inBubble: isInBubble)))
    }

    /// 套用要顯示的文字,`show` 與 `showPlain` 共用。最後一行含 text style 的 leading,SwiftUI 的 `Text` 不含(#877):
    /// 畫面高度扣掉它(`readingSize`),文字段上緣與下緣的留白才相同,程式碼區塊、表格上下的間距才相等。
    private func apply(_ text: NSAttributedString) {
        attributedText = text
        trailingSpace = Self.trailingLeading(of: text)
        fitContainerHeight()
        cachedElements = nil
    }

    /// 輔助使用動作(回覆、複製、選擇、分享,#1526):由所在的列表 cell 提供(清單來自 `ChatListMenuPlan.messageItems`),不在這裡另寫一份。
    /// 使用者訊息:泡泡合併成一個元素(`.combine`)時動作由 SwiftUI 層提供(`UserBubbleView.actionOwner`),這裡不再給,免得重複。
    var providesMessageActions = true

    var messageActions: [UIAccessibilityCustomAction] { (enclosingCell as? ChatListCell)?.messageActions ?? [] }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { shownPlain != nil ? (providesMessageActions ? messageActions : nil) : super.accessibilityCustomActions }
        set { super.accessibilityCustomActions = newValue }
    }

    private var shownPlain: (text: String, ranges: [NSRange], category: UIContentSizeCategory)?

    /// 使用者訊息的純文字顯示(#1526):內容不經 Markdown,指令範圍用粗體;VoiceOver 整則一個元素(外層泡泡再合併作者與時間)。
    func showPlain(_ text: String, commandRanges: [NSRange], category: UIContentSizeCategory) {
        if let shown = shownPlain, shown.text == text, shown.ranges == commandRanges, shown.category == category { return }
        shownPlain = (text, commandRanges, category)
        shownDocument = nil
        let traits = traitCollection.modifyingTraits { $0.preferredContentSizeCategory = category }
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let style = NSMutableParagraphStyle()
        style.lineBreakStrategy = .standard
        let result = NSMutableAttributedString(
            string: text, attributes: [.font: body, .foregroundColor: ChatBubbleKind.user.ink.uiColor, .paragraphStyle: style])
        let length = (text as NSString).length
        // 指令:綠泡泡上沒有看得清楚的另一個顏色,以粗體標示(#1559)。
        let bold = body.fontDescriptor.withSymbolicTraits(body.fontDescriptor.symbolicTraits.union(.traitBold))
            .map { UIFont(descriptor: $0, size: body.pointSize) } ?? body
        for range in commandRanges where NSMaxRange(range) <= length {
            result.addAttribute(.font, value: bold, range: range)
        }
        apply(result)
        isAccessibilityElement = true
        accessibilityLabel = text
        accessibilityTraits = .staticText
        invalidateIntrinsicContentSize()
    }

    /// 畫面上佔的大小:扣掉最後一行的 leading(見 `show`)。`sizeThatFits` 已進位到像素,扣完不再進位(不用整點,免得多出最多 1pt 的底部留白)。
    /// `shrinkWrap`:寬度只取文字實際用到的(不超過 `width`),給依文字寬度的泡泡用;預設佔滿給的寬度。
    func readingSize(forWidth width: CGFloat, shrinkWrap: Bool = false) -> CGSize {
        var fittedWidth = width
        if shrinkWrap, attributedText.length > 0 {
            let used = attributedText.boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).width
            fittedWidth = min(width, ceil(used) + 1)
        }
        let fitted = sizeThatFits(CGSize(width: fittedWidth, height: .greatestFiniteMagnitude))
        return CGSize(width: shrinkWrap ? fittedWidth : ceil(fitted.width), height: max(fitted.height - trailingSpace, 0))
    }

    /// 最後一行字底之下、行片段之內的留白(text style 的 leading)。
    private var trailingSpace: CGFloat = 0

    /// 最後一個字的字型 leading(負值不算:AX 字級的那一行本來就只佔 `lineHeight`)。
    /// 最後是附件(數學式)時不扣:那一行的高度由附件決定,扣了可能切到圖。
    static func trailingLeading(of text: NSAttributedString) -> CGFloat {
        guard text.length > 0 else { return 0 }
        let attributes = text.attributes(at: text.length - 1, effectiveRange: nil)
        guard attributes[.attachment] == nil, let font = attributes[.font] as? UIFont else { return 0 }
        return max(font.leading, 0)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UILongPressGestureRecognizer, blocksLongPress(at: gestureRecognizer.location(in: self)) { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// 長按落在一般文字上才擋(交給訊息選單);落在連結或主機路徑上照舊(連結預覽與選單)。
    func blocksLongPress(at point: CGPoint) -> Bool {
        guard leavesLongPressToMessageMenu else { return false }
        return !isLink(at: point)
    }

    /// 選取這個點上的字(訊息選單的「選擇」,#1524;效果等同點兩下):選到詞,沒有詞(標點、空白)就選最近的一個字。
    func selectWord(at point: CGPoint) {
        guard attributedText.length > 0, let position = closestPosition(to: point) else { return }
        var range = tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: UITextDirection.storage(.forward))
            ?? tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: UITextDirection.storage(.backward))
        if range == nil {
            if let end = self.position(from: position, offset: 1) {
                range = textRange(from: position, to: end)
            } else if let start = self.position(from: position, offset: -1) {
                range = textRange(from: start, to: position)
            }
        }
        guard let range else { return }
        _ = becomeFirstResponder()
        selectedTextRange = range
        selectionMenu.present(for: self)
    }

    private func isLink(at point: CGPoint) -> Bool {
        guard attributedText.length > 0 else { return false }
        let adjusted = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        guard let position = closestPosition(to: adjusted) else { return false }
        let offset = self.offset(from: beginningOfDocument, to: position)
        // 游標位置落在字與字之間:前後兩個字元任一個是連結,而且點在那個字的範圍內才算。
        for index in [offset - 1, offset] where index >= 0 && index < attributedText.length {
            guard attributedText.attribute(.link, at: index, effectiveRange: nil) != nil else { continue }
            guard let start = self.position(from: beginningOfDocument, offset: index),
                  let end = self.position(from: beginningOfDocument, offset: index + 1),
                  let range = textRange(from: start, to: end) else { continue }
            if selectionRects(for: range).contains(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }) { return true }
        }
        return false
    }

    /// 唯讀的 UITextView 在有選取時不給「全選」;跨好幾段選取要它(#768、#830),還沒全選就提供。
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(selectAll(_:)) { return selectedRange.length < (text as NSString).length }
        return super.canPerformAction(action, withSender: sender)
    }

    /// 畫面比內容矮了最後一行的 leading:text container 要高出這一段,最後一行才排得進去
    /// (UITextView 讓 container 跟著畫面高度,負的內距不算)。
    private func fitContainerHeight() {
        let height = bounds.height + trailingSpace
        if textContainer.size.height < height { textContainer.size.height = height }
    }

    /// 探問大小時 `UITextView` 暫時改文字容器、再重設成 `bounds`,之後不一定有 `layoutSubviews`;少了加回的 leading,
    /// 最後一行整行不排(#1559)。探問完就補回來。
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let fitted = super.sizeThatFits(size)
        fitContainerHeight()
        return fitted
    }

    override func layoutSubviews() {
        fitContainerHeight()
        super.layoutSubviews()
        fitContainerHeight()
        if bounds.width != elementsWidth { cachedElements = nil }
    }

    override var accessibilityElements: [Any]? {
        get {
            if let cachedElements { return cachedElements }
            let elements = makeAccessibilityElements()
            cachedElements = elements
            elementsWidth = bounds.width
            return elements
        }
        set { cachedElements = newValue }
    }

    private func makeAccessibilityElements() -> [Any] {
        guard let document = shownDocument else { return [] }
        var elements: [Any] = []
        for (index, paragraph) in document.paragraphs.enumerated() {
            let element = MessageParagraphElement(accessibilityContainer: self)
            if index == 0, let authorPrefix {
                element.accessibilityLabel = "\(authorPrefix) \(paragraph.accessibilityText)"
            } else {
                element.accessibilityLabel = paragraph.accessibilityText
            }
            element.accessibilityTraits = paragraph.kind.isHeading ? [.staticText, .header] : .staticText
            element.accessibilityIdentifier = paragraphIdentifier
            element.accessibilityFrameInContainerSpace = rect(for: paragraph.range)
            elements.append(element)
            for link in MarkdownTextAttributes.links(in: paragraph, of: document) {
                let linkElement = MarkdownLinkAccessibilityElement(accessibilityContainer: self)
                linkElement.accessibilityLabel = link.label
                linkElement.accessibilityTraits = .link
                linkElement.accessibilityFrameInContainerSpace = rect(for: link.range)
                linkElement.activate = { [weak self] in self?.openURL?(link.url) }
                elements.append(linkElement)
            }
        }
        return elements
    }

    /// 範圍在這個視圖座標中的外框(多行時是各行的聯集)。
    private func rect(for range: Range<Int>) -> CGRect {
        guard let start = position(from: beginningOfDocument, offset: range.lowerBound),
              let end = position(from: start, offset: range.count),
              let spannedRange = textRange(from: start, to: end) else { return .zero }
        let rects = selectionRects(for: spannedRange).map(\.rect).filter { !$0.isEmpty }
        return rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) }
    }
}

/// 段落的 VoiceOver 元素:輔助使用動作每次向文字元件要(列表 cell 重用時跟著換)。
final class MessageParagraphElement: UIAccessibilityElement {
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { (accessibilityContainer as? MarkdownSegmentTextView)?.messageActions }
        set {}
    }
}

/// VoiceOver 點兩下或 UI 測試點擊連結元素時開啟。
final class MarkdownLinkAccessibilityElement: UIAccessibilityElement {
    var activate: @MainActor () -> Void = {}

    override func accessibilityActivate() -> Bool {
        activate()
        return true
    }
}

extension MarkdownTextDocument.ParagraphKind {
    var isHeading: Bool {
        if case .heading = self { return true }
        return false
    }
}

/// `MarkdownTextDocument` 轉成 `NSAttributedString`:字型與段距照原本 SwiftUI 版(`MarkdownView`)。
enum MarkdownTextAttributes {
    /// 區塊之間 10pt、同一清單的項目之間 4pt(原本的 VStack 間距)。
    static let blockSpacing: CGFloat = 10
    static let listItemSpacing: CGFloat = 4
    /// 清單記號與內容的間距(原本的 HStack 間距)。
    static let markerSpacing: CGFloat = 6

    struct Link {
        var range: Range<Int>
        var label: String
        var url: URL
    }

    @MainActor
    static func attributedString(
        for document: MarkdownTextDocument, traits: UITraitCollection, codeBackground: UIColor = .appInlineCode(inBubble: true)
    ) -> NSAttributedString {
        let bodyFont = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let ink = PaletteColor.onBubbleAgent.uiColor
        let result = NSMutableAttributedString(
            string: document.text, attributes: [.font: bodyFont, .foregroundColor: ink])
        let listIndents = listIndents(for: document, font: bodyFont)

        for (index, paragraph) in document.paragraphs.enumerated() {
            let style = NSMutableParagraphStyle()
            style.lineBreakStrategy = .standard
            let paragraphFont: UIFont
            switch paragraph.kind {
            case .heading(let level):
                paragraphFont = headingFont(level: level, traits: traits)
                style.paragraphSpacing = blockSpacing
            case .listItem(let continuesList):
                paragraphFont = bodyFont
                let indent = listIndents[index] ?? 0
                style.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
                style.defaultTabInterval = indent
                style.headIndent = indent
                style.paragraphSpacing = continuesList ? listItemSpacing : blockSpacing
            case .paragraph:
                paragraphFont = bodyFont
                style.paragraphSpacing = blockSpacing
            }
            // 段尾換行一起套,段距才算在這一段。
            let styledUpperBound = min(paragraph.range.upperBound + 1, document.text.utf16.count)
            let paragraphRange = NSRange(location: paragraph.range.lowerBound, length: styledUpperBound - paragraph.range.lowerBound)
            result.addAttributes([.paragraphStyle: style, .font: paragraphFont], range: paragraphRange)
        }

        for run in document.runs {
            let range = NSRange(location: run.range.lowerBound, length: run.range.count)
            let baseFont = result.attribute(.font, at: run.range.lowerBound, effectiveRange: nil) as? UIFont ?? bodyFont
            result.addAttribute(.font, value: font(baseFont, style: run.style), range: range)
            if run.style.contains(.code) {
                result.addAttribute(.backgroundColor, value: codeBackground, range: range)
            }
            if let url = run.target.flatMap(url(for:)) {
                result.addAttributes([.link: url, .underlineStyle: NSUnderlineStyle.single.rawValue], range: range)
            }
            if case .math(let latex, let display)? = run.target,
               let attachment = MathAttachment.make(latex: latex, display: display, font: baseFont, color: ink, traits: traits) {
                result.addAttributes(
                    [.attachment: attachment, .purrdrMathSource: MathTypesetting.source(latex: latex, display: display)], range: range)
            }
        }
        return result
    }

    /// 段落裡可點的範圍(同一目標相鄰的樣式片段合成一個)。
    static func links(in paragraph: MarkdownTextDocument.Paragraph, of document: MarkdownTextDocument) -> [Link] {
        var links: [Link] = []
        var lastTarget: MarkdownTextDocument.Target?
        for run in document.runs where paragraph.range.contains(run.range.lowerBound) {
            guard let target = run.target, let url = url(for: target) else {
                lastTarget = nil
                continue
            }
            let label = substring(document.text, run.range)
            if lastTarget == target, let last = links.last, last.range.upperBound == run.range.lowerBound {
                links[links.count - 1].range = last.range.lowerBound..<run.range.upperBound
                links[links.count - 1].label += label
            } else {
                links.append(Link(range: run.range, label: label, url: url))
            }
            lastTarget = target
        }
        return links
    }

    private static func url(for target: MarkdownTextDocument.Target) -> URL? {
        switch target {
        case .link(let address): URL(string: address)
        case .hostPath(let path): HostPathMention.linkURL(for: path)
        case .math: nil
        }
    }

    private static func substring(_ text: String, _ range: Range<Int>) -> String {
        (text as NSString).substring(with: NSRange(location: range.lowerBound, length: range.count))
    }

    private static func headingFont(level: Int, traits: UITraitCollection) -> UIFont {
        UIFont.purrdr(.heading(level: level), compatibleWith: traits)
    }

    /// 行內程式碼從周圍文字的字型衍生等寬(#877):保留 text style 的 leading,整行都是程式碼的那一行才不會比內文矮。
    private static func font(_ base: UIFont, style: MarkdownTextDocument.Style) -> UIFont {
        var traits = base.fontDescriptor.symbolicTraits
        if style.contains(.strong) { traits.insert(.traitBold) }
        if style.contains(.emphasis) { traits.insert(.traitItalic) }
        var font = base
        if traits != base.fontDescriptor.symbolicTraits, let descriptor = base.fontDescriptor.withSymbolicTraits(traits) {
            font = UIFont(descriptor: descriptor, size: base.pointSize)
        }
        return style.contains(.code) ? font.purrdrMonospaced : font
    }

    /// 同一個清單的項目用同一個縮排(最寬的記號加間距),內容才對齊。
    private static func listIndents(for document: MarkdownTextDocument, font: UIFont) -> [Int: CGFloat] {
        var indents: [Int: CGFloat] = [:]
        var currentList: [Int] = []
        var widestMarker: CGFloat = 0
        for (index, paragraph) in document.paragraphs.enumerated() {
            guard case .listItem(let continuesList) = paragraph.kind else { continue }
            let marker = substring(document.text, paragraph.range.lowerBound..<max(paragraph.range.lowerBound, paragraph.contentStart - 1))
            widestMarker = max(widestMarker, ceil((marker as NSString).size(withAttributes: [.font: font]).width))
            currentList.append(index)
            if !continuesList {
                for item in currentList { indents[item] = widestMarker + markerSpacing }
                currentList = []
                widestMarker = 0
            }
        }
        return indents
    }
}
#endif
