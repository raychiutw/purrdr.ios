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
