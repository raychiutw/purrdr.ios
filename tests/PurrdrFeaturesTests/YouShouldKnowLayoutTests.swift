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

    @Test("輔助使用字級:動作直排在可捲動的內容裡,不收進「更多」選單")
    func accessibilitySizesStackActions() throws {
        let file = try SourceScan.file("YouShouldKnowViews.swift")
        #expect(file.contains("if dynamicTypeSize.isAccessibilitySize"))
        #expect(file.contains("ScrollView {"))
        #expect(file.contains("VStack(alignment: .leading, spacing: 4) { actions }"))
        #expect(file.contains("YouShouldKnowNoteLayout.height(forContent: contentHeight)"))
    }
}
