import Foundation
import PurrdrCore

/// 裝置撤銷自己的權杖(`device.revoke_self`;SSH 橋接沒有 HTTP 可用 `POST /v1/revoke` 時走這條)。
/// 主機回結果後以 1000(`device_revoked`)關閉連線,那是預期的結束。
public struct HostServiceDeviceRevokeSelf: Sendable {
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    /// 撤銷這條連線用的權杖,回傳主機報的 `device_id`;主機服務沒宣告 `device_revoke_self` 時不送,要求更新。
    public func revoke() async throws -> String {
        let welcome = try await connection.hostServiceInfo()
        guard welcome.features?.contains("device_revoke_self") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.deviceRevokeSelf, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) {
            try await connection.sendKeepingErrors { .deviceRevokeSelf(.init(requestId: $0)) }
        }
        if case .errorMessage(let message) = reply { throw HTTPSHostConnection.error(for: message) }
        guard case .deviceRevokeSelfResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.deviceId
    }
}
