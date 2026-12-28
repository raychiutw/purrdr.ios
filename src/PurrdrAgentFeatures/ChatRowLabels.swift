import Foundation
import PurrdrCore

/// 主機與 Agent 的縮寫規則(#1224、ADR-0032):推播與即時動態用 `hostName`(8 字)與 `agentName`;
/// 聊天列(#1255、設計稿 A2)用 `rowHostName`(12 字),且第二行不再顯示 Agent 短名。
public enum ChatRowLabels {
    /// 主機名稱的字數上限(含刪節號;推播與即時動態用)。
    public static let hostNameLimit = 8
    /// 聊天列主機名稱的字數上限(含刪節號;#1255)。
    public static let rowHostLimit = 12

    /// 主機名稱最多 8 個字;超過就截成 7 個字加「…」。前後空白先去掉。
    public static func hostName(_ name: String) -> String {
        truncated(name, limit: hostNameLimit)
    }

    /// 聊天列上的主機名稱:最多 12 個字,超過截成 11 個字加「…」。
    public static func rowHostName(_ name: String) -> String {
        truncated(name, limit: rowHostLimit)
    }

    private static func truncated(_ name: String, limit: Int) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let head = String(trimmed.prefix(limit - 1)).trimmingCharacters(in: .whitespaces)
        return head + "…"
    }

    /// Agent 短名:Claude Code 縮成 Claude,其餘用顯示名稱(推播與即時動態用;聊天列不顯示)。
    public static func agentName(_ agent: AgentID) -> String {
        let name = agent.displayName ?? agent.canonicalName
        return name == "Claude Code" ? "Claude" : name
    }
}

/// 聊天列第二行「主機 · 標籤」(#1701):標籤是對話所在的 ADE(herdr 或其他來源),列表裡只有一種時沒有標籤。
/// 主機一般字重、主要文字色、永遠一行不折行;空間不夠時標籤先被截,輔助使用字級改成兩行、都不截。
public struct ChatRowLocation: Equatable, Sendable {
    public var host: String
    public var source: String?

    public init(hostName: String, source: String? = nil) {
        host = ChatRowLabels.rowHostName(hostName)
        self.source = source
    }

    /// 版面優先序(`layoutPriority`):主機高於標籤。
    public static let hostLayoutPriority: Double = 1
    public static let sourceLayoutPriority: Double = 0
    /// 主機永遠一行。
    public static let hostWrapsLines = false
}
