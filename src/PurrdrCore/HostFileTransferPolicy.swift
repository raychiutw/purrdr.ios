import Foundation

/// 主機檔案管理的上傳與下載大小規則(#1138、spec #1131 故事 24、25):app 端判斷,主機另外也有自己的上限。
///
/// - 單檔硬上限 1 GiB(`absoluteMaximum`)。
/// - 直連(SSH、HTTPS):上傳與下載上限 200 MiB,超過說明、不傳。
/// - 中繼:超過 10 MiB 先提示會用掉中繼額度(使用者同意才傳),超過 50 MiB 不給傳、建議改用直連。
/// 數字實測後再調,集中在這裡。
public enum HostFileTransferPolicy {
    /// 單檔硬上限:1 GiB。
    public static let absoluteMaximum = 1_073_741_824
    /// 直連的上傳與下載上限:200 MiB。
    public static let directMaximum = 200 * 1_048_576
    /// 中繼:超過這個大小先提示會用掉額度。
    public static let relayConfirmationThreshold = 10 * 1_048_576
    /// 中繼:超過這個大小不給傳。
    public static let relayMaximum = 50 * 1_048_576

    /// 這次傳輸走哪條路。
    public enum Route: Sendable, Equatable {
        case direct
        case relay

        /// 主機的連線方式:中繼模式走中繼,其餘都是直連。
        public init(_ method: HostConfiguration.ConnectionMethod) {
            self = method == .relay ? .relay : .direct
        }
    }

    /// 傳輸前的判斷結果。
    public enum Verdict: Sendable, Equatable {
        /// 可以直接傳。
        case allowed
        /// 經中繼、超過 10 MiB:先請使用者確認會用掉中繼額度。
        case confirmRelayQuota
        /// 經中繼、超過 50 MiB:不給傳,建議改用直連。
        case tooLargeForRelay
        /// 直連、超過 200 MiB:不給傳。
        case tooLargeForDirect
        /// 超過主機端的單檔上限(`files.roots` 的 `limits.file_maximum_bytes`,或 1 GiB 硬上限)。
        case exceedsHostLimit(limit: Int)
    }

    /// - Parameters:
    ///   - size: 檔案大小(bytes)。
    ///   - hostMaximum: 主機回報的單檔上限;`nil` 只用 1 GiB 硬上限。
    public static func evaluate(size: Int, route: Route, hostMaximum: Int? = nil) -> Verdict {
        let ceiling = min(absoluteMaximum, hostMaximum ?? absoluteMaximum)
        let routeMaximum = route == .direct ? directMaximum : relayMaximum
        if size > min(routeMaximum, ceiling) {
            // 主機的上限比這條路的上限還低時,說明是主機的限制;否則說明這條路的上限。
            if ceiling < routeMaximum { return .exceedsHostLimit(limit: ceiling) }
            return route == .direct ? .tooLargeForDirect : .tooLargeForRelay
        }
        if route == .relay, size > relayConfirmationThreshold { return .confirmRelayQuota }
        return .allowed
    }
}
