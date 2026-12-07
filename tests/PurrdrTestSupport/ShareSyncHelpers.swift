import Foundation
import PurrdrCore

/// 測試用:非中繼主機一定有分享連結與同步形狀,直接取值(正式程式的入口回傳 `nil` 表示中繼主機不適用)。
extension HostShareLink {
    public static func url(for host: HostConfiguration) -> URL {
        guard let url = url(sharing: host) else { preconditionFailure("測試用的主機不能是中繼主機") }
        return url
    }
}

extension SharedHost {
    public init(_ host: HostConfiguration) {
        guard let shared = SharedHost(sharing: host) else { preconditionFailure("測試用的主機不能是中繼主機") }
        self = shared
    }
}

extension SyncedHost {
    public init(_ host: HostConfiguration, modifiedAt: Date, icon: String? = nil) {
        guard let synced = SyncedHost(syncing: host, modifiedAt: modifiedAt, icon: icon) else {
            preconditionFailure("測試用的主機不能是中繼主機")
        }
        self = synced
    }
}
