import Foundation
import PurrdrCore

// 主機服務的中繼狀態查詢(`relay.status`,主機服務 0.58.0 起)。啟用中繼不再經既有連線安裝(purrdr.host#ADR-0032):
// app 產生設定碼、使用者在主機上執行 `purrdr relay set`,所以這裡沒有安裝與後台註冊。

public enum RelayEnrollmentError: Error, Equatable, Sendable {
    /// 這台主機的主機服務不支援中繼模式(太舊或沒啟用)。
    case hostLacksRelay
}

/// 經現有的主機連線送 `relay.status`,並讀主機的 Noise 公鑰。
public struct HostServiceRelayStatusReader: Sendable {
    let connection: HTTPSHostConnection
    /// 主機標註中繼需要更新時通知(與後台標註同樣處理,purrdr.ios#1312)。
    let onUpdateRequired: (@Sendable () -> Void)?

    public init(connection: HTTPSHostConnection, onUpdateRequired: (@Sendable () -> Void)? = nil) {
        self.connection = connection
        self.onUpdateRequired = onUpdateRequired
    }

    public func hostNoisePublicKey() async throws -> Data {
        let welcome = try await connection.hostServiceInfo()
        guard HostServiceFeature.relayMode.isAdvertised(in: welcome.features), let identity = welcome.hostIdentity,
              let key = Self.data(hex: identity.noisePublicKey), key.count == 32
        else { throw RelayEnrollmentError.hostLacksRelay }
        return key
    }

    /// 讀主機的中繼狀態(`relay.status`);主機標註需要更新時同時通知 `onUpdateRequired`。
    public func status() async throws -> HostRelayStatus {
        let connection = connection
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) {
            try await connection.sendKeepingErrors { .relayStatus(.init(requestId: $0)) }
        }
        if case .errorMessage(let error) = reply { throw HTTPSHostConnection.error(for: error) }
        guard case .relayStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        let status = HostRelayStatus(result)
        if status.updateRequired { onUpdateRequired?() }
        return status
    }

    /// 讀這台裝置的中繼資訊(`relay.access`,只走 HTTPS／SSH 橋接,**不走中繼連線**:主機換新金鑰後舊金鑰的連線會被關閉)。
    /// 主機沒宣告 `relay_access` 或沒有身分公鑰時丟 `RelayEnrollmentError.hostLacksRelay`,不送請求(送了會換掉金鑰)。
    public func access() async throws -> RelayAccessReading {
        let welcome = try await connection.hostServiceInfo()
        guard HostServiceFeature.relayAccess.isAdvertised(in: welcome.features), let identity = welcome.hostIdentity,
              let key = Self.data(hex: identity.noisePublicKey), key.count == 32
        else { throw RelayEnrollmentError.hostLacksRelay }
        let connection = connection
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) {
            try await connection.sendKeepingErrors { .relayAccess(.init(requestId: $0)) }
        }
        if case .errorMessage(let error) = reply { throw HTTPSHostConnection.error(for: error) }
        guard case .relayAccessResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        guard result.paired, let relayURL = result.relayUrl, let roomID = result.roomId, let appKey = result.appKey else { return .notConfigured }
        let hostPublicKey = key.map { String(format: "%02x", $0) }.joined()
        return .granted(RelayAccessGrant(relayURL: relayURL, roomID: roomID, appKey: appKey, hostPublicKey: hostPublicKey))
    }

    /// 嚴格的 ASCII 十六進位解碼(與主機身分驗證共用同一份,不收正負號與非 ASCII)。
    package static func data(hex: String) -> Data? { HostIdentityVerifier.bytes(hex: hex) }
}

extension HTTPSHostConnection: HostRelayStatusReading {
    public func relayStatus() async throws -> HostRelayStatus {
        try await HostServiceRelayStatusReader(connection: self).status()
    }
}
