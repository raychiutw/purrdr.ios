import Foundation
import PurrdrCore

/// 經主機服務還原舊版 app 加進主機的公鑰(`authorized_key.restore`;SSH 橋接與 HTTPS 共用)。
/// 主機服務沒宣告 `authorized_key_restore`(太舊)時照實回報,不退回 SSH。
public struct HostServiceDeviceKeyRestore: DeviceKeyRestoring {
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func restore(_ key: SSHPublicKey) async throws -> DeviceKeyRestoreOutcome {
        let welcome = try await connection.hostServiceInfo()
        guard welcome.features?.contains("authorized_key_restore") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.authorizedKeyRestore, installedVersion: welcome.hostServiceVersion)
        }
        let publicKey = key.openSSH
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) {
            try await connection.sendKeepingErrors { .authorizedKeyRestore(.init(requestId: $0, publicKey: publicKey)) }
        }
        if case .errorMessage(let message) = reply {
            switch message.code {
            case .hostWriteFailed: throw DeviceKeyRestoreError.hostWriteFailed(message.message)
            case .invalidMessage: throw DeviceKeyRestoreError.invalidKey
            default: throw HTTPSHostConnection.error(for: message)
            }
        }
        guard case .authorizedKeyRestoreResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return DeviceKeyRestoreOutcome(result)
    }
}
