import Foundation
import Testing

/// 一般圖示維持黑或白(跟隨淺深色),不被系統主色染色(#1366)。原始碼守門,prior art:`ListActionColorUsageTests`。
/// 語意色(Agent 頭像與狀態點、需要你、破壞性紅、錯誤與警告、成功打勾、篩選中、選取範圍與游標)保留;
/// 例外在該行附近寫 `// iconColor:exempt <原因>`。
@Suite("圖示色彩用法")
struct IconColorUsageTests {
    private static let exempt = "iconColor:exempt"

    private static func features() -> [SourceFile] {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        return files
    }

    @Test("系統符號圖示不用 .foregroundStyle(.tint)(成功打勾等語意例外要寫 iconColor:exempt)")
    func symbolImagesAreNotTinted() {
        var violations: [String] = []
        for file in Self.features() {
            for match in file.matches("Image(systemName:") {
                let chain = file.all.modifierChain(after: match)
                let tinted = chain.contains(".foregroundStyle(.tint)") || chain.contains(".foregroundStyle(Color.accentColor)")
                    || chain.contains(".foregroundColor(.accentColor)")
                if tinted, !file.hasComment(containing: Self.exempt, in: max(1, match.line - 3) ... match.line + 6) {
                    violations.append(match.location)
                }
            }
        }
        #expect(violations.isEmpty, "圖示改用 Color.primary 或 .iconMonochrome(),語意色寫 // iconColor:exempt 原因:\n\(violations.joined(separator: "\n"))")
    }

    @Test("工具列裡的圖示按鈕要去色(.iconMonochrome() 或 .tint(.primary))")
    func toolbarIconButtonsAreMonochrome() {
        var violations: [String] = []
        var scanned = 0
        for file in Self.features() {
            for pattern in ["ToolbarItem", "ToolbarItemGroup"] {
                for block in file.all.blocks(after: pattern) {
                    let hasIcon = block.contains("systemImage:") || block.contains("Image(systemName:")
                    guard hasIcon else { continue }
                    scanned += 1
                    let ok = block.contains("iconMonochrome()") || block.contains(".tint(.primary)")
                        || block.contains("filledProminentButtonStyle()")
                    let first = block.tokens.first?.line ?? 0
                    let last = block.tokens.last?.line ?? 0
                    if !ok, !file.hasComment(containing: Self.exempt, in: max(1, first - 2) ... last) {
                        violations.append("\(file.name):\(first)")
                    }
                }
            }
        }
        #expect(scanned >= 3, "掃描器找不到工具列圖示按鈕(掃描規則壞了?)")
        #expect(violations.isEmpty, "工具列圖示按鈕加 .iconMonochrome():\n\(violations.joined(separator: "\n"))")
    }

    @Test("共用的關閉鈕與聊天頂列膠囊去色")
    func sharedToolbarButtonsAreMonochrome() throws {
        let close = try #require(try SourceScan.file("SheetCloseToolbar.swift").declaration("struct", "SheetCloseToolbar"))
        #expect(close.contains("iconMonochrome()"), "sheet 關閉鈕要去色")
        let list = try SourceScan.file("AgentListView.swift")
        #expect(list.contains("terminalButton.iconMonochrome()"), "聊天頂列終端機鈕要去色")
        #expect(list.contains("moreMenu.iconMonochrome()"), "聊天頂列「⋯」要去色")
    }

    @Test("內嵌選單式(inline)Picker 的勾選去色")
    func inlinePickerCheckmarksAreMonochrome() {
        var violations: [String] = []
        var scanned = 0
        for file in Self.features() {
            for match in file.matches(".pickerStyle(.inline)") {
                scanned += 1
                let window = SourceSlice(file: file.name, tokens: Array(file.tokens[match.range.lowerBound...].prefix(14)))
                if !window.contains(".iconMonochrome()"), !file.hasComment(containing: Self.exempt, in: max(1, match.line - 2) ... match.line + 2) {
                    violations.append(match.location)
                }
            }
        }
        #expect(scanned >= 10, "掃描器找不到 inline Picker(掃描規則壞了?)")
        #expect(violations.isEmpty, "inline Picker 後面接 .iconMonochrome():\n\(violations.joined(separator: "\n"))")
    }

    @Test("清單共用修飾器把 Label 圖示去色")
    func sharedListModifiersUseMonochromeLabels() throws {
        let surface = try SourceScan.file("AppSurface.swift")
        for name in ["appGroupedList", "appSheetList"] {
            let body = try #require(surface.declaration("func", name), "找不到 \(name)")
            #expect(body.contains(".labelStyle(.monochromeIcon)"), "\(name) 要套 .labelStyle(.monochromeIcon)")
        }
    }
}
