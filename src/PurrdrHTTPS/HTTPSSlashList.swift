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
            let listed = Self.entries(result)
            return SlashCatalog.merged(builtIn + listed, isComplete: !result.truncated)
        } catch {
            return SlashCatalog.merged(builtIn, isComplete: false)
        }
    }

    /// Codex、Antigravity 的 skill(`slash.list` 帶 `per_agent`;主機宣告 `slash_list_agents` 才送,#1509)。
    /// 主機沒宣告(或還不知道)回 `nil`;呼叫端只對非 Claude 的聊天問(Claude 走 `catalog`);請求失敗回不完整的空清單。
    public func agentSkills(paneID: String) async -> AgentSkillList? {
        guard await hostAdvertises(.slashListAgents) == true else { return nil }
        do {
            let result = try await slashList(paneID: paneID, perAgent: true)
            return AgentSkillList(catalog: SlashCatalog.merged(Self.entries(result), isComplete: !result.truncated), agent: result.agent)
        } catch {
            return AgentSkillList(catalog: SlashCatalog(sections: [], isComplete: false), agent: nil)
        }
    }

    private static func entries(_ result: HostServiceProtocol.SlashListResult) -> [(source: SlashSource, command: SlashCommand)] {
        result.commands.compactMap { entry in
            let source: SlashSource
            switch entry.source {
            case "project": source = .project
            case "user": source = .user
            case "plugin": source = .plugin(entry.plugin ?? "")
            case "session": source = .session
            default: return nil
            }
            return (source, SlashCommand(name: entry.name, argumentHint: entry.argumentHint, summary: entry.summary, prefix: entry.prefix ?? "/"))
        }
    }

    /// 主機上的 slash 清單(`slash.list`;唯讀)。
    /// `paneID` 只在主機服務有 `slash_list_context` 時才帶;`perAgent` 呼叫端確認過 `slash_list_agents` 才傳 true。
    public func slashList(paneID: String? = nil, perAgent: Bool = false) async throws -> HostServiceProtocol.SlashListResult {
        try await requireHostService(.slashList)
        let contextPaneID = await hostAdvertises(.slashListContext) == true ? paneID : nil
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.sendKeepingErrors { .slashList(.init(requestId: $0, paneId: contextPaneID, perAgent: perAgent ? true : nil)) }
        }
        if case .errorMessage(let message) = reply { throw Self.error(for: message) }
        guard case .slashListResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result
    }
}
