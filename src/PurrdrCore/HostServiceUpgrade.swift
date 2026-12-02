import Foundation

/// app 要求的主機服務版本(ADR-0018):單一最低版本,取代逐項功能的門檻。
public enum HostServiceRequirement {
    public static let minimumVersion = HostServiceVersion(0, 0, 0)

    public static func isSatisfied(by installedVersion: String?) -> Bool { true }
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

/// 舊主機各問一次:自動詢問只發生一次,之後只能使用者自己再開。
@MainActor
public final class HostServiceUpgradePrompts {
    public init(store: any HostServiceUpgradePromptStore) {}

    public func shouldAutoPrompt(host: UUID, needsUpgrade: Bool) -> Bool { true }
    public func markPrompted(_ host: UUID) {}
    public func forget(_ host: UUID) {}
}

/// 更新前要告知的事。
public enum HostServiceUpgradeNotice {
    public static func workingAgentCount(in agents: [Agent]) -> Int { 0 }
}

/// 存在 `UserDefaults`。
@MainActor
public final class UserDefaultsHostServiceUpgradePromptStore: HostServiceUpgradePromptStore {
    public init(defaults: UserDefaults = .standard, key: String = "hostServiceUpgradePrompted") {}

    public func promptedHosts() -> Set<UUID> { [] }
    public func setPromptedHosts(_ hosts: Set<UUID>) {}
}
