import Foundation
import PurrdrCore

/// beta app 啟動時的主機服務檢查規則(#962,接 #883 的更新頻道)。
///
/// 正式環境完全不受影響;beta 環境下,只有已加入 beta 頻道的主機才拿最新 beta 比較,
/// stable 主機維持原本拿正式版比較的提示。
public enum BetaHostServiceCheck {
    /// 這個 app 環境要不要在啟動時做 beta 檢查。
    public static func shouldCheck(app: AppEnvironment) -> Bool {
        app == .beta
    }

    /// 要提示更新到的 beta 版本;不用提示(不在 beta 頻道、已是最新、比最新還新、版本看不懂、取不到)時 `nil`。
    public static func offeredVersion(installed: String, channel: HostUpdateChannel?, latestBeta: String?) -> String? {
        guard channel == .beta, let latestBeta, let installedVersion = HostServiceVersion(installed),
            let latestVersion = HostServiceVersion(latestBeta)
        else { return nil }
        return installedVersion.precedes(latestVersion) ? latestBeta : nil
    }
}
