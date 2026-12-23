import Foundation
import Testing

/// 設定 tab 的錯誤與破壞性列一致化(#856,spec #848)。原始碼守門,prior art:`ListActionColorUsageTests`。
/// 錯誤放該頁第一區;破壞性入口列是 `Button`、自成一區、文字置中(#864,取代 #856 的置左);刪除確認用系統對話框並帶圖示。
@Suite("設定頁錯誤與破壞性列")
struct SettingsErrorAndDestructiveRowUsageTests {
    private struct ErrorPlacement {
        let file: String
        let errorPattern: String
        let firstContentPattern: String
    }

    private static let placements = [
        ErrorPlacement(file: "HostOverviewView.swift", errorPattern: #"ErrorLabel(message.text, area: "HostOverview""#, firstContentPattern: "HostHomeLayout.sections"),
        ErrorPlacement(file: "SettingsTab.swift", errorPattern: #"ErrorLabel(message.text, area: "Settings""#, firstContentPattern: "AccountCardRow("),
        ErrorPlacement(file: "MemberView.swift", errorPattern: #"ErrorLabel(problem.text, area: "MemberView""#, firstContentPattern: "SignInDeviceRow("),
        ErrorPlacement(file: "PushDevicesSection.swift", errorPattern: "ErrorLabel(problem.text", firstContentPattern: "PushDeviceRow("),
        ErrorPlacement(file: "PairedDevicesSection.swift", errorPattern: "PairedDeviceFailures(model", firstContentPattern: "ForEach(devices)"),
    ]

    @Test("設定頁的錯誤在該頁第一區,不在內容之後")
    func errorsComeBeforePageContent() throws {
        for placement in Self.placements {
            let file = try SourceScan.file(placement.file)
            let error = try #require(file.matches(placement.errorPattern).first, "\(placement.file) 找不到錯誤列(掃描規則壞了?)")
            let content = try #require(file.matches(placement.firstContentPattern).first, "\(placement.file) 找不到頁面內容")
            #expect(error.line < content.line, "\(placement.file):\(error.line) 錯誤要在頁面內容(第 \(content.line) 行)之前")
        }
    }

    private static let destructiveRows: [(file: String, button: String)] = [
        ("HostOverviewView.swift", #"Button("Remove Host", role: .destructive) { flow.requestDeletion"#),
        ("MemberView.swift", #"Button("Delete Member", role: .destructive) { startDeletion"#),
        ("SettingsView.swift", #"Button("Clear Records""#),
        ("MemberView.swift", #"Button("Sign Out", role: .destructive) { confirmingSignOut"#),
    ]

    @Test("破壞性入口列是 Button,自成一區且文字置中")
    func destructiveRowsStandAloneAndCentered() throws {
        for row in Self.destructiveRows {
            let file = try SourceScan.file(row.file)
            let match = try #require(file.matches(row.button).first, "\(row.file) 找不到 \(row.button)")
            let start = match.range.lowerBound
            let opensSection = start >= 2 && file.tokens[start - 2].text == "Section" && file.tokens[start - 1].text == "{"
            #expect(opensSection, "\(row.file):\(match.line) 破壞性列要自成一區(Section { 之後第一個就是它)")
            let chain = file.all.modifierChain(after: match)
            #expect(chain.contains("alignment: .center"), "\(row.file):\(match.line) 破壞性列要置中:.frame(maxWidth: .infinity, alignment: .center)")
            #expect(!chain.contains("alignment: .leading"), "\(row.file):\(match.line) 破壞性列不要靠左")
        }
    }

    @Test("流量頁的重設統計列置中(自成一區由呼叫端的 Section 保證)")
    func resetStatisticsIsCentered() throws {
        let file = try SourceScan.file("DataUsageView.swift")
        let match = try #require(file.matches(#"Button("Reset Statistics", role: .destructive) { confirmsReset"#).first)
        #expect(file.all.modifierChain(after: match).contains("alignment: .center"))
    }

    @Test("破壞性列所在的區段之後沒有別的區段(最後一區)")
    func destructiveSectionsAreLast() throws {
        let member = try SourceScan.file("MemberView.swift")
        let delete = try #require(member.matches(#"Button("Delete Member", role: .destructive) { startDeletion"#).first)
        let sectionAfter = member.tokens[delete.range.upperBound...].prefix { $0.line <= delete.line + 8 }
        #expect(!sectionAfter.contains { $0.text == "Section" }, "刪除會員之後不能再有區段")

        let hitch = try SourceScan.file("SettingsView.swift")
        let clear = try #require(hitch.matches(#"Button("Clear Records""#).first)
        let tail = hitch.tokens[clear.range.upperBound...].prefix { $0.line <= clear.line + 14 }
        #expect(!tail.contains { $0.text == "Section" }, "清除記錄之後不能再有區段")
    }

    @Test("紅字按鈕所在的區段沒有紅色錯誤說明")
    func destructiveSectionsHaveNoErrorLabel() throws {
        for row in Self.destructiveRows {
            let file = try SourceScan.file(row.file)
            let match = try #require(file.matches(row.button).first)
            let start = match.range.lowerBound
            let nearby = file.tokens[max(0, start - 3)..<min(file.tokens.count, start + 40)].filter { $0.line <= match.line + 8 }
            #expect(!nearby.contains { $0.text == "ErrorLabel" }, "\(row.file):\(match.line) 紅字按鈕不和錯誤說明放同一區")
        }
    }

    private static let confirmButtons: [(file: String, button: String)] = [
        ("HostOverviewView.swift", #"Button("Remove Host", systemImage: "trash", role: .destructive) { confirmRemoval"#),
        ("MemberView.swift", #"Button("Delete Member", systemImage: "trash", role: .destructive) { Task"#),
        ("MemberView.swift", #"Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { Task"#),
        ("DataUsageView.swift", #"Button("Reset Statistics", systemImage: "trash", role: .destructive) { model.reset"#),
    ]

    @Test("刪除確認用系統確認對話框,選項帶 destructive role 與 SF Symbol")
    func confirmationsUseSystemDialogWithIcon() throws {
        for confirm in Self.confirmButtons {
            let file = try SourceScan.file(confirm.file)
            #expect(file.contains(confirm.button), "\(confirm.file) 的確認選項要帶 systemImage 與 role: .destructive:\(confirm.button)")
            #expect(file.contains(".confirmationDialog("), "\(confirm.file) 要用系統 confirmationDialog")
        }
    }

    @Test("終端機的 Take Over 與 Reconnect 用共用頁內按鈕樣式")
    func terminalBannerUsesSharedStyle() throws {
        let file = try SourceScan.file("PaneTerminalView.swift")
        #expect(!file.contains("filledProminentButtonStyle()"))
        #expect(file.count("primaryInlineButton(") == 2)
    }
}
