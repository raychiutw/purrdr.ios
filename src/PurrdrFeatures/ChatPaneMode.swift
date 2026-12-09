import Foundation
import Synchronization

/// 一個聊天(主機 × pane)目前顯示的模式(#1193):聊天與 Pane 終端機是同一個導覽層級的兩種模式,返回一律回聊天列表。
public enum ChatPaneMode: String, Sendable, Equatable {
    case chat
    case terminal
}

/// 記住每個聊天上次用的模式(#1193):從列表點開時依記錄開聊天或終端機,沒記錄是聊天。
/// 存在這支裝置、不同步、不進診斷檔。以主機鍵(`HostSelection.storedValue`)與 pane id 為鍵。
public protocol ChatModeStoring: Sendable {
    func mode(hostKey: String, paneID: String) -> ChatPaneMode
    func setMode(_ mode: ChatPaneMode, hostKey: String, paneID: String)
    /// 刪除主機時清掉這台的全部紀錄。
    func forget(hostKey: String)
}

/// 記憶體實作(測試與 UI 測試的預設)。
public final class InMemoryChatModes: ChatModeStoring {
    private let state: Mutex<[String: [String: ChatPaneMode]]>

    public init() { state = Mutex([:]) }

    public func mode(hostKey: String, paneID: String) -> ChatPaneMode {
        state.withLock { $0[hostKey]?[paneID] ?? .chat }
    }

    public func setMode(_ mode: ChatPaneMode, hostKey: String, paneID: String) {
        state.withLock {
            if mode == .chat { $0[hostKey]?[paneID] = nil } else { $0[hostKey, default: [:]][paneID] = mode }
        }
    }

    public func forget(hostKey: String) { state.withLock { _ = $0.removeValue(forKey: hostKey) } }
}

/// 存在 `UserDefaults`(本機、不同步):每台主機一個 key(`chatModes.<主機鍵>`),值是「pane id → 模式」,只記不是預設(聊天)的。
/// `@unchecked Sendable`:同 `UserDefaultsFileManagementSettings`,UserDefaults 執行緒安全;讀改寫只在主執行緒的畫面動作發生。
public struct UserDefaultsChatModes: ChatModeStoring, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ hostKey: String) -> String { "chatModes.\(hostKey)" }

    public func mode(hostKey: String, paneID: String) -> ChatPaneMode {
        let stored = defaults.dictionary(forKey: key(hostKey)) as? [String: String]
        return stored?[paneID].flatMap(ChatPaneMode.init(rawValue:)) ?? .chat
    }

    public func setMode(_ mode: ChatPaneMode, hostKey: String, paneID: String) {
        var stored = (defaults.dictionary(forKey: key(hostKey)) as? [String: String]) ?? [:]
        if mode == .chat { stored[paneID] = nil } else { stored[paneID] = mode.rawValue }
        if stored.isEmpty { defaults.removeObject(forKey: key(hostKey)) } else { defaults.set(stored, forKey: key(hostKey)) }
    }

    public func forget(hostKey: String) { defaults.removeObject(forKey: key(hostKey)) }
}
