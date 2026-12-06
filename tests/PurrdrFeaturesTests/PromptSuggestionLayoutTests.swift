import Foundation
import SwiftUI
import Testing
@testable import PurrdrFeatures

/// 建議卡的版面(#992):固定一行、沒有圖示與「建議」小標;只有完整卡片的 AX 字級才換行
/// (DESIGN.md「支援到 AX5 不截斷」),鍵盤讓位的一行版(`isCompact`)AX 字級也是一行。
@MainActor
@Suite("建議卡版面")
struct PromptSuggestionLayoutTests {
    @Test("一般字級固定一行(完整與一行版)", arguments: [DynamicTypeSize.xSmall, .large, .xxxLarge], [false, true])
    func oneLineAtStandardSizes(size: DynamicTypeSize, compact: Bool) {
        #expect(PromptSuggestionView.lineLimit(for: size, isCompact: compact) == 1)
    }

    @Test("完整卡片的 AX 字級不限行數(完整換行)", arguments: [DynamicTypeSize.accessibility1, .accessibility5])
    func wrapsAtAccessibilitySizes(size: DynamicTypeSize) {
        #expect(PromptSuggestionView.lineLimit(for: size, isCompact: false) == nil)
    }

    @Test("鍵盤讓位的一行版:AX 字級也是一行", arguments: [DynamicTypeSize.accessibility1, .accessibility5])
    func compactStaysOneLineAtAccessibilitySizes(size: DynamicTypeSize) {
        #expect(PromptSuggestionView.lineLimit(for: size, isCompact: true) == 1)
    }

    @Test("沒有 lightbulb 圖示與「Suggestion」小標")
    func noIconOrCaption() throws {
        let view = try SourceScan.file("PromptSuggestionView.swift")
        #expect(view.tokens.count > 20, "找不到 PromptSuggestionView.swift")
        #expect(!view.contains(#""lightbulb""#), "建議卡不再有圖示")
        #expect(!view.contains(#"Label("Suggestion""#), "建議卡不再有小標")
    }
}
