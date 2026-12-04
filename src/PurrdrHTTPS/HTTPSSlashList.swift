import Foundation
import PurrdrCore

/// HTTPS 主機的 Claude slash 清單(#733、主機服務 0.17.0 的 `slash.list`)。
///
/// 內建指令由 app 合併進來(優先序最高,F9.1)。主機服務有 `slash_list_context` 時帶 `pane_id`,
/// 多回專案層與 session 層的項目;沒有時只回使用者層與已啟用 plugin 的項目。
/// 版本不足(0.17.0 以前)、請求失敗或逾時:退回只有內建指令、標示不完整,與沒有探索器時相同。
extension HTTPSHostConnection: SlashDiscovering {
    public func catalog(cwd: String?, transcriptPath: String?, paneID: String?) async -> SlashCatalog {
        let builtIn = ClaudeBuiltinCommands.all.map { (source: SlashSource.builtIn, command: $0) }
        do {
            let result = try await slashList(paneID: paneID)
            let listed = result.commands.compactMap { entry -> (source: SlashSource, command: SlashCommand)? in
                let source: SlashSource
                switch entry.source {
                case "project": source = .project
                case "user": source = .user
                case "plugin": source = .plugin(entry.plugin ?? "")
                case "session": source = .session
                default: return nil
                }
                return (source, SlashCommand(name: entry.name, argumentHint: entry.argumentHint, summary: entry.summary))
            }
            return SlashCatalog.merged(builtIn + listed, isComplete: !result.truncated)
        } catch {
            return SlashCatalog.merged(builtIn, isComplete: false)
        }
    }

    /// 主機上的 slash 清單(`slash.list`;唯讀)。
    /// `paneID` 只在主機服務有 `slash_list_context` 時才帶。
    public func slashList(paneID: String? = nil) async throws -> HostServiceProtocol.SlashListResult {
        try await requireHostService(.slashList)
        let contextPaneID = try await hostFeatures().contains("slash_list_context") ? paneID : nil
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.sendKeepingErrors { .slashList(.init(requestId: $0, paneId: contextPaneID)) }
        }
        if case .errorMessage(let message) = reply { throw Self.error(for: message) }
        guard case .slashListResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result
    }
}
