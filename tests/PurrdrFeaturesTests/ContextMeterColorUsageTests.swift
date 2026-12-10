import Foundation
import Testing

/// DESIGN.md「狀態色」:顏色只上符號與圓點,文字不上橙／紅。context 百分比文字維持一般文字色，只讓圓環與進度條變色(聊天列上的小環已於 #1255 移除,這裡守的是面板與用量環);
/// 顏色的對應只在 `ContextLevel.tint` 一處(不在畫面裡重複寫巢狀三元式)。畫面原始碼掃描守門。
@Suite("context 用量的顏色")
struct ContextMeterColorUsageTests {
    /// 引數裡用到等級(`level.…`、`contextLevel`)的 `foregroundStyle(…)`:文字不能依等級上色。
    static func levelTintedForegrounds(in file: SourceFile) -> [SourceMatch] {
        file.matches("foregroundStyle(").filter { match in
            guard let close = SourceScanner.closer(of: match.range.upperBound - 1, in: file.tokens) else { return false }
            let arguments = SourceSlice(file: file.name, tokens: Array(file.tokens[match.range.upperBound - 1 ... close]))
            return arguments.contains("level.") || arguments.contains("*contextLevel*")
        }
    }

    @Test("百分比文字不套用等級顏色")
    func percentTextIsNotTinted() throws {
        let file = try SourceScan.file("AgentProgressViews.swift")
        #expect(file.tokens.count > 50, "找不到 AgentProgressViews.swift")
        let found = Self.levelTintedForegrounds(in: file)
        #expect(found.isEmpty, "文字不上橙／紅:\n\(SourceScan.report(found))")
    }

    @Test("掃描:依等級上色的 foregroundStyle 抓得到(含跨行),其他的不算")
    func levelTintDetection() {
        let file = SourceFile(name: "S.swift", text: """
        Text("x").foregroundStyle(level.tint)
        Text("y").foregroundStyle(
            contextLevel == .high ? Color.red : Color.primary)
        Text("z").foregroundStyle(Color.primary)
        """)
        #expect(Self.levelTintedForegrounds(in: file).map(\.line) == [1, 2])
    }

    @Test("等級顏色只在 ContextLevel.tint 一處,畫面不重複寫三元式")
    func tintIsDefinedOnce() throws {
        let file = try SourceScan.file("AgentProgressViews.swift")
        #expect(!file.contains("Color.orange : Color.red"), "畫面裡重複寫了顏色三元式")
        #expect(file.contains("var tint"), "ContextLevel 要提供單一 tint")
    }
}
