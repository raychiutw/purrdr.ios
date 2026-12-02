import Foundation
import PurrdrCore

/// 事件日誌與 Claude Code hook 的管理(#784)。
extension HTTPSHostConnection: HostLogManaging {
    public func journalState() async throws -> JournalState {
        throw HostServiceError.unsupported("journal")
    }

    public func setJournalRetention(_ retention: JournalRetention) async throws -> JournalState {
        throw HostServiceError.unsupported("journal")
    }

    public func clearJournal() async throws -> JournalState {
        throw HostServiceError.unsupported("journal")
    }

    public func claudeHooksState() async throws -> ClaudeHooksState {
        throw HostServiceError.unsupported("claude_hooks")
    }

    public func removeClaudeHooks() async throws -> ClaudeHooksState {
        throw HostServiceError.unsupported("claude_hooks")
    }
}
