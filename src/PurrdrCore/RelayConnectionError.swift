import Foundation

/// 中繼模式特有的連線失敗(診斷與重連等待用;畫面文字由 `HostErrorText` 決定)。
/// 放在核心:重連等待(`retryDelay`)與畫面說明(`HostErrorText`、`ConnectionDiagnosis`)都要認得它。
public enum RelayConnectionError: Error, Equatable, Sendable {
    /// 這台主機已有 3 支 app 在連線(#980 的畫面處理)。
    case deviceLimit
    /// 主機處理不及丟掉這條連線;要重連重新握手。
    case overloaded
    case unsupportedSuite
    /// 主機不認得 app 的接回協定版本(`relay_unsupported_version`,#982):app 太舊或太新,不重試。
    case unsupportedResumeVersion
    case handshakeFailed
    /// 後台說這位會員還沒綁定自己的 Cloudflare 帳號(`relay_not_bound`)。
    case notBound
    /// 配對金鑰不認得或已撤銷(`relay_pairing_invalid`):要重新啟用。
    case pairingInvalid
    /// 中繼服務關閉連線。
    case closed(code: Int?)

    public var requiresAppUpdate: Bool { self == .unsupportedSuite || self == .unsupportedResumeVersion }

    /// 裝置已滿或沒綁定:換個時間或由使用者到主機設定改連線方式才會好,app 不持續重撥、不自動換連線方式。
    public var isLimit: Bool {
        self == .deviceLimit || self == .notBound
    }

    /// 這個失敗之後多久再重撥:沒綁定 1 小時,其餘 300 秒(#980)。
    public var retryDelay: TimeInterval { self == .notBound ? 3600 : 300 }
}
