import Foundation
import PurrdrCore

/// 經主機服務開關 Codex 啟動器(`codex_launcher.status`／`install`／`remove`;SSH 橋接與 HTTPS 共用)。
/// 主機服務沒宣告 `codex_launcher`(太舊)時照實回報,不退回 SSH。
public struct HostServiceCodexLauncher: CodexLauncherProviding {
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func inspect() async throws -> CodexLauncherInspection {
        let reply = try await exchange { .codexLauncherStatus(.init(requestId: $0)) }
        guard case .codexLauncherStatusResult(let status) = reply else { throw HostServiceError.unexpectedResponse }
        return CodexLauncherInspection(isInstalled: status.installed, isSupported: status.supported)
    }

    public func install() async throws {
        let reply = try await exchange { .codexLauncherInstall(.init(requestId: $0)) }
        guard case .codexLauncherInstallResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func restore() async throws {
        let reply = try await exchange { .codexLauncherRemove(.init(requestId: $0)) }
        guard case .codexLauncherRemoveResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    private func exchange(_ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage) async throws -> HostServiceProtocol.ServerMessage {
        let welcome = try await connection.hostServiceInfo()
        guard welcome.features?.contains("codex_launcher") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.codexLauncher, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) { try await connection.sendKeepingErrors(make) }
        if case .errorMessage(let message) = reply { throw HTTPSHostConnection.error(for: message) }
        return reply
    }
}
