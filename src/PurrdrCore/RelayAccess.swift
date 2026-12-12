import Foundation

/// 主機對 `relay.access` 的回覆整理成 app 用的樣子(purrdr.host#334、ADR-0032):已核准的裝置讀自己的中繼資訊。
/// 每次讀取主機都會換新的 app 金鑰、舊的立即失效,所以只在使用者明確改用中繼時讀一次,拿到就要存下。
public struct RelayAccessGrant: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    /// 中繼服務網址(`https://…`)。
    public let relayURL: String
    /// 房間 id(主機中繼金鑰的 SHA-256)。
    public let roomID: String
    /// 這台裝置新的 app 金鑰;不進 log。
    public let appKey: String
    /// 主機的 Noise 公鑰(64 位小寫 hex),取自經過身分驗證的 welcome。
    public let hostPublicKey: String

    public init(relayURL: String, roomID: String, appKey: String, hostPublicKey: String) {
        self.relayURL = relayURL
        self.roomID = roomID
        self.appKey = appKey
        self.hostPublicKey = hostPublicKey
    }

    public var description: String { "RelayAccessGrant(<redacted>)" }
    public var debugDescription: String { description }
}

/// `relay.access` 的結果:主機設了中繼就給資訊,沒設(或沒啟用中繼模式)就是 `notConfigured`,主機不換金鑰。
public enum RelayAccessReading: Sendable, Equatable {
    case granted(RelayAccessGrant)
    case notConfigured
}
