import Foundation

/// 主機服務回報的中繼狀態裡 app 用到的部分(`relay.status.result`):已裝的配對金鑰雜湊與後台標註的「需要更新」(purrdr.ios#1312)。
public struct HostRelayStatus: Equatable, Sendable {
    public let keyHash: String?
    /// 主機從後台領到的憑證標註中繼版本太舊;舊版主機沒有這個欄位,視為 `false`。
    public let updateRequired: Bool
    /// 後台的最低中繼版本;只在 `updateRequired` 時有值。
    public let minRelayVersion: String?

    public init(keyHash: String? = nil, updateRequired: Bool = false, minRelayVersion: String? = nil) {
        self.keyHash = keyHash
        self.updateRequired = updateRequired
        self.minRelayVersion = updateRequired ? minRelayVersion : nil
    }

    public init(_ result: HostServiceProtocol.RelayStatusResult) {
        self.init(keyHash: result.keyHash, updateRequired: result.updateRequired ?? false, minRelayVersion: result.minRelayVersion)
    }
}
