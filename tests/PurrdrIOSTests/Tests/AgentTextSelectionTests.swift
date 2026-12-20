#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 聊天列表裡 Agent 訊息的連續文字(#768)要收得到文字互動(#830):點在文字上的觸控落在文字元件本身,
/// 長按與點兩下才會叫出選取與編輯選單(含「Copy as Markdown」)。
@Suite(.serialized)
@MainActor
struct AgentTextSelectionTests {
    static let layoutTests = ConversationLayoutTests()

    static func findTextViews(_ view: UIView) -> [MarkdownSegmentTextView] {
        var found: [MarkdownSegmentTextView] = []
        if let text = view as? MarkdownSegmentTextView { found.append(text) }
        for subview in view.subviews { found += findTextViews(subview) }
        return found
    }

    /// 由 hit test 結果往上找,是不是落在這個文字元件(或它自己的子視圖)上。
    static func isInside(_ hit: UIView?, _ target: UIView) -> Bool {
        var view = hit
        while let current = view {
            if current === target { return true }
            view = current.superview
        }
        return false
    }

    /// 開好聊天,回傳列表裡 Agent 訊息的文字元件與列表的 controller。
    func mountedText(
        markdown: String = "The export now writes **date, amount, note**, and notes are quoted.\n\nAll 7 tests pass, including the new `testQuotesCommas`.",
        userText: String? = nil
    ) async throws -> (ConversationLayoutTests.Mounted, MarkdownSegmentTextView, ChatListViewController) {
        let line = userText.map { ConversationLayoutTests.userLine(1, $0) } ?? ConversationLayoutTests.textLine(1, markdown)
        let needle = userText == nil ? "The export now writes" : "keep"
        let mounted = try await Self.layoutTests.open(window: [line], sceneActive: true)
        try await Self.layoutTests.waitForFollow(mounted)
        var textView: MarkdownSegmentTextView?
        for _ in 0..<300 {
            mounted.window.layoutIfNeeded()
            textView = Self.findTextViews(mounted.window).first { $0.text.contains(needle) && $0.window != nil }
            if textView != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let text = try #require(textView, "列表裡沒有 Agent 訊息的文字元件")
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let controller = try #require(DiagnosticRecorderIOSTests.controller(of: scroll))
        return (mounted, text, controller)
    }

    @Test("文字選取中(長按或點兩下之後放開手指):列表「點訊息區收起鍵盤」的點擊不能把選取收掉(#830)")
    func tapToDismissKeyboardKeepsTextSelection() async throws {
        let (mounted, text, controller) = try await mountedText()
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        var dismissals = 0
        controller.dismissKeyboardAction = { dismissals += 1 }

        // 沒有選取文字:點訊息區照常收起鍵盤(#329)。
        controller.perform(NSSelectorFromString("dismissKeyboard"))
        #expect(dismissals == 1)

        // 長按／點兩下選到文字後,文字元件是 first responder、有選取範圍;手指放開時,
        // 列表的點擊手勢(cancelsTouchesInView = false)同時辨識成功,不能把選取與編輯選單收掉。
        #expect(text.becomeFirstResponder(), "文字元件當不了 first responder")
        text.selectedRange = NSRange(location: 0, length: 10)
        controller.perform(NSSelectorFromString("dismissKeyboard"))
        #expect(dismissals == 1, "選取文字時點擊仍收起鍵盤,選取與編輯選單跟著消失")
        #expect(text.isFirstResponder)
    }

    @Test("唯讀訊息文字的編輯選單:還沒全選就有「全選」,「拷貝為 Markdown」緊接在拷貝那組後面(#830)")
    func editMenuOffersSelectAllAndCopyAsMarkdownUpFront() async throws {
        let (mounted, text, _) = try await mountedText()
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        _ = text.becomeFirstResponder()
        text.selectedRange = NSRange(location: 0, length: 5)
        #expect(text.canPerformAction(#selector(UIResponder.selectAll(_:)), withSender: nil), "部分選取時沒有「全選」")
        text.selectedRange = NSRange(location: 0, length: (text.text as NSString).length)
        #expect(!text.canPerformAction(#selector(UIResponder.selectAll(_:)), withSender: nil), "已經全選還給「全選」")

        let coordinator = try #require(text.delegate as? MarkdownTextSegmentView.Coordinator)
        let copy = UIAction(title: "Copy") { _ in }
        let lookUp = UIAction(title: "Look Up") { _ in }
        let suggested: [UIMenuElement] = [
            UIMenu(identifier: .standardEdit, options: .displayInline, children: [copy]),
            UIMenu(identifier: .lookup, options: .displayInline, children: [lookUp]),
        ]
        let menu = try #require(coordinator.textView(text, editMenuForTextIn: NSRange(location: 0, length: 5), suggestedActions: suggested))
        #expect(menu.children.map { ($0 as? UIMenu)?.identifier.rawValue ?? $0.title }
            == [UIMenu.Identifier.standardEdit.rawValue, "Copy as Markdown", UIMenu.Identifier.lookup.rawValue])
        #expect(!menu.children.contains { $0.title == "Quote" || $0.title == "Quote Message" }, "引用已由訊息選單的回覆取代(#1525)")
    }

    @Test("使用者訊息是可選取的文字:原樣顯示、指令上色、長按交給訊息選單、「選擇」選到那個字(#1526)")
    func userMessageIsSelectableText() async throws {
        let (mounted, text, controller) = try await mountedText(userText: "/deploy **keep** this")
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        #expect(text.text == "/deploy **keep** this", "使用者的字不當 Markdown 轉換")
        #expect(text.isSelectable && !text.isEditable)
        #expect(text.leavesLongPressToMessageMenu)
        // 指令上主色,其餘是一般文字色。
        let command = try #require(text.attributedText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor)
        let rest = try #require(text.attributedText.attribute(.foregroundColor, at: 12, effectiveRange: nil) as? UIColor)
        #expect(command != rest, "指令沒有上色")
        // 「選擇」選取長按位置的那個字。
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let word = (text.text as NSString).range(of: "this")
        let start = try #require(text.position(from: text.beginningOfDocument, offset: word.location))
        let end = try #require(text.position(from: start, offset: word.length))
        let wordRange = try #require(text.textRange(from: start, to: end))
        let rect = try #require(text.selectionRects(for: wordRange).first).rect
        controller.selectMessageText(at: text.convert(CGPoint(x: rect.midX, y: rect.midY), to: scroll))
        #expect(text.isFirstResponder)
        #expect((text.text as NSString).substring(with: text.selectedRange) == "this")
    }

    @Test("使用者訊息的泡泡依文字寬度:短訊息不撐成滿版,長訊息不超過可用寬(#1526)")
    func userBubbleWidthFollowsTheText() async throws {
        let (shortMounted, shortText, _) = try await mountedText(userText: "keep")
        defer { shortMounted.chat.cancel(); shortMounted.window.isHidden = true }
        let available = shortMounted.window.bounds.width
        #expect(shortText.frame.width < available / 2, "短訊息的文字寬 \(shortText.frame.width) 撐成接近滿版(可用 \(available))")
        let (longMounted, longText, _) = try await mountedText(userText: "keep " + String(repeating: "a long sentence that wraps ", count: 12))
        defer { longMounted.chat.cancel(); longMounted.window.isHidden = true }
        #expect(longText.frame.width <= longMounted.window.bounds.width)
        #expect(longText.frame.width > longMounted.window.bounds.width / 2, "長訊息沒有用到可用寬")
    }

    @Test("VoiceOver:Agent 回覆與使用者訊息都有「回覆、複製、選擇、分享」輔助使用動作,清單來自 messageItems(#1526)")
    func messageActionsForVoiceOver() async throws {
        let (agentMounted, agentText, _) = try await mountedText()
        let expected = ChatListMenuPlan.messageItems(plainText: "x", canReply: agentMounted.model.canReply).map(\.presentation.title)
        #expect(expected.contains("Copy Message") && expected.contains("Share"))
        defer { agentMounted.chat.cancel(); agentMounted.window.isHidden = true }
        let agentElement = try #require((agentText.accessibilityElements ?? []).first as? UIAccessibilityElement)
        #expect(agentElement.accessibilityCustomActions?.map(\.name) == expected)
        let (userMounted, userText, _) = try await mountedText(userText: "keep this")
        defer { userMounted.chat.cancel(); userMounted.window.isHidden = true }
        // 一則一個元素(.combine)時動作由 SwiftUI 層提供,UIKit 文字元件不再給一份,免得 VoiceOver 重複。
        #expect(UserBubbleView.actionOwner(hasAttachments: false) == .swiftUI)
        #expect(UserBubbleView.actionOwner(hasAttachments: true) == .uikit)
        #expect((userText.accessibilityCustomActions ?? []).isEmpty, "combine 時 UIKit 層不該再給動作 provides=\(userText.providesMessageActions) names=\(userText.accessibilityCustomActions?.map { $0.name } ?? [])")
        // .contain(有圖片或檔案)時文字元件是獨立元素,由 UIKit 層提供。
        userText.providesMessageActions = true
        #expect(userText.accessibilityCustomActions?.map(\.name) == expected)
    }

    @Test("使用者訊息的指令上色:`$skill` 與已知清單才上色,不是指令的不上色(#1526)")
    func commandRangesCoverSkillsAndKnownNames() {
        let text = "/go then $imagegen and /tmp/x and /grill"
        let ranges = UserBubbleView.commandRanges(in: text, known: ["$imagegen", "/grill"])
        let ns = text as NSString
        #expect(ranges.map { ns.substring(with: $0) } == ["/go", "$imagegen", "/grill"])
        #expect(UserBubbleView.commandRanges(in: "see /grill", known: []).isEmpty)
    }

    @Test("showPlain:超出文字長度的上色範圍被略過,不崩潰也不上色(#1526)")
    func outOfBoundsCommandRangesAreIgnored() {
        let view = MarkdownSegmentTextView(frame: .zero, textContainer: nil)
        view.configureForReading()
        view.showPlain("hello", commandRanges: [NSRange(location: 3, length: 10), NSRange(location: 0, length: 2)], category: .large)
        let color = { (i: Int) in view.attributedText.attribute(.foregroundColor, at: i, effectiveRange: nil) as? UIColor }
        #expect(color(0) != color(4), "合法範圍沒上色")
        #expect(color(3) == color(4), "越界範圍不該上色")
    }

    @Test("使用者訊息點兩下直接選取:文字元件有點兩下手勢且會啟動(#1526)")
    func userMessageDoubleTapSelects() async throws {
        let (mounted, text, _) = try await mountedText(userText: "keep this")
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let taps = (text.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }.filter { $0.numberOfTapsRequired == 2 }
        #expect(!taps.isEmpty, "找不到點兩下手勢")
        for tap in taps { #expect(text.gestureRecognizerShouldBegin(tap)) }
        #expect(text.isSelectable)
    }

    @Test("訊息文字的長按不進入文字選取,交給訊息選單(#1523);點兩下的選取不受影響")
    func longPressIsLeftToMessageMenu() async throws {
        let (mounted, text, _) = try await mountedText()
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        #expect(text.leavesLongPressToMessageMenu)
        let longPresses = (text.gestureRecognizers ?? []).compactMap { $0 as? UILongPressGestureRecognizer }
        #expect(!longPresses.isEmpty, "文字元件上找不到長按手勢,測試會空轉")
        // 一般文字上的長按:擋(交給訊息選單)。
        let plainStart = try #require(text.position(from: text.beginningOfDocument, offset: 0))
        let plainEnd = try #require(text.position(from: text.beginningOfDocument, offset: 3))
        let plainRange = try #require(text.textRange(from: plainStart, to: plainEnd))
        let plain = try #require(text.selectionRects(for: plainRange).first)
        #expect(text.blocksLongPress(at: CGPoint(x: plain.rect.midX, y: plain.rect.midY)))
        let taps = (text.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }.filter { $0.numberOfTapsRequired == 2 }
        #expect(!taps.isEmpty, "文字元件上找不到點兩下手勢,測試會空轉")
        for tap in taps { #expect(text.gestureRecognizerShouldBegin(tap)) }
    }

    @Test("長按連結不被擋(連結預覽與選單照舊),長按一般文字才交給訊息選單(#1523)")
    func longPressOnLinkIsNotBlocked() async throws {
        let (mounted, text, _) = try await mountedText(markdown: "The export now writes docs at [the guide](https://example.com/guide) today.")
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let ns = text.text as NSString
        let linkRange = ns.range(of: "the guide")
        let plainRange = ns.range(of: "export")
        func center(_ range: NSRange) throws -> CGPoint {
            let start = try #require(text.position(from: text.beginningOfDocument, offset: range.location))
            let end = try #require(text.position(from: text.beginningOfDocument, offset: range.location + range.length))
            let textRange = try #require(text.textRange(from: start, to: end))
            let rect = try #require(text.selectionRects(for: textRange).first).rect
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        #expect(!text.blocksLongPress(at: try center(linkRange)), "長按連結也被擋了")
        #expect(text.blocksLongPress(at: try center(plainRange)), "長按一般文字沒有交給訊息選單")
    }

    @Test("訊息選單的「選擇」:選取長按位置的那個字,文字元件成為 first responder(#1524)")
    func selectChoosesTheWordUnderThePress() async throws {
        let (mounted, text, controller) = try await mountedText()
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let word = (text.text as NSString).range(of: "export")
        let start = try #require(text.position(from: text.beginningOfDocument, offset: word.location))
        let end = try #require(text.position(from: text.beginningOfDocument, offset: word.location + word.length))
        let wordRange = try #require(text.textRange(from: start, to: end))
        let rect = try #require(text.selectionRects(for: wordRange).first).rect
        let point = text.convert(CGPoint(x: rect.midX, y: rect.midY), to: scroll)
        controller.selectMessageText(at: point)
        #expect(text.isFirstResponder)
        #expect((text.text as NSString).substring(with: text.selectedRange) == "export")
    }

    @Test("「選擇」按在程式碼區塊上:選取整個區塊的文字(#1524)")
    func selectOnCodeBlockSelectsWholeBlock() async throws {
        let (mounted, _, controller) = try await mountedText(markdown: "The export now writes this:\n\n```sh\nswift test\nswift build\n```")
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        mounted.window.layoutIfNeeded()
        let block = try #require(Self.findAnchors(mounted.window).first, "列表裡找不到程式碼區塊的登記點")
        #expect(block.blockText == "swift test\nswift build")
        let frame = block.convert(block.bounds, to: scroll)
        controller.selectMessageText(at: CGPoint(x: frame.midX, y: frame.midY))
        let overlay = try #require(Self.findOverlays(mounted.window).first, "沒有出現區塊選取")
        #expect(overlay.isFirstResponder)
        #expect((overlay.text as NSString).substring(with: overlay.selectedRange) == "swift test\nswift build")
        // 綁在區塊所在的 cell 上(跟著 cell 走、重用時一起收),不蓋在整個列表上;VoiceOver 不讀第二次。
        #expect(overlay.enclosingCell != nil, "區塊選取沒有綁在 cell 內")
        #expect(overlay.superview !== scroll)
        #expect(!overlay.isAccessibilityElement && overlay.accessibilityElementsHidden)
        // 捲動一開始就移除,不留殘影。
        controller.scrollViewWillBeginDragging(scroll)
        #expect(Self.findOverlays(mounted.window).isEmpty, "開始捲動後區塊選取還在")
    }

    @Test("「選擇」等選單收起才做:排進待辦不立刻選,選單結束後才選並叫出選單(#1524)")
    func selectWaitsForTheMenuToEnd() async throws {
        let (mounted, text, controller) = try await mountedText()
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let word = (text.text as NSString).range(of: "export")
        let start = try #require(text.position(from: text.beginningOfDocument, offset: word.location))
        let wordEnd = try #require(text.position(from: start, offset: word.length))
        let wordRange = try #require(text.textRange(from: start, to: wordEnd))
        let rect = try #require(text.selectionRects(for: wordRange).first).rect
        let point = text.convert(CGPoint(x: rect.midX, y: rect.midY), to: scroll)
        controller.requestSelectMessageText(at: point)
        #expect(!text.isFirstResponder, "選單還沒收起就選取了")
        controller.runPendingSelection()
        #expect((text.text as NSString).substring(with: text.selectedRange) == "export")
        controller.runPendingSelection()  // 只做一次
    }

    @Test("「選擇」按在訊息的空白處:選最近的文字,不是什麼都不做(#1524)")
    func selectOnBlankSpaceSelectsNearestText() async throws {
        let (mounted, text, controller) = try await mountedText()
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let frame = text.convert(text.bounds, to: scroll)
        // 文字元件右側外面(同一列、沒有字的地方)。
        controller.selectMessageText(at: CGPoint(x: scroll.bounds.maxX - 2, y: frame.minY + 4))
        #expect(text.isFirstResponder)
        #expect(text.selectedRange.length > 0)
    }

    @Test("區塊選取:成為不了 first responder 就不留殘影,回傳 nil(#1524)")
    func overlayThatCannotTakeFocusLeavesNothing() {
        let detached = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))  // 不在 window 內,becomeFirstResponder 一定失敗
        let overlay = BlockSelectionOverlay.show(text: "a", monospaced: true, over: detached.bounds, in: detached)
        #expect(overlay == nil)
        #expect(detached.subviews.isEmpty, "失敗後還留著 overlay")
    }

    @Test("區塊選取:cell 排版後區塊的位置或大小和記下的不同(旋轉、字級、列高變化…)就移除,條件收在 cell 一處(#1524)")
    func overlayIsRemovedWhenGeometryChanges() async throws {
        let (mounted, _, controller) = try await mountedText(markdown: "The export now writes this:\n\n```sh\nswift test\nswift build\n```")
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        mounted.window.layoutIfNeeded()
        let block = try #require(Self.findAnchors(mounted.window).first)
        let frame = block.convert(block.bounds, to: scroll)
        controller.selectMessageText(at: CGPoint(x: frame.midX, y: frame.midY))
        let overlay = try #require(Self.findOverlays(mounted.window).first)
        let cell = try #require(overlay.enclosingCell as? ChatListCell)
        // 幾何沒變:排版不移除。
        cell.setNeedsLayout()
        cell.layoutIfNeeded()
        #expect(!Self.findOverlays(mounted.window).isEmpty, "幾何沒變卻被移除")
        // 區塊的位置變了(記下的 frame 與 anchor 現在的不同)。
        overlay.recordedFrame = overlay.recordedFrame.offsetBy(dx: 0, dy: 9)
        cell.setNeedsLayout()
        cell.layoutIfNeeded()
        #expect(Self.findOverlays(mounted.window).isEmpty, "位置不同了 overlay 還在")
    }

    static func findOverlays(_ view: UIView) -> [BlockSelectionOverlay] {
        var found: [BlockSelectionOverlay] = []
        if let overlay = view as? BlockSelectionOverlay { found.append(overlay) }
        for subview in view.subviews { found += findOverlays(subview) }
        return found
    }

    static func findAnchors(_ view: UIView) -> [BlockTextAnchorView] {
        var found: [BlockTextAnchorView] = []
        if let anchor = view as? BlockTextAnchorView { found.append(anchor) }
        for subview in view.subviews { found += findAnchors(subview) }
        return found
    }

    @Test("沒有 standardEdit 那組時(系統選單項目不一樣):「拷貝為 Markdown」接在最後,不越界")
    func editMenuWithoutStandardEditGroupDoesNotCrash() async throws {
        let (mounted, text, _) = try await mountedText()
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let coordinator = try #require(text.delegate as? MarkdownTextSegmentView.Coordinator)
        let lookUp = UIAction(title: "Look Up") { _ in }
        let menu = try #require(coordinator.textView(
            text, editMenuForTextIn: NSRange(location: 0, length: 5), suggestedActions: [UIMenu(identifier: .lookup, options: .displayInline, children: [lookUp])]))
        #expect(menu.children.map { ($0 as? UIMenu)?.identifier.rawValue ?? $0.title }
            == [UIMenu.Identifier.lookup.rawValue, "Copy as Markdown"])
        let empty = try #require(coordinator.textView(text, editMenuForTextIn: NSRange(location: 0, length: 5), suggestedActions: []))
        #expect(empty.children.map(\.title) == ["Copy as Markdown"])
    }

    @Test("點在 Agent 訊息文字上:觸控落在文字元件,文字元件可選取")
    func touchesOnAgentTextReachTheTextView() async throws {
        let line = ConversationLayoutTests.textLine(1, "The export now writes **date, amount, note**, and notes are quoted.\n\nAll 7 tests pass, including the new `testQuotesCommas`.")
        let mounted = try await Self.layoutTests.open(window: [line], sceneActive: true)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await Self.layoutTests.waitForFollow(mounted)

        var textView: MarkdownSegmentTextView?
        for _ in 0..<300 {
            mounted.window.layoutIfNeeded()
            textView = Self.findTextViews(mounted.window).first { $0.text.contains("The export now writes") && $0.window != nil }
            if textView != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let text = try #require(textView, "列表裡沒有 Agent 訊息的文字元件")
        try await Task.sleep(for: .milliseconds(300))
        mounted.window.layoutIfNeeded()

        #expect(text.isSelectable)
        #expect(text.isUserInteractionEnabled)
        let point = text.convert(CGPoint(x: min(40, text.bounds.width / 2), y: min(10, text.bounds.height / 2)), to: mounted.window)
        let hit = mounted.window.hitTest(point, with: nil)
        #expect(Self.isInside(hit, text), "觸控落在 \(String(describing: hit.map { type(of: $0) })),不是文字元件")

        // 文字元件自己的選取互動(長按、點兩下)沒有被停用。
        let interactions = text.interactions.map { String(describing: type(of: $0)) }
        #expect(interactions.contains { $0.contains("TextInteraction") || $0.contains("TextSelection") }, "文字元件沒有選取互動:\(interactions)")
    }
}
#endif
