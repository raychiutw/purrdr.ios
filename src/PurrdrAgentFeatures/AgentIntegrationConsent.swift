import Foundation
import Synchronization

/// 每台主機的 Agent 整合同意與「之後再說」(#828):同意一次後,同一台主機的其他 Agent 直接安裝;
/// 「之後再說」被記住,不再主動詢問(只留設定列與聊天卡片)。
public protocol AgentIntegrationConsentStoring: Sendable {
    func hasConsent(hostKey: String) -> Bool
    func recordConsent(hostKey: String)
    func isDeferred(hostKey: String) -> Bool
    func setDeferred(_ deferred: Bool, hostKey: String)
    /// 刪除主機時清掉這台的紀錄。
    func forget(hostKey: String)
}

/// 記憶體實作(測試與 UI 測試的預設)。
public final class InMemoryAgentIntegrationConsent: AgentIntegrationConsentStoring {
    private let state: Mutex<(consented: Set<String>, deferred: Set<String>)>

    public init(consented: Set<String> = [], deferred: Set<String> = []) {
        state = Mutex((consented, deferred))
    }

    public func hasConsent(hostKey: String) -> Bool { state.withLock { $0.consented.contains(hostKey) } }
    public func recordConsent(hostKey: String) { state.withLock { _ = $0.consented.insert(hostKey) } }
    public func isDeferred(hostKey: String) -> Bool { state.withLock { $0.deferred.contains(hostKey) } }

    public func setDeferred(_ deferred: Bool, hostKey: String) {
        state.withLock { if deferred { _ = $0.deferred.insert(hostKey) } else { $0.deferred.remove(hostKey) } }
    }

    public func forget(hostKey: String) {
        state.withLock {
            $0.consented.remove(hostKey)
            $0.deferred.remove(hostKey)
        }
    }
}

/// 存在 `UserDefaults`(本機、不同步)。
public struct UserDefaultsAgentIntegrationConsent: AgentIntegrationConsentStoring, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func consentKey(_ hostKey: String) -> String { "agentIntegration.consent.\(hostKey)" }
    private func deferredKey(_ hostKey: String) -> String { "agentIntegration.deferred.\(hostKey)" }

    public func hasConsent(hostKey: String) -> Bool { defaults.bool(forKey: consentKey(hostKey)) }
    public func recordConsent(hostKey: String) { defaults.set(true, forKey: consentKey(hostKey)) }
    public func isDeferred(hostKey: String) -> Bool { defaults.bool(forKey: deferredKey(hostKey)) }

    public func setDeferred(_ deferred: Bool, hostKey: String) {
        if deferred { defaults.set(true, forKey: deferredKey(hostKey)) } else { defaults.removeObject(forKey: deferredKey(hostKey)) }
    }

    public func forget(hostKey: String) {
        defaults.removeObject(forKey: consentKey(hostKey))
        defaults.removeObject(forKey: deferredKey(hostKey))
    }
}
