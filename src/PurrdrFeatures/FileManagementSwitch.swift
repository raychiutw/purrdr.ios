import Foundation
import Observation
import Synchronization

/// 每台主機的檔案管理開關、同意與「之後再說」(#1136、spec #1131 故事 2~4):預設關;同意一次,同一台主機之後直接開;
/// 「之後再說」被記住。沿用 Agent 整合的同意模型(`AgentIntegrationConsentStoring`,ADR-0031)。存在這支裝置、不同步。
public protocol FileManagementSettingsStoring: Sendable {
    func isOn(hostKey: String) -> Bool
    func setOn(_ on: Bool, hostKey: String)
    func hasConsent(hostKey: String) -> Bool
    func recordConsent(hostKey: String)
    func isDeferred(hostKey: String) -> Bool
    func setDeferred(_ deferred: Bool, hostKey: String)
    /// 刪除主機時清掉這台的全部紀錄。
    func forget(hostKey: String)
}

extension FileManagementSettingsStoring {
    /// 合併主機時沿用被併入主機的紀錄:留下的主機自己有任何紀錄就以它為準,完全沒有才沿用被併入的(不清掉被併入的,那份由刪除主機時 `forget`)。
    public func merge(from retiredKey: String, into keptKey: String) {
        guard !(isOn(hostKey: keptKey) || hasConsent(hostKey: keptKey) || isDeferred(hostKey: keptKey)) else { return }
        if hasConsent(hostKey: retiredKey) { recordConsent(hostKey: keptKey) }
        if isOn(hostKey: retiredKey) { setOn(true, hostKey: keptKey) }
        if isDeferred(hostKey: retiredKey) { setDeferred(true, hostKey: keptKey) }
    }
}

/// 記憶體實作(測試與 UI 測試的預設)。
public final class InMemoryFileManagementSettings: FileManagementSettingsStoring {
    private struct State {
        var on: Set<String> = []
        var consented: Set<String> = []
        var deferred: Set<String> = []
        var explicitlyOff: Set<String> = []
    }

    private let state: Mutex<State>
    private let defaultsOn: Bool

    /// - Parameter defaultsOn: 沒明確關過的主機都視為開著(UI 測試用:檔案 tab 的流程測試不必每次先走同意;正式預設關)。
    public init(on: Set<String> = [], consented: Set<String> = [], deferred: Set<String> = [], defaultsOn: Bool = false) {
        state = Mutex(State(on: on, consented: consented, deferred: deferred))
        self.defaultsOn = defaultsOn
    }

    public func isOn(hostKey: String) -> Bool {
        state.withLock { $0.on.contains(hostKey) || (defaultsOn && !$0.explicitlyOff.contains(hostKey)) }
    }
    public func hasConsent(hostKey: String) -> Bool { state.withLock { $0.consented.contains(hostKey) } }
    public func isDeferred(hostKey: String) -> Bool { state.withLock { $0.deferred.contains(hostKey) } }
    public func recordConsent(hostKey: String) { state.withLock { _ = $0.consented.insert(hostKey) } }

    public func setOn(_ on: Bool, hostKey: String) {
        state.withLock {
            if on {
                _ = $0.on.insert(hostKey)
                $0.explicitlyOff.remove(hostKey)
            } else {
                $0.on.remove(hostKey)
                $0.explicitlyOff.insert(hostKey)
            }
        }
    }

    public func setDeferred(_ deferred: Bool, hostKey: String) {
        state.withLock { if deferred { _ = $0.deferred.insert(hostKey) } else { $0.deferred.remove(hostKey) } }
    }

    public func forget(hostKey: String) {
        state.withLock {
            $0.on.remove(hostKey)
            $0.consented.remove(hostKey)
            $0.deferred.remove(hostKey)
        }
    }
}

/// 存在 `UserDefaults`(本機、不同步)。`@unchecked Sendable`:UserDefaults 執行緒安全但本機 Xcode 無法確認 SDK 是否標 Sendable,沿用 repo 其他 UserDefaults 存放(`UserDefaultsAgentIntegrationConsent` 等)的寫法,每個旗標各自一個 key、沒有讀改寫。
public struct UserDefaultsFileManagementSettings: FileManagementSettingsStoring, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ name: String, _ hostKey: String) -> String { "fileManagement.\(name).\(hostKey)" }

    private func flag(_ name: String, _ hostKey: String) -> Bool { defaults.bool(forKey: key(name, hostKey)) }

    private func set(_ value: Bool, _ name: String, _ hostKey: String) {
        if value { defaults.set(true, forKey: key(name, hostKey)) } else { defaults.removeObject(forKey: key(name, hostKey)) }
    }

    public func isOn(hostKey: String) -> Bool { flag("on", hostKey) }
    public func setOn(_ on: Bool, hostKey: String) { set(on, "on", hostKey) }
    public func hasConsent(hostKey: String) -> Bool { flag("consent", hostKey) }
    public func recordConsent(hostKey: String) { set(true, "consent", hostKey) }
    public func isDeferred(hostKey: String) -> Bool { flag("deferred", hostKey) }
    public func setDeferred(_ deferred: Bool, hostKey: String) { set(deferred, "deferred", hostKey) }

    public func forget(hostKey: String) {
        for name in ["on", "consent", "deferred"] { defaults.removeObject(forKey: key(name, hostKey)) }
    }
}

/// 一台主機的檔案管理開關狀態機(#1136):第一次開啟先請使用者同意(同意前什麼都不開),同意後記住、之後直接開;
/// 「之後再說」被記住(開關維持關閉);關閉不收回同意。唯讀裝置也能開(只是瀏覽與下載,寫入類動作由後續票停用)。
@MainActor
@Observable
public final class FileManagementSwitchModel {
    /// 等使用者同意中(同意畫面顯示中)。
    public private(set) var isAskingConsent = false
    /// 紀錄變動時遞增,讓畫面重新讀取(存放區不是 observable)。
    private var revision = 0
    /// 這次進檔案 tab 已經自動問過(或使用者取消過):本次不再自動彈出(#1251)。只在記憶體,離開檔案 tab 後 `resetAutoPrompt()` 清掉。
    @ObservationIgnored private var autoPromptSpent = false

    @ObservationIgnored private let store: any FileManagementSettingsStoring
    @ObservationIgnored private let hostKey: String
    @ObservationIgnored private let readOnly: @MainActor () -> Bool
    @ObservationIgnored private let didChange: @MainActor () -> Void

    public init(
        store: any FileManagementSettingsStoring, hostKey: String, isReadOnly: @escaping @MainActor () -> Bool = { false },
        didChange: @escaping @MainActor () -> Void = {}
    ) {
        self.store = store
        self.hostKey = hostKey
        readOnly = isReadOnly
        self.didChange = didChange
    }

    public var isOn: Bool {
        _ = revision
        return store.isOn(hostKey: hostKey)
    }

    public var hasConsent: Bool {
        _ = revision
        return store.hasConsent(hostKey: hostKey)
    }

    public var isDeferred: Bool {
        _ = revision
        return store.isDeferred(hostKey: hostKey)
    }

    /// 這支裝置只能看:同意畫面多說明只能瀏覽與下載。
    public var isReadOnly: Bool { readOnly() }

    /// 使用者撥動開關:關閉直接關;開啟時還沒同意就先請他同意(此時維持關閉)。
    public func setOn(_ on: Bool) {
        guard on else {
            isAskingConsent = false
            store.setOn(false, hostKey: hostKey)
            changed()
            return
        }
        guard hasConsent else {
            isAskingConsent = true
            return
        }
        store.setOn(true, hostKey: hostKey)
        changed()
    }

    /// 檔案 tab 發現開關沒開時,該不該自動跳出同意畫面(#1251,規則只在這裡):還沒開、沒同意過、沒按過「之後再說」、本次也還沒問過。
    /// 已同意過(只是之後關掉)不自動問,按「開啟」直接打開;取消與「之後再說」都讓本次不再自動彈,「之後再說」另外被記住。
    public var shouldAutoRequestConsent: Bool {
        !isOn && !hasConsent && !isDeferred && !autoPromptSpent
    }

    /// 檔案 tab 進入「開關沒開」時呼叫:符合 `shouldAutoRequestConsent` 才跳出同意畫面,並記下本次已問過。
    /// 檔案 tab 沒被選中(TabView 會讓去過的 tab 留在階層,隱藏時也可能重建閘門)時不問、也不用掉本次機會;變成選中後再呼叫一次。
    public func autoRequestConsentIfNeeded(filesTabIsSelected: Bool = true) {
        guard filesTabIsSelected, shouldAutoRequestConsent else { return }
        autoPromptSpent = true
        setOn(true)
    }

    /// 同意畫面該不該由檔案 tab 的閘門呈現:只在檔案 tab 被選中時。設定頁撥開關的同意由設定頁呈現,兩處不會同時彈。
    public func presentsConsentInFilesGate(filesTabIsSelected: Bool) -> Bool {
        filesTabIsSelected && isAskingConsent
    }

    /// 離開檔案 tab 時呼叫:下次再進來(而且仍符合規則)才會再自動問一次。
    public func resetAutoPrompt() {
        autoPromptSpent = false
    }

    /// 同意畫面按「同意並開啟」:記下這台主機的同意並打開。
    public func confirmConsent() {
        guard isAskingConsent else { return }
        store.recordConsent(hostKey: hostKey)
        store.setDeferred(false, hostKey: hostKey)
        store.setOn(true, hostKey: hostKey)
        isAskingConsent = false
        changed()
    }

    /// 同意畫面按「取消」:什麼都沒改,下次還會問。
    public func cancelConsent() {
        isAskingConsent = false
    }

    /// 「之後再說」:被記住,開關維持關閉。
    public func deferForLater() {
        isAskingConsent = false
        store.setDeferred(true, hostKey: hostKey)
        changed()
    }

    private func changed() {
        revision += 1
        didChange()
    }
}
