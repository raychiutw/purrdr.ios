import CoreGraphics
@testable import PurrdrFeatures
import Testing

/// 最大字級的「You should know」卡片(#1564):動作直排、不拆字,卡片高度有上限、超過就捲動。
@Suite("You should know 卡片版面")
struct YouShouldKnowLayoutTests {
    @Test("高度:內容比上限矮就照內容,超過就停在上限", arguments: [
        (CGFloat(120), CGFloat(120)), (280, 280), (900, 280),
    ])
    func heightIsCapped(content: CGFloat, expected: CGFloat) {
        #expect(YouShouldKnowNoteLayout.height(forContent: content) == expected)
    }

    @Test("高度:還沒量到內容時用上限,不會先塌成 0")
    func unmeasuredUsesLimit() {
        #expect(YouShouldKnowNoteLayout.height(forContent: nil) == YouShouldKnowNoteLayout.maximumHeight)
    }

    @Test("動作順序(畫面與 VoiceOver 同一份):深入了解、早就知道、在聊天中討論", arguments: [
        (true, [YouShouldKnowNoteLayout.Action.learnMore, .knewIt, .discuss]), (false, [.knewIt, .discuss]),
    ])
    func actionOrder(offersLearnMore: Bool, expected: [YouShouldKnowNoteLayout.Action]) {
        #expect(YouShouldKnowNoteLayout.actions(offersLearnMore: offersLearnMore) == expected)
    }

    @Test("輔助使用字級:全部動作直排、不收進「更多」,整張卡片限高捲動")
    func accessibilitySizesStackEverything() {
        let layout = YouShouldKnowNoteLayout(isAccessibilitySize: true, offersLearnMore: true)
        #expect(layout.stacked == [.learnMore, .knewIt, .discuss])
        #expect(layout.overflow == nil)
        #expect(layout.scrolls)
    }

    @Test("一般字級:不限高;放不下一列時留第一個動作,其餘收進「更多」", arguments: [true, false])
    func regularSizesOverflowIntoMore(offersLearnMore: Bool) throws {
        let layout = YouShouldKnowNoteLayout(isAccessibilitySize: false, offersLearnMore: offersLearnMore)
        let all = YouShouldKnowNoteLayout.actions(offersLearnMore: offersLearnMore)
        #expect(!layout.scrolls)
        #expect(layout.stacked == nil)
        let overflow = try #require(layout.overflow)
        #expect([overflow.primary] + overflow.menu == all)
    }
}
