import Foundation
import PurrdrCore

/// Antigravity 手機核准 hook 的管理(#970、purrdr.host#207):主機服務的 `welcome.features` 要有 `antigravity_approval`,
/// 沒有就不送出、丟 `hostServiceUpdateRequired`(舊主機不認得這組訊息)。
extension HTTPSHostConnection: AntigravityHooksManaging {
    /// `welcome.features` 裡 Antigravity 手機核准的名稱。
    static let antigravityApprovalFeature = "antigravity_approval"

    public func antigravityHooksState() async throws -> AntigravityHooksState {
        let reply = try await sendAntigravityHooks { .antigravityHooksStatus(.init(requestId: $0)) }
        guard case .antigravityHooksStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.state(active: result.hooksActive, found: result.antigravityFound, locked: result.lockedReason)
    }

    public func installAntigravityHooks() async throws -> AntigravityHooksState {
        let reply = try await sendAntigravityHooks { .antigravityHooksInstall(.init(requestId: $0)) }
        guard case .antigravityHooksInstallResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.state(active: result.hooksActive, found: result.antigravityFound, locked: result.lockedReason)
    }

    public func removeAntigravityHooks() async throws -> AntigravityHooksState {
        let reply = try await sendAntigravityHooks { .antigravityHooksRemove(.init(requestId: $0)) }
        guard case .antigravityHooksRemoveResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.state(active: result.hooksActive, found: result.antigravityFound, locked: result.lockedReason)
    }

    /// 整段(含撥號、握手與功能檢查)都在期限內,與 Claude hook 同一套。
    private func sendAntigravityHooks(
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await withinDeadline(HostCommandDeadline.standard) { connection in
            let welcome = try await connection.hostServiceInfo()
            guard welcome.features?.contains(Self.antigravityApprovalFeature) == true else {
                throw HostServiceError.hostServiceUpdateRequired(.antigravityApproval, installedVersion: welcome.hostServiceVersion)
            }
            return try await connection.sendKeepingErrors(make)
        }
        guard case .errorMessage(let message) = reply else { return reply }
        throw Self.antigravityHooksError(for: message)
    }

    private static func state(active: Bool, found: Bool, locked: String?) -> AntigravityHooksState {
        AntigravityHooksState(isActive: active, antigravityFound: found, lockedReason: locked)
    }

    private static func antigravityHooksError(for message: HostServiceProtocol.ErrorMessage) -> any Error {
        switch message.code {
        case .antigravityNotFound: AntigravityHooksError.antigravityNotFound
        case .antigravitySettingsNotJson: AntigravityHooksError.antigravitySettingsNotJSON
        case .hostWriteFailed: AntigravityHooksError.hostWriteFailed(message.message)
        default: error(for: message)
        }
    }
}
