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
    /// 今日額度用完(後台 `relay_quota_exhausted`、中繼服務 429;UTC 0:00 恢復,#980 的畫面處理)。
    case quotaExhausted
    /// 後台說這位會員不能用中繼模式(`relay_not_enabled`);營運者開通已取消,現在對應「沒綁定 Cloudflare 帳號」。
    case notEnabled
    /// 配對金鑰不認得或已撤銷(`relay_pairing_invalid`):要重新啟用。
    case pairingInvalid
    /// 中繼服務關閉連線(4429 是今日額度用完,#980)。
    case closed(code: Int?)

    public var requiresAppUpdate: Bool { self == .unsupportedSuite || self == .unsupportedResumeVersion }

    /// 中繼服務在額度用完時關閉連線用的 close code。
    public static let quotaCloseCode = 4429

    /// 今日額度用完:後台的錯誤碼,或連線被中繼以 4429 關閉。
    public var isQuotaExhausted: Bool {
        self == .quotaExhausted || self == .closed(code: Self.quotaCloseCode)
    }

    /// 額度用完、裝置已滿或沒開通:換個時間或由使用者到主機設定改連線方式才會好,app 不持續重撥、不自動換連線方式。
    public var isLimit: Bool {
        isQuotaExhausted || self == .deviceLimit || self == .notEnabled
    }

    /// 這個失敗之後多久再重撥:額度用完等到下一個 UTC 0:00,沒開通 1 小時,其餘 300 秒(#980)。
    public func retryDelay(now: Date) -> TimeInterval {
        if isQuotaExhausted { return Self.secondsUntilNextUTCMidnight(from: now) }
        if self == .notEnabled { return 3600 }
        return 300
    }

    static func secondsUntilNextUTCMidnight(from now: Date) -> TimeInterval {
        let day: TimeInterval = 86_400
        let elapsed = now.timeIntervalSince1970.truncatingRemainder(dividingBy: day)
        return day - (elapsed < 0 ? elapsed + day : elapsed)
    }
}
