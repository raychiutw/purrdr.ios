import Foundation
import PurrdrCore

// 主機服務的中繼狀態查詢(`relay.status`,主機服務 0.58.0 起)。啟用中繼不再經既有連線安裝(purrdr.host#ADR-0032):
// app 產生設定碼、使用者在主機上執行 `purrdr relay set`,所以這裡沒有安裝與後台註冊。

/// 主機不能做中繼的原因。
public enum RelayHostSupportError: Error, Equatable, Sendable {
    /// 這台主機的主機服務不支援中繼模式(太舊或沒啟用)。
    case hostLacksRelay
    /// 重新配對或換中繼服務時,掃到的主機不是這組連線原本釘住的那台(主機公鑰不同,#1375)。
    case differentHost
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
    /// 主機沒宣告 `relay_access` 或沒有身分公鑰時丟 `RelayHostSupportError.hostLacksRelay`,不送請求(送了會換掉金鑰)。
    public func access() async throws -> RelayAccessReading {
        var welcome = try await connection.hostServiceInfo()
        // 主機只在設好中繼之後才宣告 `relay_access`,而連線通常早就建立了:手上的 welcome 是設定之前的舊清單,
        // 直接判斷會把剛設好的主機當成不支援,使用者被推去重新配對(purrdr.ios#1331 熱修)。
        // 清單沒有它時先重新握手拿最新的;有宣告就不動連線。
        if !HostServiceFeature.relayAccess.isAdvertised(in: welcome.features) {
            await connection.disconnect()
            welcome = try await connection.hostServiceInfo()
        }
        guard HostServiceFeature.relayAccess.isAdvertised(in: welcome.features), let identity = welcome.hostIdentity,
              let key = HostIdentityVerifier.bytes(hex: identity.noisePublicKey), key.count == 32
        else { throw RelayHostSupportError.hostLacksRelay }
        let connection = connection
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) {
            try await connection.sendKeepingErrors { .relayAccess(.init(requestId: $0)) }
        }
        if case .errorMessage(let error) = reply { throw HTTPSHostConnection.error(for: error) }
        guard case .relayAccessResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        guard result.paired, let relayURL = result.relayUrl, let roomID = result.roomId, let appKey = result.appKey else { return .notConfigured }
        let hostPublicKey = key.lowercaseHex
        return .granted(RelayAccessGrant(relayURL: relayURL, roomID: roomID, appKey: appKey, hostPublicKey: hostPublicKey))
    }
}

extension HTTPSHostConnection: HostRelayStatusReading {
    public func relayStatus() async throws -> HostRelayStatus {
        try await HostServiceRelayStatusReader(connection: self).status()
    }
}
