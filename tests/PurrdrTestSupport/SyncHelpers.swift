import Foundation
import PurrdrCore

extension SyncedHost {
    public init(_ host: HostConfiguration, modifiedAt: Date, icon: String? = nil) {
        guard let synced = SyncedHost(syncing: host, modifiedAt: modifiedAt, icon: icon) else {
            preconditionFailure("測試用的主機不能是中繼主機")
        }
        self = synced
    }
}
