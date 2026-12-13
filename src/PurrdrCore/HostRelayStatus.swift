import Foundation

/// 主機服務回報的中繼狀態裡 app 用到的部分(`relay.status.result`):已裝的配對金鑰雜湊與後台標註的「需要更新」(purrdr.ios#1312)。
public struct HostRelayStatus: Equatable, Sendable {
    public let keyHash: String?
    /// 主機從後台領到的憑證標註中繼版本太舊;舊版主機沒有這個欄位,視為 `false`。
    public let updateRequired: Bool
    /// 後台的最低中繼版本;只在 `updateRequired` 時有值。
    public let minRelayVersion: String?
    /// 目前經中繼連線中的 app 數。
    public let connectedApps: Int
    /// 主機記到的當日用量;舊版主機沒有這些欄位時為 `nil`。
    public let usage: RelayUsage?

    public init(
        keyHash: String? = nil, updateRequired: Bool = false, minRelayVersion: String? = nil, connectedApps: Int = 0, usage: RelayUsage? = nil
    ) {
        self.keyHash = keyHash
        self.updateRequired = updateRequired
        self.minRelayVersion = updateRequired ? minRelayVersion : nil
        self.connectedApps = connectedApps
        self.usage = usage
    }

    public init(_ result: HostServiceProtocol.RelayStatusResult) {
        // 日期與數字要同時有才算有用量;只缺一個方向的數字當成 0。
        let usage: RelayUsage? =
            if let date = result.usageDate, result.messagesReceivedToday != nil || result.messagesSentToday != nil {
                RelayUsage(date: date, messagesReceived: result.messagesReceivedToday ?? 0, messagesSent: result.messagesSentToday ?? 0)
            } else {
                nil
            }
        self.init(
            keyHash: result.keyHash, updateRequired: result.updateRequired ?? false, minRelayVersion: result.minRelayVersion,
            connectedApps: result.apps, usage: usage)
    }
}

/// 讀主機的中繼狀態(`relay.status`);連線型別依主機服務支援與否實作。
public protocol HostRelayStatusReading: Sendable {
    func relayStatus() async throws -> HostRelayStatus
}
