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
}

extension HTTPSHostConnection: HostRelayStatusReading {
    public func relayStatus() async throws -> HostRelayStatus {
        try await HostServiceRelayStatusReader(connection: self).status()
    }
}
