import Foundation
import PurrdrCore

/// 聊天列上主機與 Agent 的縮寫規則(#1224、ADR-0032):單一列表的第二行「主機 · Workspace · Agent 短名」都從這裡來,
/// 日後即時動態與推播共用同一組規則,縮寫只寫在這一處。
public enum ChatRowLabels {
    /// 主機名稱的字數上限(含刪節號)。
    public static let hostNameLimit = 8

    /// 主機名稱最多 8 個字;超過就截成 7 個字加「…」。前後空白先去掉。
    public static func hostName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > hostNameLimit else { return trimmed }
        let head = String(trimmed.prefix(hostNameLimit - 1)).trimmingCharacters(in: .whitespaces)
        return head + "…"
    }

    /// Agent 短名:Claude Code 縮成 Claude,其餘用顯示名稱。
    public static func agentName(_ agent: AgentID) -> String {
        let name = agent.displayName ?? agent.canonicalName
        return name == "Claude Code" ? "Claude" : name
    }

    /// 第二行:「主機 · Workspace · Agent 短名」;沒有 Agent(只有終端機)就只有前兩段。
    public static func location(hostName: String, workspace: String, agent: AgentID?) -> String {
        var parts = [Self.hostName(hostName), workspace]
        if let agent { parts.append(agentName(agent)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
