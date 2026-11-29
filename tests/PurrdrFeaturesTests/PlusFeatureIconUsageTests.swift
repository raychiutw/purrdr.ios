import Foundation
import Testing

/// Plus 頁功能列的圖示(#323,使用者決定):app 主色(tint)的線條圖示——outline SF Symbol、不填色、沒有彩色圓角底。
/// 畫面原始碼掃描守門。
@Suite("Plus 功能列圖示")
struct PlusFeatureIconUsageTests {
    @Test("功能的圖示都是線條(不用 .fill)，也不再有每項功能的顏色")
    func featureSymbolsAreOutlines() throws {
        let features = try SourceScan.file("PlusFeatures.swift")
        #expect(features.tokens.count > 20, "找不到 PlusFeatures.swift")
        let filled = features.all.matches { tokens, index in tokens[index].kind == .string && tokens[index].text.hasSuffix(".fill") }
        #expect(filled.isEmpty, "PlusFeatures.swift 的圖示不要填色(.fill):\n\(SourceScan.report(filled))")
        #expect(!features.contains("var color"), "PlusFeature 不再有 color")
        #expect(features.contains(#"case .*: "*""#), "找不到功能對應圖示的 case(掃描規則壞了?)")
    }

    @Test("功能列的圖示用主色線條,沒有彩色圓角底")
    func rowIconIsTintedWithoutBackground() throws {
        let view = try SourceScan.file("PlusView.swift")
        #expect(view.tokens.count > 20, "找不到 PlusView.swift")
        #expect(!view.contains("color: feature.color") && !view.contains("color: .gray"), "功能列不再傳彩色")
        #expect(!view.contains(".background(color, in: RoundedRectangle"), "圖示不要彩色圓角底")
        #expect(!view.contains(#""*terminal.fill*""#), "免費那列也用線條圖示")
    }
}
