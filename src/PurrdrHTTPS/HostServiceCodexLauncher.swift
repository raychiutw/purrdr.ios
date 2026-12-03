import Foundation
import PurrdrCore

/// 經主機服務開關 Codex 啟動器(`codex_launcher.status`／`install`／`remove`;SSH 橋接與 HTTPS 共用)。
public struct HostServiceCodexLauncher: CodexLauncherProviding {
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func inspect() async throws -> CodexLauncherInspection {
        throw HostServiceError.unexpectedResponse
    }

    public func install() async throws {
        throw HostServiceError.unexpectedResponse
    }

    public func restore() async throws {
        throw HostServiceError.unexpectedResponse
    }
}
