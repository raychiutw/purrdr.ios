import CoreGraphics
import Testing
@testable import PurrdrFeatures

@Suite("聊天泡泡寬度")
struct BubbleWidthRuleTests {
    @Test("Agent 最寬是聊天內容寬的 88%,使用者 80%", arguments: [
        (ChatBubbleKind.agent, CGFloat(400), CGFloat(352)),
        (.user, 400, 320),
    ])
    func maximumWidth(kind: ChatBubbleKind, content: CGFloat, expected: CGFloat) {
        #expect(abs(ChatBubbleMetrics.maximumWidth(kind, contentWidth: content) - expected) < 0.001)
    }
}
