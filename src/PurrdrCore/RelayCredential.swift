import Foundation

/// 一次連線要用的房間金鑰憑證(purrdr.host#ADR-0032):中繼服務網址(`wss://`)、房間 id、這台裝置的 app 金鑰。
/// app 金鑰不進 log 與診斷;字串表示遮蔽它。
public struct RelayCredential: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let url: URL
    public let room: String
    public let appKey: String

    public init(url: URL, room: String, appKey: String) {
        self.url = url
        self.room = room
        self.appKey = appKey
    }

    public var description: String { "RelayCredential(<redacted>)" }
    public var debugDescription: String { description }
}

/// 中繼服務的網址還拿不到:連線端不猜網址,明確失敗;畫面文字由上層決定。
public enum RelayEndpointError: Error, Equatable, Sendable {
    /// 這台主機沒有記中繼服務網址(舊版設定),或這支手機沒有這台主機的 app 金鑰:要重新設定中繼。
    case notConfigured
}
