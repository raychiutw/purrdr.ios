import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 聊天與 Pane 終端機右上用量環的摘要(#1500):固定只取 Context,等級沿用 context 門檻,數字跟著「已用／剩餘」設定。
@Suite("用量摘要")
struct UsageSummaryTests {
    @Test("有值:已用與剩餘兩種顯示")
    func valueInBothDisplays() {
        let used = UsageSummary.make(contextUsed: 21, display: .used)
        #expect(used?.percent == 21)
        #expect(used?.fraction == 0.21)
        let left = UsageSummary.make(contextUsed: 21, display: .remaining)
        #expect(left?.percent == 79)
        #expect(left?.fraction == 0.79)
    }

    @Test("讀不到 Context 時沒有摘要(環留空、無數字)")
    func unreadableIsNil() {
        #expect(UsageSummary.make(contextUsed: nil, display: .used) == nil)
        #expect(UsageSummary.make(contextUsed: nil, display: .remaining) == nil)
    }

    @Test("數值夾在 0～100")
    func clamps() {
        #expect(UsageSummary.make(contextUsed: 130, display: .used)?.percent == 100)
        #expect(UsageSummary.make(contextUsed: -5, display: .remaining)?.percent == 100)
    }

    @Test("門檻邊界:69 一般、70 橙、84 橙、85 紅")
    func levelBoundaries() {
        func level(_ used: Int) -> AgentProgress.ContextLevel? {
            UsageSummary.make(contextUsed: used, display: .used)?.level
        }
        #expect(level(69) == .normal)
        #expect(level(70) == .warning)
        #expect(level(84) == .warning)
        #expect(level(85) == .critical)
    }

    @Test("剩餘設定:仍以已用分級")
    func remainingLevel() {
        let summary = UsageSummary.make(contextUsed: 82, display: .remaining)
        #expect(summary?.percent == 18)
        #expect(summary?.level == .warning)
    }

    @Test("VoiceOver 句子:用量:Context N%")
    func accessibilitySentence() {
        #expect(UsageSummary.make(contextUsed: 21, display: .used)?.accessibilityText == "Usage: Context 21%")
        #expect(UsageSummary.make(contextUsed: 21, display: .remaining)?.accessibilityText == "Usage: Context 79% left")
    }
}
