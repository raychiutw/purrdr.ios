import Foundation
import Testing

/// 設定 tab 的錯誤與破壞性列一致化(#856,spec #848)。原始碼守門,prior art:`ListActionColorUsageTests`。
/// 錯誤放該頁第一區;破壞性入口列是 `Button`、自成最後一區、置左。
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
        ErrorPlacement(file: "PairedDevicesSection.swift", errorPattern: "ErrorLabel(error.text", firstContentPattern: "ForEach(devices)"),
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
    ]

    @Test("破壞性入口列是 Button,自成一區且置左")
    func destructiveRowsStandAloneAndLeadingAligned() throws {
        for row in Self.destructiveRows {
            let file = try SourceScan.file(row.file)
            let match = try #require(file.matches(row.button).first, "\(row.file) 找不到 \(row.button)")
            let start = match.range.lowerBound
            let opensSection = start >= 2 && file.tokens[start - 2].text == "Section" && file.tokens[start - 1].text == "{"
            #expect(opensSection, "\(row.file):\(match.line) 破壞性列要自成一區(Section { 之後第一個就是它)")
            let chain = file.all.modifierChain(after: match)
            #expect(chain.contains("alignment: .leading"), "\(row.file):\(match.line) 破壞性列要置左:.frame(maxWidth: .infinity, alignment: .leading)")
        }
    }

    @Test("流量頁的重設統計列置左(自成一區由呼叫端的 Section 保證)")
    func resetStatisticsIsLeadingAligned() throws {
        let file = try SourceScan.file("DataUsageView.swift")
        let match = try #require(file.matches(#"Button("Reset Statistics", role: .destructive) { confirmsReset"#).first)
        #expect(file.all.modifierChain(after: match).contains("alignment: .leading"))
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
}
