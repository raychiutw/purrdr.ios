#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrDesign
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 聊天泡泡(#1559):真正的聊天列表裡,文字段包在泡泡內(含內距),程式碼區塊、工具步驟與卡片在泡泡外。
@Suite(.serialized)
@MainActor
struct ChatBubbleLayoutTests {
    static let layoutTests = ConversationLayoutTests()

    static func find<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        var found: [T] = []
        if let match = view as? T { found.append(match) }
        for subview in view.subviews { found += find(type, in: subview) }
        return found
    }

    static let writeLine = #"{"type":"assistant","uuid":"00000000-0000-4000-8000-0000000e0001","timestamp":"2026-11-22T05:10:00Z","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Write","input":{"file_path":"/Users/demo/Projects/garden-journal/notes.csv","content":"a,b"}}]}}"#
    static let resultLine = #"{"type":"user","uuid":"00000000-0000-4000-8000-0000000e0002","timestamp":"2026-11-22T05:10:01Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","content":"ok"}]}}"#

    /// 開好聊天,等到文字元件都出現並排版穩定。
    func mounted(
        lines: [String], waitingFor needles: [String], category: UIContentSizeCategory? = nil
    ) async throws -> ConversationLayoutTests.Mounted {
        let mounted = try await Self.layoutTests.open(window: lines, contentSizeCategory: category, sceneActive: true)
        try await Self.layoutTests.waitForFollow(mounted)
        // 等文字元件都出現、而且連續兩次排版位置相同。
        var previous: [CGRect] = []
        let settled = await pollUntil(interval: .milliseconds(100)) {
            mounted.window.layoutIfNeeded()
            let views = Self.find(MarkdownSegmentTextView.self, in: mounted.window)
            guard needles.allSatisfy({ needle in views.contains { ($0.text ?? "").contains(needle) } }) else { return false }
            let frames = views.map { $0.convert($0.bounds, to: mounted.window) }
            defer { previous = frames }
            return frames == previous
        }
        #expect(settled, "等不到文字元件:\(needles)")
        return mounted
    }

    func text(_ needle: String, in mounted: ConversationLayoutTests.Mounted) throws -> MarkdownSegmentTextView {
        try #require(
            Self.find(MarkdownSegmentTextView.self, in: mounted.window).first { ($0.text ?? "").contains(needle) },
            "列表裡沒有「\(needle)」的文字元件")
    }

    func bubbles(_ kind: ChatBubbleKind, in mounted: ConversationLayoutTests.Mounted) -> [ChatBubbleBackgroundView] {
        Self.find(ChatBubbleBackgroundView.self, in: mounted.window).filter { $0.kind == kind }
    }

    func frame(_ view: UIView, in mounted: ConversationLayoutTests.Mounted) -> CGRect { view.convert(view.bounds, to: mounted.window) }

    /// 泡泡就是文字外擴內距。
    func expectWraps(_ bubble: CGRect, _ text: CGRect, _ label: String) {
        let expected = text.insetBy(dx: -ChatBubbleMetrics.horizontalPadding, dy: -ChatBubbleMetrics.verticalPadding)
        #expect(abs(bubble.minX - expected.minX) <= 1 && abs(bubble.maxX - expected.maxX) <= 1
            && abs(bubble.minY - expected.minY) <= 1 && abs(bubble.maxY - expected.maxY) <= 1, "\(label):泡泡 \(bubble) 文字 \(text)")
    }

    @Test("文字段各自一個泡泡(含內距),程式碼區塊、工具步驟與卡片在泡泡外", arguments: [
        UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge,
    ])
    func agentBubbles(category: UIContentSizeCategory) async throws {
        let mounted = try await mounted(
            lines: [ConversationLayoutTests.textLine(1, "先看這段:\n\n```swift\nlet x = 1\n```\n\n改好了。"), Self.writeLine, Self.resultLine],
            waitingFor: ["先看這段", "改好了"], category: category)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let first = try text("先看這段", in: mounted)
        let last = try text("改好了", in: mounted)
        let agent = bubbles(.agent, in: mounted).map { frame($0, in: mounted) }.sorted { $0.minY < $1.minY }
        try #require(agent.count == 2, "應該是兩個泡泡:\(agent)")
        expectWraps(agent[0], frame(first, in: mounted), "第一段")
        expectWraps(agent[1], frame(last, in: mounted), "第二段")
        for bubble in agent {
            #expect(bubble.minX >= 15 && bubble.maxX <= mounted.window.bounds.width - 15, "泡泡超出左右邊距:\(bubble)")
        }
        let code = try #require(Self.find(BlockTextAnchorView.self, in: mounted.window).first, "沒有程式碼區塊")
        for bubble in agent {
            #expect(!bubble.intersects(frame(code, in: mounted)), "程式碼區塊在泡泡裡")
        }
        // 工具步驟與卡片的列:沒有文字元件,也沒有泡泡。
        let cells = Self.find(ChatListCell.self, in: mounted.window)
        let others = cells.filter { Self.find(MarkdownSegmentTextView.self, in: $0).isEmpty && !$0.isHidden && $0.bounds.height > 20 }
        #expect(!others.isEmpty, "沒有工具步驟或卡片的列,這條沒驗到東西")
        for cell in others {
            #expect(Self.find(ChatBubbleBackgroundView.self, in: cell).isEmpty, "工具步驟或卡片的列有泡泡")
        }
    }

    @Test("長文字的泡泡到上限為止(Agent 88%、使用者 80%),不超出 cell", arguments: [
        UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge,
    ])
    func widthLimit(category: UIContentSizeCategory) async throws {
        let long = String(repeating: "很長的一段話", count: 12)
        let mounted = try await mounted(
            lines: [
                ConversationLayoutTests.userLine(1, "我說 " + long),
                ConversationLayoutTests.textLine(2, "回覆 " + long + "\n\n```swift\nlet x = 1\n```"),
            ], waitingFor: ["我說", "回覆"], category: category)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        // 程式碼區塊佔滿聊天內容寬。
        let content = frame(try #require(Self.find(BlockTextAnchorView.self, in: mounted.window).first), in: mounted).width
        for (kind, needle) in [(ChatBubbleKind.agent, "回覆"), (.user, "我說")] {
            let bubble = try #require(bubbles(kind, in: mounted).first, "\(needle) 沒有泡泡")
            let width = frame(bubble, in: mounted).width
            let limit = ChatBubbleMetrics.maximumWidth(kind, contentWidth: content)
            #expect(width <= limit + 1, "\(needle):泡泡寬 \(width) 超過上限 \(limit)(內容寬 \(content))")
            #expect(width >= limit - 40, "\(needle):長文字應該長到上限,寬 \(width)、上限 \(limit)")
            var view: UIView? = bubble
            while let current = view, !(current is ChatListCell) { view = current.superview }
            let cell = try #require(view, "泡泡不在 cell 裡")
            #expect(cell.bounds.insetBy(dx: -0.5, dy: -0.5).contains(bubble.convert(bubble.bounds, to: cell)), "\(needle):泡泡超出 cell")
        }
    }

    @Test("排隊中的泡泡與已送出的同色、不透明")
    func pendingBubbleIsOpaque() async throws {
        let controller = UIHostingController(rootView: PendingBubbleBody(text: "排隊中", number: 1))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        var found: ChatBubbleBackgroundView?
        _ = await pollUntil(limit: .seconds(5), interval: .milliseconds(100)) {
            window.layoutIfNeeded()
            found = Self.find(ChatBubbleBackgroundView.self, in: window).first
            return found != nil
        }
        let bubble = try #require(found, "排隊中泡泡沒有用共用的泡泡元件")
        #expect(bubble.kind == .user)
        var alpha: CGFloat = 1
        var view: UIView? = bubble
        while let current = view { alpha *= current.alpha; view = current.superview }
        #expect(alpha == 1, "排隊中泡泡有透明度:\(alpha)")
    }

    /// 最後一個排出來的字元位置。
    static func laidOutLength(_ view: MarkdownSegmentTextView) -> Int {
        guard let layout = view.textLayoutManager else { return 0 }
        var last = 0
        layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            let start = layout.offset(from: layout.documentRange.location, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments { last = start + line.characterRange.location + line.characterRange.length }
            return true
        }
        return last
    }

    /// 寬度上限的 `Layout` 在擺好之後再探問一次大小,文字容器被重設,回覆的最後一行整行消失過(#1559)。
    @Test("長文字的泡泡每一行都排出來", arguments: [CGFloat(390), 834])
    func everyLineIsLaidOut(width: CGFloat) async throws {
        let long = String(repeating: "很長的一段話", count: 30)
        let mounted = try await Self.layoutTests.open(
            window: [ConversationLayoutTests.userLine(1, "我說 " + long), ConversationLayoutTests.textLine(2, "回覆 " + long + "\n\n```swift\nlet x = 1\n```")],
            size: CGSize(width: width, height: 844), sceneActive: true)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await Self.layoutTests.waitForFollow(mounted)
        let found = await pollUntil(interval: .milliseconds(100)) {
            mounted.window.layoutIfNeeded()
            return Self.find(MarkdownSegmentTextView.self, in: mounted.window).count == 2
        }
        #expect(found)
        for view in Self.find(MarkdownSegmentTextView.self, in: mounted.window) {
            #expect(Self.laidOutLength(view) == view.attributedText.length, "寬 \(width):少排了字,bounds \(view.bounds.size)")
        }
    }

    @Test("使用者泡泡:App 綠底,淺色黑字、深色白字,指令以粗體標示")
    func userBubble() async throws {
        let mounted = try await mounted(lines: [ConversationLayoutTests.userLine(1, "/deploy keep this")], waitingFor: ["keep"])
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let body = try text("keep", in: mounted)
        let bubble = try #require(bubbles(.user, in: mounted).first, "使用者訊息沒有泡泡")
        expectWraps(frame(bubble, in: mounted), frame(body, in: mounted), "使用者")
        for (style, ink) in [(UIUserInterfaceStyle.light, UIColor.black), (.dark, .white)] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for index in [0, 12] {
                let color = try #require(body.attributedText.attribute(.foregroundColor, at: index, effectiveRange: nil) as? UIColor)
                #expect(color.resolvedColor(with: traits).hexString == ink.hexString, "\(style.rawValue) 第 \(index) 字")
            }
            #expect(body.tintColor.resolvedColor(with: traits).hexString == ink.hexString, "選取顏色在綠泡泡上看不見")
            #expect(bubble.backgroundColor?.resolvedColor(with: traits).hexString == TransitionPalette.color("bubble-user").uiColor.resolvedColor(with: traits).hexString)
        }
        let command = try #require(body.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        let rest = try #require(body.attributedText.attribute(.font, at: 12, effectiveRange: nil) as? UIFont)
        #expect(command.fontDescriptor.symbolicTraits.contains(.traitBold) && !rest.fontDescriptor.symbolicTraits.contains(.traitBold))
    }

    @Test("Agent 泡泡裡:連結用 accent-text、行內程式碼用 surface-inset、清單記號是主要文字色")
    func agentTextColors() async throws {
        let mounted = try await mounted(
            lines: [ConversationLayoutTests.textLine(1, "- 看 [文件](https://example.com) 與 `code`")], waitingFor: ["文件"])
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let body = try text("文件", in: mounted)
        let string = body.attributedText!
        let code = (string.string as NSString).range(of: "code")
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            func hex(_ color: UIColor?) -> String? { color?.resolvedColor(with: traits).hexString }
            func expected(_ token: Token) -> String? { hex(TransitionPalette.color(token.rawValue).uiColor) }
            #expect(hex(body.tintColor) == expected(.accentText))
            #expect(hex(string.attribute(.backgroundColor, at: code.location, effectiveRange: nil) as? UIColor) == expected(.surfaceInset))
            #expect(hex(string.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor) == expected(.onBubbleAgent))
            #expect(hex(bubbles(.agent, in: mounted).first?.backgroundColor) == expected(.bubbleAgent))
        }
    }
}

private extension UIColor {
    /// sRGB 的 `#RRGGBB`,比顏色用。
    var hexString: String {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "#%02X%02X%02X/%.2f", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()), alpha)
    }
}
#endif
