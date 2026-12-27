import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing
@testable import PurrdrDesign

/// iPad 分欄的選取列是中性底(#238;#1558 起聊天列底是灰的 `surface-list`,選取列用 `page`):文字維持主要色與次要文字色，不用主色底、不改白字。
@Suite("iPad 中性選取")
struct SelectionAppearanceTests {
    static let featuresFolder = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "src/PurrdrFeatures")

    @Test("選取列的主要、次要與狀態文字對選取底 ≥ 4.5:1(增加對比 ≥ 7:1)",
          arguments: [PaletteColor.ink, .inkSecondary, .statusWorking, .statusNeedsYou])
    func textOnSelectionMeetsHIG(token: PaletteColor) {
        let selected = surfaceStyle(for: .selectedRow, on: .groupedList, in: .groupedList).fill
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let ratio = token.token.values.value(isDark: isDark, highContrast: highContrast)
                    .contrastRatio(with: selected.values.value(isDark: isDark, highContrast: highContrast))
                #expect(ratio >= (highContrast ? 7 : 4.5), "\(token.token.rawValue) 深色 \(isDark) 高對比 \(highContrast):\(ratio)")
            }
        }
    }

    @Test("選取列用色票中性底，不用主色填色")
    func selectionUsesNeutralFill() throws {
        let source = try String(contentsOf: Self.featuresFolder.appending(path: "AgentListView.swift"), encoding: .utf8)
        let modifier = try #require(source.range(of: "private struct SelectionFillModifier")).lowerBound
        let modifierSource = source[modifier...].prefix(1200)
        #expect(modifierSource.contains(".listRow(selected: isSelected)"))
        #expect(!modifierSource.contains("prominentFill"))
        #expect(!modifierSource.contains("palette(.accent)"))
    }

    @Test("列不再依 backgroundProminence 改白字")
    func rowsHaveNoProminentTextBranch() throws {
        let enumerator = try #require(FileManager.default.enumerator(at: Self.featuresFolder, includingPropertiesForKeys: nil))
        var violations: [String] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            for (lineIndex, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where line.contains("backgroundProminence") {
                violations.append("\(fileURL.lastPathComponent):\(lineIndex + 1)")
            }
        }
        #expect(violations.isEmpty, "選取列文字維持主要色與次要文字色:\n\(violations.joined(separator: "\n"))")
    }
}
