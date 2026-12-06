import Foundation
import PurrdrCore

/// Codex 標題設定的管理(#1014、purrdr.host#229、ADR-0028):主機服務的 `welcome.features` 要有 `codex_pane_title`,
/// 沒有就不送出、丟 hostServiceUpdateRequired(舊主機不認得這組訊息;不退回 SSH)。
extension HTTPSHostConnection: CodexPaneTitleManaging {
    /// `welcome.features` 裡 Codex 標題設定的名稱。
    static let codexPaneTitleFeature = "codex_pane_title"

    public func codexPaneTitleSetting() async throws -> CodexPaneTitleSetting {
        let reply = try await sendCodexPaneTitle { .codexPaneTitleStatus(.init(requestId: $0)) }
        guard case .codexPaneTitleStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.setting(result.setting)
    }

    public func installCodexPaneTitle() async throws -> CodexPaneTitleInstallOutcome {
        let reply = try await sendCodexPaneTitle { .codexPaneTitleInstall(.init(requestId: $0)) }
        guard case .codexPaneTitleInstallResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return CodexPaneTitleInstallOutcome(setting: Self.setting(result.setting), restartRequired: result.restartRequired)
    }

    public func restoreCodexPaneTitle() async throws -> CodexPaneTitleRestoreOutcome {
        let reply = try await sendCodexPaneTitle { .codexPaneTitleRestore(.init(requestId: $0)) }
        guard case .codexPaneTitleRestoreResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return CodexPaneTitleRestoreOutcome(
            restored: result.restored, skipped: result.reason.map(Self.skipped), setting: Self.setting(result.setting))
    }

    /// 整段(含撥號、握手與功能檢查)都在期限內,與 hook 管理同一套。
    private func sendCodexPaneTitle(
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await withinDeadline(HostCommandDeadline.standard) { connection in
            let welcome = try await connection.hostServiceInfo()
            guard welcome.features?.contains(Self.codexPaneTitleFeature) == true else {
                throw HostServiceError.hostServiceUpdateRequired(.codexPaneTitle, installedVersion: welcome.hostServiceVersion)
            }
            return try await connection.sendKeepingErrors(make)
        }
        guard case .errorMessage(let message) = reply else { return reply }
        throw Self.codexPaneTitleError(for: message)
    }

    private static func setting(_ wire: HostServiceProtocol.CodexPaneTitleSetting) -> CodexPaneTitleSetting {
        let state: CodexPaneTitleSetting.State =
            switch wire.state {
            case .enabled: .enabled
            case .notEnabled: .notEnabled
            case .codexNotFound: .codexNotFound
            case .configUnreadable: .configUnreadable
            case .unrecognized: .unknown
            }
        return CodexPaneTitleSetting(state: state, installedByPurrdr: wire.installedByPurrdr, path: wire.path)
    }

    private static func skipped(_ wire: HostServiceProtocol.CodexPaneTitleRestoreSkipped) -> CodexPaneTitleRestoreOutcome.Skipped {
        switch wire {
        case .notInstalledByPurrdr: .notInstalledByPurrdr
        case .userConfigured: .userConfigured
        case .alreadyRemoved: .alreadyRemoved
        case .unrecognized: .unknown
        }
    }

    private static func codexPaneTitleError(for message: HostServiceProtocol.ErrorMessage) -> any Error {
        switch message.code {
        case .codexPaneTitleConfigNotFound: CodexPaneTitleError.configNotFound
        case .codexPaneTitleConfigUnsafe: CodexPaneTitleError.configUnsafe
        case .codexPaneTitlePermissionDenied: CodexPaneTitleError.permissionDenied
        case .codexPaneTitleFailed: CodexPaneTitleError.failed(message.message)
        case .hostWriteFailed: CodexPaneTitleError.hostWriteFailed(message.message)
        default: error(for: message)
        }
    }
}
