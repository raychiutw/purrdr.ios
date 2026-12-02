import Foundation
import PurrdrCore

/// 經主機服務讀寫主機主題(`herdr_theme.read`、`theme_reference.*`;SSH 橋接與 HTTPS 共用)。
/// 主機服務沒宣告 `herdr_theme`(太舊)時照實回報,不退回 SSH。
public struct HostServiceTheme: HostThemeProviding {
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func inspect() async throws -> HostThemeInspection {
        let reply = try await exchange { .themeReferenceStatus(.init(requestId: $0)) }
        guard case .themeReferenceStatusResult(let status) = reply else { throw HostServiceError.unexpectedResponse }
        return HostThemeInspection(user: nil, isInstalled: status.installed)
    }

    public func install() async throws {
        let reply = try await exchange { .themeReferenceInstall(.init(requestId: $0)) }
        guard case .themeReferenceInstallResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func restore() async throws {
        let reply = try await exchange { .themeReferenceRemove(.init(requestId: $0)) }
        guard case .themeReferenceRemoveResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func readTheme(ifChangedFrom known: HostFileVersion?) async throws -> HostFileUpdate<HostTheme> {
        let knownVersion = known?.checksum
        let reply = try await exchange { .herdrThemeRead(.init(requestId: $0, knownVersion: knownVersion)) }
        guard case .herdrThemeReadResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        if result.unchanged { return .unchanged }
        let toml = result.state == .theme ? result.toml : nil
        return .changed(HostTheme(config: HerdrThemeConfig(toml: toml)), version: result.version.map { HostFileVersion(checksum: $0) })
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
