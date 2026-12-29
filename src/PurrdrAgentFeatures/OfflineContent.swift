import Foundation
import PurrdrCore
import Synchronization

/// 離線內容(存在這支裝置的對話,#356)用了多少。
public struct ConversationCacheUsage: Equatable, Sendable {
    /// 有內容的聊天數。
    public var chats: Int
    /// 內容的大小(bytes)。
    public var bytes: Int

    public init(chats: Int, bytes: Int) {
        self.chats = chats
        self.bytes = bytes
    }
}

/// 可以看用量、全部清除的對話存放處(#1724)。
public protocol ConversationStorage: ConversationCache {
    /// 讀不到就是 `nil`。
    func usage() async -> ConversationCacheUsage?
    /// 刪掉全部內容;回傳是否真的都刪掉了。
    func eraseAll() async -> Bool
    /// 刪掉 key 以 `prefix` 開頭的內容(移除主機);回傳是否真的刪掉了。
    func purge(chatKeyPrefix prefix: String) async -> Bool
}

/// 「保留離線內容」開關的存放處(存這支裝置,預設開)。
public protocol OfflineContentSettingsStoring: AnyObject, Sendable {
    var isEnabled: Bool { get set }
    /// 移除主機時沒刪掉的 key 開頭,下次啟動再刪。
    var pendingRemovalPrefixes: [String] { get set }
}

public final class UserDefaultsOfflineContentSettings: OfflineContentSettingsStoring, @unchecked Sendable {
    // `@unchecked`:`UserDefaults` 本身可跨執行緒使用,這裡只有兩個 `let`。
    private let defaults: UserDefaults
    private let key = "offlineContentEnabled"

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var isEnabled: Bool {
        get { defaults.object(forKey: key) as? Bool ?? true }
        set { defaults.set(newValue, forKey: key) }
    }

    public var pendingRemovalPrefixes: [String] {
        get { defaults.stringArray(forKey: "offlineContentPendingRemovals") ?? [] }
        set { defaults.set(newValue, forKey: "offlineContentPendingRemovals") }
    }
}

public final class InMemoryOfflineContentSettings: OfflineContentSettingsStoring {
    private let state = Mutex(true)
    private let pending = Mutex<[String]>([])

    public init() {}

    public var pendingRemovalPrefixes: [String] {
        get { pending.withLock { $0 } }
        set { pending.withLock { $0 = newValue } }
    }

    public var isEnabled: Bool {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}

/// 包在裝置儲存外面:關閉時不讀也不寫;所有操作依送出順序一個接一個做,所以清除之前送出的寫入一定在清除之前完成,
/// 不會在清除後把內容寫回來。
public final class OfflineContentCache: ConversationStorage {
    private let base: any ConversationStorage
    private let settings: any OfflineContentSettingsStoring
    private let report: @Sendable (String) -> Void
    private let tail = Mutex<Task<Void, Never>?>(nil)

    public init(
        base: any ConversationStorage, settings: any OfflineContentSettingsStoring, report: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.base = base
        self.settings = settings
        self.report = report
        // 上次關閉時沒刪完(刪除失敗或 app 被結束):再刪一次。
        if !settings.isEnabled { _ = submitEraseAll() }
        // 移除主機時沒刪掉的內容也是。
        for prefix in settings.pendingRemovalPrefixes { _ = submitPurge(prefix) }
    }

    private func submitPurge(_ prefix: String) -> Task<Void, Never> {
        submit { [base, settings, report] in
            var pending = settings.pendingRemovalPrefixes.filter { $0 != prefix }
            if await !base.purge(chatKeyPrefix: prefix) {
                pending.append(prefix)
                report("移除主機的離線內容沒有刪掉,下次啟動再試")
            }
            settings.pendingRemovalPrefixes = pending
        }
    }

    private func submit<Value: Sendable>(_ work: @escaping @Sendable () async -> Value) -> Task<Value, Never> {
        tail.withLock { tail in
            let previous = tail
            let task = Task {
                await previous?.value
                return await work()
            }
            tail = Task { _ = await task.value }
            return task
        }
    }

    package func submitSave(_ conversation: CachedConversation, chatKey: String) -> Task<Void, Never> {
        submit { [base, settings] in
            guard settings.isEnabled else { return }
            await base.save(conversation, chatKey: chatKey)
        }
    }

    package func submitEraseAll() -> Task<Bool, Never> {
        submit { [base] in await base.eraseAll() }
    }

    public func load(chatKey: String) async -> CachedConversation? {
        await submit { [base, settings] in
            settings.isEnabled ? await base.load(chatKey: chatKey) : nil
        }.value
    }

    public func save(_ conversation: CachedConversation, chatKey: String) async {
        await submitSave(conversation, chatKey: chatKey).value
    }

    public func remove(chatKey: String) async {
        await submit { [base] in await base.remove(chatKey: chatKey) }.value
    }

    public func removeAll(chatKeyPrefix prefix: String) async {
        await submitPurge(prefix).value
    }

    public func purge(chatKeyPrefix prefix: String) async -> Bool {
        await submitPurge(prefix).value
        return !settings.pendingRemovalPrefixes.contains(prefix)
    }

    public func usage() async -> ConversationCacheUsage? {
        await submit { [base] in await base.usage() }.value
    }

    public func eraseAll() async -> Bool {
        await submitEraseAll().value
    }
}

/// 設定 > 離線內容的畫面 model。
@MainActor
@Observable
public final class OfflineContentModel {
    public enum Confirmation: Equatable, Sendable {
        case clear
        case disable
    }

    public private(set) var isEnabled: Bool
    public private(set) var usage: ConversationCacheUsage?
    /// 讀過用量但讀不到。
    public private(set) var isUsageUnreadable = false
    /// 上一次刪除沒有刪乾淨。
    public private(set) var deletionFailed = false
    public var confirmation: Confirmation?

    private let storage: any ConversationStorage
    private let settings: any OfflineContentSettingsStoring

    public init(storage: any ConversationStorage, settings: any OfflineContentSettingsStoring) {
        self.storage = storage
        self.settings = settings
        isEnabled = settings.isEnabled
    }

    public func load() async {
        usage = await storage.usage()
        isUsageUnreadable = usage == nil
        // 關閉後不該還有內容:有,就是上次(例如重開 app 時的重刪)沒刪掉。
        if !isEnabled, let usage, usage.chats > 0 { deletionFailed = true }
    }

    /// 開啟直接生效;關閉要先確認(會刪掉已經存的內容)。
    public func setEnabled(_ enabled: Bool) {
        guard enabled else {
            confirmation = .disable
            return
        }
        settings.isEnabled = true
        isEnabled = true
        deletionFailed = false
    }

    public func requestClear() {
        confirmation = .clear
    }

    /// 確認對話框的按鈕同步呼叫(#1002);回傳的 task 在刪完、重讀用量後結束。
    @discardableResult
    public func acceptConfirmation(_ accepted: Confirmation) -> Task<Void, Never> {
        confirmation = nil
        if accepted == .disable {
            settings.isEnabled = false
            isEnabled = false
        }
        deletionFailed = false
        return Task {
            deletionFailed = await !storage.eraseAll()
            await load()
        }
    }
}
