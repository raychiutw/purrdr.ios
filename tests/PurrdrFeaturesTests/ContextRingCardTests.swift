import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// Context 的用量圓環卡(#873):聊天面板「這個聊天」的 Context 與方案用量同一種圓環卡。
/// 百分比依「已用／剩餘」設定、顏色依已用比例、下方說明是已用／視窗大小 tokens、VoiceOver 念成一句。
@Suite("Context 圓環卡")
struct ContextRingCardTests {
    @Test("已用 42%、84K／200K tokens:中央 42% 已用、圓環 0.42、說明與 VoiceOver 一句話")
    func usedDisplay() {
        let content = ContextRingCardContent(usedPercent: 42, tokens: (84_000, 200_000), display: .used, locale: Locale(identifier: "en_US"))
        #expect(content.percent == 42)
        #expect(content.fraction == 0.42)
        #expect(content.amountCaption == "used")
        #expect(content.detail == "84K of 200K tokens")
        #expect(content.accessibilityText == "Context, 42% used, 84K of 200K tokens")
    }

    @Test("顯示剩餘:已用 42% 是剩餘 58%,圓環跟著顯示的數字")
    func remainingDisplay() {
        let content = ContextRingCardContent(usedPercent: 42, tokens: nil, display: .remaining)
        #expect(content.percent == 58)
        #expect(content.fraction == 0.58)
        #expect(content.amountCaption == "left")
        #expect(content.detail == nil)
        #expect(content.accessibilityText == "Context, 58% left")
    }

    @Test("顏色依已用比例(與顯示已用或剩餘無關):70% 起橙、85% 起紅")
    func levelFollowsUsed() {
        #expect(ContextRingCardContent(usedPercent: 69, tokens: nil, display: .remaining).level == .normal)
        #expect(ContextRingCardContent(usedPercent: 70, tokens: nil, display: .remaining).level == .warning)
        #expect(ContextRingCardContent(usedPercent: 85, tokens: nil, display: .used).level == .critical)
    }

    @Test("超出 0～100 的值夾在範圍內")
    func clamps() {
        #expect(ContextRingCardContent(usedPercent: 130, tokens: nil, display: .used).fraction == 1)
        #expect(ContextRingCardContent(usedPercent: 130, tokens: nil, display: .remaining).percent == 0)
    }
}
