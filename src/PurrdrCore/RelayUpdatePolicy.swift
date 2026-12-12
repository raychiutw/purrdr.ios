/// 中繼只往新版更新的規則(purrdr.ios#1312):版本比較只在這裡;自動更新與「要更新 App」兩種情況互斥。
public enum RelayUpdatePolicy {
    /// 打包版與已部署版的關係;任一邊看不懂是 `incomparable`。
    public enum Relation: Sendable, Equatable {
        case bundledNewer, same, deployedNewer, incomparable
    }

    public static func relation(bundledVersion: String, deployedVersion: String) -> Relation {
        guard let bundled = HostServiceVersion(bundledVersion), let deployed = HostServiceVersion(deployedVersion) else { return .incomparable }
        if deployed.precedes(bundled) { return .bundledNewer }
        return bundled.precedes(deployed) ? .deployedNewer : .same
    }

    /// 打包版比已部署的新才自動更新;已部署的版本看不懂時,打包版看得懂就更新(與部署時「查不到版本」一致)。
    public static func shouldAutoUpdate(bundledVersion: String, deployedVersion: String) -> Bool {
        switch relation(bundledVersion: bundledVersion, deployedVersion: deployedVersion) {
        case .bundledNewer: true
        case .incomparable: HostServiceVersion(bundledVersion) != nil
        case .same, .deployedNewer: false
        }
    }

    /// 後台說需要更新、但這版 App 的打包版沒有比已部署的新:更新中繼之前得先更新 App。
    public static func needsAppUpdate(bundledVersion: String, deployedVersion: String, updateRequired: Bool) -> Bool {
        updateRequired && !shouldAutoUpdate(bundledVersion: bundledVersion, deployedVersion: deployedVersion)
    }
}
