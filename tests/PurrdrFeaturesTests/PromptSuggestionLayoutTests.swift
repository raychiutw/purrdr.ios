import Foundation
import SwiftUI
import Testing
@testable import PurrdrFeatures

/// 建議卡的版面(#992):固定一行、沒有圖示與「建議」小標;AX 字級才換行(DESIGN.md「支援到 AX5 不截斷」)。
@Suite("建議卡版面")
struct PromptSuggestionLayoutTests {
    @Test("一般字級固定一行", arguments: [DynamicTypeSize.xSmall, .large, .xxxLarge])
    func oneLineAtStandardSizes(size: DynamicTypeSize) {
        #expect(PromptSuggestionView.lineLimit(for: size) == 1)
    }

    @Test("AX 字級不限行數(完整換行)", arguments: [DynamicTypeSize.accessibility1, .accessibility5])
    func wrapsAtAccessibilitySizes(size: DynamicTypeSize) {
        #expect(PromptSuggestionView.lineLimit(for: size) == nil)
    }

    @Test("沒有 lightbulb 圖示與「Suggestion」小標")
    func noIconOrCaption() throws {
        let view = try SourceScan.file("PromptSuggestionView.swift")
        #expect(view.tokens.count > 20, "找不到 PromptSuggestionView.swift")
        #expect(!view.contains(#""lightbulb""#), "建議卡不再有圖示")
        #expect(!view.contains(#"Label("Suggestion""#), "建議卡不再有小標")
    }
}
