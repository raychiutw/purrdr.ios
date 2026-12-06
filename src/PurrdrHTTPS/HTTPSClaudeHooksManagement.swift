import Foundation
import PurrdrCore

/// Claude Code hook 的管理(#784):主機服務 0.19.0 起才有，更舊的不送出、丟 `hostServiceUpdateRequired`。
extension HTTPSHostConnection: ClaudeHooksManaging {
    public func claudeHooksState() async throws -> ClaudeHooksState {
        let reply = try await sendHooks(.claudeHooks) { .claudeHooksStatus(.init(requestId: $0)) }
        guard case .claudeHooksStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.state(active: result.hooksActive, found: result.claudeFound, locked: result.lockedReason)
    }

    public func installClaudeHooks() async throws -> ClaudeHooksState {
        let reply = try await sendHooks(.claudeHooks) { .claudeHooksInstall(.init(requestId: $0)) }
        guard case .claudeHooksInstallResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.state(active: result.hooksActive, found: result.claudeFound, locked: result.lockedReason)
    }

    public func removeClaudeHooks() async throws -> ClaudeHooksState {
        let reply = try await sendHooks(.claudeHooks) { .claudeHooksRemove(.init(requestId: $0)) }
        guard case .claudeHooksRemoveResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.state(active: result.hooksActive, found: result.claudeFound, locked: result.lockedReason)
    }

    /// 整段(含撥號、握手與版本檢查)都在期限內:SSH 橋接卡在撥號時，只靠送出請求那段的期限擋不到(#989)。
    /// 期限到不等卡住的撥號配合取消,立刻丟 `HostCommandError.deadlineExceeded`。
    private func sendHooks(
        _ feature: HostServiceFeature, _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await withinDeadline(HostCommandDeadline.standard) { connection in
            try await connection.requireHostService(feature)
            return try await connection.sendKeepingErrors(make)
        }
        guard case .errorMessage(let message) = reply else { return reply }
        throw Self.hooksError(for: message)
    }

    /// 三個結果訊息欄位相同,共用同一個轉換。
    private static func state(active: Bool, found: Bool, locked: String?) -> ClaudeHooksState {
        ClaudeHooksState(isActive: active, claudeFound: found, lockedReason: locked)
    }

    private static func hooksError(for message: HostServiceProtocol.ErrorMessage) -> any Error {
        switch message.code {
        case .claudeNotFound: ClaudeHooksError.claudeNotFound
        case .claudeSettingsNotJson: ClaudeHooksError.claudeSettingsNotJSON
        case .hostWriteFailed: ClaudeHooksError.hostWriteFailed(message.message)
        default: error(for: message)
        }
    }
}
