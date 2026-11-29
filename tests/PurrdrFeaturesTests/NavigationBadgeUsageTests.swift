import Foundation
import Testing

/// 導覽入口旁不放數字徽章(#322,DESIGN.md「工具列」):「完成」與其他工具列按鈕旁的數字讓人看不懂，
/// 「需要你」改由 Agent 列表的分組與狀態圖示呈現。掃描畫面程式碼的工具列項目，裡面不能有徽章。
@Suite("導覽入口的數字徽章")
struct NavigationBadgeUsageTests {
    /// 徽章：自訂的 `…Badge(` 元件或 SwiftUI 的 `.badge(`。
    static func badges(in slice: SourceSlice) -> [SourceMatch] {
        slice.matches { tokens, index in
            guard index + 1 < tokens.count, tokens[index + 1].text == "(" else { return false }
            let token = tokens[index]
            if token.kind == .identifier, token.text.count > "Badge".count, token.text.hasSuffix("Badge") { return true }
            return token.text == "badge" && index > 0 && tokens[index - 1].text == "."
        }
    }

    /// `ToolbarItem(…) { … }`／`ToolbarItemGroup(…) { … }` 整個呼叫(含內容閉包)。
    static func toolbarItems(in file: SourceFile) -> [SourceSlice] {
        (file.matches("ToolbarItem(") + file.matches("ToolbarItemGroup(")).compactMap { match in
            let open = match.range.upperBound - 1
            guard let close = SourceScanner.closer(of: open, in: file.tokens) else { return nil }
            let end = SourceScanner.skipClosures(from: close + 1, in: file.tokens)
            return SourceSlice(file: file.name, tokens: Array(file.tokens[match.range.lowerBound ..< end]))
        }
    }

    @Test("工具列項目(含「完成」)裡沒有數字徽章")
    func toolbarItemsHaveNoBadge() {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        let items = files.flatMap(Self.toolbarItems(in:))
        #expect(items.count > 10, "找不到工具列項目(掃描規則壞了?)")
        let violations = items.flatMap(Self.badges(in:))
        #expect(violations.isEmpty, "工具列項目裡有數字徽章:\n\(SourceScan.report(violations))")
    }

    @Test("掃描:工具列項目內的 Badge 元件與 .badge 修飾會被抓到,工具列外的不算")
    func badgeDetection() {
        let file = SourceFile(name: "S.swift", text: """
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Done") { go() }
                    .overlay { CountBadge(count: 3) }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Image(systemName: "x").badge(2)
            }
            ToolbarItem(placement: .cancellationAction) { Text("ok") }
        }
        List { Row().badge(1) }
        """)
        let items = Self.toolbarItems(in: file)
        #expect(items.count == 3)
        #expect(items.map { Self.badges(in: $0).count } == [1, 0, 1])
    }
}
