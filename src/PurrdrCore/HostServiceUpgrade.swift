import Foundation

/// app 要求的主機服務版本(ADR-0018):單一最低版本,取代逐項功能的門檻。主機較新一律可用。
public enum HostServiceRequirement {
    /// 正式與 Beta App 共用的最低版本(2027-01-02 使用者決定,從 0.29.1 提高)。
    /// 提高它要等主機服務穩定版發行、`vendor/purrdr-host/VERSION` 同步之後。
    /// 比較只看數字(`HostServiceVersion` 的 `>=`),所以 `0.30.0-beta.N` 都算達到。
    public static let minimumVersion = HostServiceVersion(0, 30, 0)

    /// 回報 `installedVersion` 的主機服務夠不夠新;沒回報或看不懂的版本算不夠。
    public static func isSatisfied(by installedVersion: String?) -> Bool {
        guard let installed = installedVersion.flatMap(HostServiceVersion.init) else { return false }
        return installed >= minimumVersion
    }

    /// 第一個有管理指令(`host_service.status`、`host_service.update`)的主機服務版本;兩個訊息的必要欄位到現在沒有變
    /// (purrdr.host 的 host-service-v0.6.1 到 v0.30.0 逐版核對過)。
    public static let firstUpdatableVersion = HostServiceVersion(0, 6, 1)

    /// 能不能從 app 檢查更新與更新這台主機:低於最低版本也可以,否則太舊的主機永遠無法從 app 更新。
    /// 只給這兩個指令用,其他功能一律看 `isSatisfied`。
    public static func canUpdateFromApp(installedVersion: String?) -> Bool {
        guard let installed = installedVersion.flatMap(HostServiceVersion.init) else { return false }
        return installed >= firstUpdatableVersion
    }

    /// 握手 `features` 一定要有的能力(版本號之外的保證:0.56.0 的主機版號未定,以能力旗標判斷)。
    public static let requiredCapabilities = ["conversation_channel"]

    /// 版本夠新、且握手回報的 `features` 含全部必要能力;沒回報 `features` 算沒有。
    public static func isSatisfied(by installedVersion: String?, features: [String]?) -> Bool {
        guard isSatisfied(by: installedVersion), let features else { return false }
        return requiredCapabilities.allSatisfy(features.contains)
    }

    /// 握手明確回報了 `features` 卻缺必要能力;沒回報是未知(舊版主機,由版本檢查處理),不算缺。
    public static func lacksRequiredCapability(features: [String]?) -> Bool {
        guard let features else { return false }
        return !requiredCapabilities.allSatisfy(features.contains)
    }
}

/// 記住哪些主機已經問過「更新主機服務」(只存在這支裝置)。
@MainActor
public protocol HostServiceUpgradePromptStore: AnyObject {
    func promptedHosts() -> Set<UUID>
    func setPromptedHosts(_ hosts: Set<UUID>)
}

/// 只在記憶體:測試與 UI 測試用。
@MainActor
public final class InMemoryHostServiceUpgradePromptStore: HostServiceUpgradePromptStore {
    private var hosts: Set<UUID> = []

    public init() {}

    public func promptedHosts() -> Set<UUID> { hosts }
    public func setPromptedHosts(_ hosts: Set<UUID>) { self.hosts = hosts }
}

/// 存在 `UserDefaults`。
@MainActor
public final class UserDefaultsHostServiceUpgradePromptStore: HostServiceUpgradePromptStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "hostServiceUpgradePrompted") {
        self.defaults = defaults
        self.key = key
    }

    public func promptedHosts() -> Set<UUID> {
        Set((defaults.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    public func setPromptedHosts(_ hosts: Set<UUID>) {
        defaults.set(hosts.map(\.uuidString).sorted(), forKey: key)
    }
}

/// 舊主機各問一次:自動詢問只發生一次,之後只能使用者自己再開。
@MainActor
public final class HostServiceUpgradePrompts {
    private let store: any HostServiceUpgradePromptStore

    public init(store: any HostServiceUpgradePromptStore) {
        self.store = store
    }

    /// 這台主機要不要自動跳出更新詢問:要更新、而且從沒問過。
    public func shouldAutoPrompt(host: UUID, needsUpgrade: Bool) -> Bool {
        needsUpgrade && !store.promptedHosts().contains(host)
    }

    /// 記下已問過(不論使用者怎麼回答)。
    public func markPrompted(_ host: UUID) {
        store.setPromptedHosts(store.promptedHosts().union([host]))
    }

    /// 刪除主機時忘記紀錄。
    public func forget(_ host: UUID) {
        store.setPromptedHosts(store.promptedHosts().subtracting([host]))
    }
}

/// 更新前要告知的事。
public enum HostServiceUpgradeNotice {
    /// 正在工作中的 Agent 數;更新會重啟主機服務,同意畫面先告知。
    public static func workingAgentCount(in agents: [Agent]) -> Int {
        agents.filter { $0.status == .working }.count
    }
}
