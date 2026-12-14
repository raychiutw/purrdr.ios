import Foundation
import PurrdrCore

/// 經主機服務查詢與移除主題參考檔(`theme_reference.status`、`remove`;SSH 橋接與 HTTPS 共用)。
/// 主機服務沒宣告 `herdr_theme`(太舊)時照實回報，不送訊息。
public struct HostServiceThemeReference: HostThemeReferenceClearing {
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func isInstalled() async throws -> Bool {
        let reply = try await exchange { .themeReferenceStatus(.init(requestId: $0)) }
        guard case .themeReferenceStatusResult(let status) = reply else { throw HostServiceError.unexpectedResponse }
        return status.installed
    }

    public func remove() async throws {
        let reply = try await exchange { .themeReferenceRemove(.init(requestId: $0)) }
        guard case .themeReferenceRemoveResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    private func exchange(_ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage) async throws -> HostServiceProtocol.ServerMessage {
        let welcome = try await connection.hostServiceInfo()
        guard welcome.features?.contains("herdr_theme") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.herdrTheme, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) { try await connection.sendKeepingErrors(make) }
        if case .errorMessage(let message) = reply { throw HTTPSHostConnection.error(for: message) }
        return reply
    }
}
