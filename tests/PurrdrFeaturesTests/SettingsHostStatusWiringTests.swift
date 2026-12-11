import Foundation
import Testing

/// 設定 tab 的主機狀態即時更新接線守門:行為在 `HostsModel.runHostStatus`(`SettingsHostStatusLiveTests`),
/// 但「設定 tab 真的呼叫它」在 View,單元測試看不到,所以這裡掃原始碼。
@Suite("設定主機狀態接線")
struct SettingsHostStatusWiringTests {
    static let chainLength = 60

    /// `.task(id:)` 修飾鏈內要有:呼叫 `runHostStatus`、key 用聊天同一個 `agentList.runKey`、前景與 tab 選中的條件。
    static func missingPieces(in file: SourceFile) -> [String] {
        func chain(_ match: SourceMatch) -> SourceSlice {
            let end = min(file.tokens.count, match.range.lowerBound + chainLength)
            return SourceSlice(file: file.name, tokens: Array(file.tokens[match.range.lowerBound ..< end]))
        }
        guard let task = file.matches(".task(id:").first(where: { chain($0).contains("runHostStatus") }) else {
            return ["沒有呼叫 runHostStatus 的 .task(id:)"]
        }
        let slice = chain(task)
        var missing: [String] = []
        if !slice.contains("agentList.runKey") { missing.append("key 沒用 agentList.runKey") }
        // 條件要在 task 內用 guard 擋住(只放進 key 的話,背景或沒選中時 task 仍會執行)。
        if !slice.contains("guard scenePhase == .active, isSelected else { return }") { missing.append("task 內沒有前景且選中的 guard") }
        return missing
    }

    static func sourceText() throws -> String {
        try String(contentsOf: SourceScan.Target.features.folder.appending(path: "SettingsTab.swift"), encoding: .utf8)
    }

    @Test("SettingsTab 以前景、選中與 agentList.runKey 為條件掛上 runHostStatus")
    func settingsTabIsWired() throws {
        let file = SourceFile(name: "SettingsTab.swift", text: try Self.sourceText())
        #expect(Self.missingPieces(in: file).isEmpty, "\(Self.missingPieces(in: file))")
    }

    @Test("守門本身:拿掉呼叫、換 key 或拿掉條件都會被抓到")
    func guardCatchesMutations() throws {
        let text = try Self.sourceText()
        func mutated(_ from: String, _ to: String) -> [String] {
            #expect(text.contains(from), "守門測試過時:找不到 \(from)")
            return Self.missingPieces(in: SourceFile(name: "SettingsTab.swift", text: text.replacingOccurrences(of: from, with: to)))
        }
        #expect(!mutated("await hosts.runHostStatus()", "").isEmpty)
        #expect(!mutated("lists: hosts.agentList.runKey", "lists: []").isEmpty)
        #expect(!mutated("guard scenePhase == .active, isSelected else { return }", "").isEmpty)
    }
}
