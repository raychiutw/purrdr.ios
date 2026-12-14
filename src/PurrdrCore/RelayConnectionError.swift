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
    /// 中繼服務不認得這台裝置的 app 金鑰或房間(401 `relay_unauthorized`,或關閉碼 4001 之後重連):金鑰被撤銷或主機換了金鑰,要重新配對。
    case pairingInvalid
    /// 中繼服務關閉連線。
    case closed(code: Int?)
    /// 連線升級被中繼拒絕,而且不是已知的 401、409、503(例如 404、426、500):帶著狀態碼讓進階資訊看得出原因。重試可能好,所以不算致命。
    case upgradeRejected(status: Int)

    public var requiresAppUpdate: Bool { self == .unsupportedSuite || self == .unsupportedResumeVersion }

    /// 裝置已滿:換個時間或由使用者到主機設定改連線方式才會好,app 不持續重撥、不自動換連線方式。
    public var isLimit: Bool { self == .deviceLimit }

    /// 這個失敗之後多久再重撥:300 秒(#980)。
    public var retryDelay: TimeInterval { 300 }
}
