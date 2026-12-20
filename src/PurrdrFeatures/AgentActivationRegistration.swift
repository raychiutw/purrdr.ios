import Foundation
import PurrdrCore

/// 哪些主機已做過「升級時登記」(#1488、purrdr.host#381):每台主機只做一次,存這支裝置、不同步。
public protocol AgentRegistrationStoring: AnyObject, Sendable {
    func isRegistered(hostKey: String) -> Bool
    func markRegistered(hostKey: String)
    func forget(hostKey: String)
}

/// 記憶體實作(測試與 UI 測試)。
public final class InMemoryAgentRegistrations: AgentRegistrationStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: Set<String> = []
    public init() {}
    public func isRegistered(hostKey: String) -> Bool { lock.withLock { keys.contains(hostKey) } }
    public func markRegistered(hostKey: String) { lock.withLock { _ = keys.insert(hostKey) } }
    public func forget(hostKey: String) { lock.withLock { _ = keys.remove(hostKey) } }
}

/// 存在 `UserDefaults`(`agentActivationRegistered`:主機鍵陣列)。
public final class UserDefaultsAgentRegistrations: AgentRegistrationStoring, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "agentActivationRegistered"
    private let lock = NSLock()
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var keys: Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }
    public func isRegistered(hostKey: String) -> Bool { lock.withLock { keys.contains(hostKey) } }
    public func markRegistered(hostKey: String) {
        lock.withLock { defaults.set(keys.union([hostKey]).sorted(), forKey: key) }
    }
    public func forget(hostKey: String) {
        lock.withLock { defaults.set(keys.subtracting([hostKey]).sorted(), forKey: key) }
    }
}

/// 升級登記(#1488、spec #1483):升級後第一次連上新版主機服務,主機還沒有這支裝置的任何啟用紀錄、手機本機有啟用清單時,
/// 一次交出清單(主機把設定補裝好);每台主機只做一次。唯讀裝置、舊主機(沒宣告能力或不知道)不送也不記下,之後再做;
/// 送出失敗不記下,下次連線再試。主機已有啟用紀錄、或本機清單是空的,只記下「已處理」,之後使用者全關也不會被補登。
@MainActor
struct AgentActivationRegistration {
    let hostKey: String
    let activation: any AgentActivationManaging
    let advertises: @MainActor () async -> Bool?
    let isReadOnly: @MainActor () async throws -> Bool
    let enabled: @MainActor () -> Set<AgentID>
    let store: any AgentRegistrationStoring
    /// 送出失敗時呼叫(只記類別,下次連線再試)。
    var onFailure: @MainActor () -> Void = {}

    func run() async {
        guard !store.isRegistered(hostKey: hostKey) else { return }
        guard await advertises() == true else { return }
        guard let readOnly = try? await isReadOnly(), !readOnly else { return }
        guard let status = try? await activation.agentActivations() else { return }
        if status.contains(where: \.isEnabled) {
            store.markRegistered(hostKey: hostKey)
            return
        }
        let agents = HostAgentSettings.configurable.filter(enabled().contains)
        if agents.isEmpty {
            store.markRegistered(hostKey: hostKey)
            return
        }
        guard (try? await activation.registerAgents(agents)) != nil else {
            onFailure()
            return
        }
        store.markRegistered(hostKey: hostKey)
    }
}
