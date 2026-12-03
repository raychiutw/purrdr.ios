import Foundation
import PurrdrCore

/// 事件日誌與 Claude Code hook 的管理(#784):主機服務 0.19.0 起才有，更舊的不送出、丟 `hostServiceUpdateRequired`。
extension HTTPSHostConnection: HostLogManaging {
    public func journalState() async throws -> JournalState {
        let reply = try await sendLog(.eventJournal) { .journalStatus(.init(requestId: $0)) }
        guard case .journalStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.journalState(result.journal)
    }

    public func setJournalRetention(_ retention: JournalRetention) async throws -> JournalState {
        let wire = Self.wireRetention(retention)
        let reply = try await sendLog(.eventJournal) { .journalSetRetention(.init(requestId: $0, retention: wire)) }
        guard case .journalSetRetentionResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.journalState(result.journal)
    }

    public func clearJournal() async throws -> JournalState {
        let reply = try await sendLog(.eventJournal) { .journalClear(.init(requestId: $0)) }
        guard case .journalClearResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.journalState(result.journal)
    }

    public func claudeHooksState() async throws -> ClaudeHooksState {
        let reply = try await sendLog(.claudeHooks) { .claudeHooksStatus(.init(requestId: $0)) }
        guard case .claudeHooksStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return ClaudeHooksState(isActive: result.hooksActive, claudeFound: result.claudeFound, lockedReason: result.lockedReason)
    }

    public func removeClaudeHooks() async throws -> ClaudeHooksState {
        let reply = try await sendLog(.claudeHooks) { .claudeHooksRemove(.init(requestId: $0)) }
        guard case .claudeHooksRemoveResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return ClaudeHooksState(isActive: result.hooksActive, claudeFound: result.claudeFound, lockedReason: result.lockedReason)
    }

    private func sendLog(
        _ feature: HostServiceFeature, _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        try await requireHostService(feature)
        let reply = try await withDeadline(HostCommandDeadline.standard) { try await self.sendKeepingErrors(make) }
        guard case .errorMessage(let message) = reply else { return reply }
        throw Self.logError(for: message)
    }

    private static func logError(for message: HostServiceProtocol.ErrorMessage) -> any Error {
        switch message.code {
        case .journalDisabled: HostLogError.journalDisabled
        case .claudeNotFound: HostLogError.claudeNotFound
        case .claudeSettingsNotJson: HostLogError.claudeSettingsNotJSON
        case .hostWriteFailed: HostLogError.hostWriteFailed(message.message)
        default: error(for: message)
        }
    }

    private static func journalState(_ state: HostServiceProtocol.JournalState) -> JournalState {
        let retention: JournalRetention? =
            switch state.retention {
            case .days7: .days7
            case .days30: .days30
            case .days90: .days90
            case .forever: .forever
            case .off: .off
            case .unrecognized: nil
            }
        return JournalState(retention: retention, usedBytes: state.usedBytes, capacityBytes: state.capacityBytes)
    }

    private static func wireRetention(_ retention: JournalRetention) -> HostServiceProtocol.JournalRetention {
        switch retention {
        case .days7: .days7
        case .days30: .days30
        case .days90: .days90
        case .forever: .forever
        case .off: .off
        }
    }
}
