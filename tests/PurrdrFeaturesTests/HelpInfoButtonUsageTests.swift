import Foundation
import Testing

/// 「!」鈕與說明頁的用法(#1153、spec #1152、DESIGN「說明文字與『!』鈕」)。原始碼守門。
@Suite("說明鈕與說明頁用法")
struct HelpInfoButtonUsageTests {
    @Test("符號是 HIG 標準資訊鈕 info.circle,不用驚嘆號")
    func usesInfoCircle() throws {
        let button = try SourceScan.file("HelpInfoButton.swift")
        #expect(button.contains(#""info.circle""#))
        for file in SourceScan.files(.features) {
            #expect(!file.contains(#""exclamationmark.circle*""#), "\(file.name):說明入口用 info.circle")
        }
    }

    @Test("說明頁單一路徑:不在 sheet 內再推頁,右上 ✓ 用共用的 ModalConfirmToolbar(完成)")
    func sheetIsSinglePath() throws {
        let sheet = try SourceScan.file("HelpInfoButton.swift")
        let view = try #require(sheet.declaration("struct", "HelpSheet"))
        #expect(!view.contains("NavigationLink"), "說明頁內不再推頁(HIG Sheets／Modality)")
        #expect(!view.contains(".navigationDestination"))
        #expect(!view.contains(".sheet("), "說明頁內不再開 sheet")
        #expect(view.contains("ModalConfirmToolbar"))
        #expect(view.contains(#"title: "Done""#))
    }

    @Test("VoiceOver 名稱含主題,可點範圍 ≥ 44pt")
    func accessibility() throws {
        let button = try #require(SourceScan.file("HelpInfoButton.swift").declaration("struct", "HelpInfoButton"))
        #expect(button.contains(".accessibilityLabel("))
        #expect(button.contains(".accessibilityIdentifier("))
        #expect(button.contains("minWidth: 44") && button.contains("minHeight: 44"))
    }
}
