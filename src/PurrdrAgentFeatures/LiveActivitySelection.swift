import Foundation
import Observation

/// 使用者選進即時動態的一個聊天(ADR-0032、#1228):綁「主機加 Tab」,不綁 pane 或 session(Tab 裡的 Agent 換了仍是同一筆)。
/// 兩筆是不是同一個聊天只看主機與 Tab;`title` 只是選的當下 Tab 的名稱,讓設定頁在聊天暫時看不到時也列得出名字。
public struct LiveActivityChoice: Codable, Hashable, Sendable {
    /// `HostSelection.storedValue`。
    public var host: String
    /// `SpacesTab.key`(Tab id;沒有 Tab 的 pane 是 pane id)。
    public var tab: String
    public var title: String

    public init(host: String, tab: String, title: String) {
        self.host = host
        self.tab = tab
        self.title = title
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.host == rhs.host && lhs.tab == rhs.tab }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(host)
        hasher.combine(tab)
    }
}

/// 存在本機的選擇與「第一次說明提示」旗標。
public struct LiveActivityChoices: Codable, Equatable, Sendable {
    public var items: [LiveActivityChoice]
    public var hintAcknowledged: Bool

    public init(items: [LiveActivityChoice] = [], hintAcknowledged: Bool = false) {
        self.items = items
        self.hintAcknowledged = hintAcknowledged
    }
}

@MainActor
public protocol LiveActivityChoiceStoring: AnyObject {
    func load() -> LiveActivityChoices
    func save(_ choices: LiveActivityChoices)
}

/// 只在記憶體:測試與 UI 測試用(每次啟動從空白開始)。
@MainActor
public final class InMemoryLiveActivityChoiceStore: LiveActivityChoiceStoring {
    private var choices: LiveActivityChoices

    public init(_ choices: LiveActivityChoices = LiveActivityChoices()) {
        self.choices = choices
    }

    public func load() -> LiveActivityChoices { choices }
    public func save(_ choices: LiveActivityChoices) { self.choices = choices }
}

/// 存在 `UserDefaults`(只在這支裝置,不同步)。
@MainActor
public final class UserDefaultsLiveActivityChoiceStore: LiveActivityChoiceStoring {
    private let defaults: UserDefaults
    private let key: String

    /// - Parameter isExistingUser: 這支裝置在這個版本之前就用過 app(例如已看過歡迎頁)。只有升級的使用者才需要「行為改變」的說明;
    ///   全新安裝沒有舊行為可比,第一次讀取就視為看過。判斷結果在第一次讀取時存下,之後不再改變。
    private let isExistingUser: Bool

    public init(defaults: UserDefaults = .standard, key: String = "liveActivityChoices", isExistingUser: Bool = true) {
        self.defaults = defaults
        self.key = key
        self.isExistingUser = isExistingUser
    }

    public func load() -> LiveActivityChoices {
        guard let data = defaults.data(forKey: key), let choices = try? JSONDecoder().decode(LiveActivityChoices.self, from: data) else {
            let first = LiveActivityChoices(hintAcknowledged: !isExistingUser)
            save(first)
            return first
        }
        return choices
    }

    public func save(_ choices: LiveActivityChoices) {
        defaults.set(try? JSONEncoder().encode(choices), forKey: key)
    }
}

/// 即時動態要顯示哪些聊天(ADR-0032、#1228):使用者自己選,最多 `limit` 筆,取代自動挑選。
///
/// - 一筆都沒選 = 沒有卡片。
/// - 滿了再選第 4 筆要先換掉一筆(`replace`);選擇存本機、同步後台由追蹤器送出。
/// - 聊天被關閉或主機被刪除時自動移除(`prune`)。
/// - 舊版後台沒有清單介面時 `usesAutomaticPicking` 為真:選擇保留,但卡片退回自動挑選。
@MainActor
@Observable
public final class LiveActivitySelection {
    public static let limit = 3

    public enum AddOutcome: Equatable, Sendable {
        case added
        case alreadyChosen
        /// 已滿 3 筆,沒有加入;要先換掉其中一筆。
        case full
        /// 這台主機還沒開啟通知,後台無法更新它的卡片:沒有加入,要先到主機開啟通知。
        case needsNotifications
    }

    public private(set) var choices: [LiveActivityChoice]
    public private(set) var hintAcknowledged: Bool
    /// 後台是舊版、沒有清單介面:退回自動挑選(只在本次執行內記)。
    public var usesAutomaticPicking = false

    /// 這台主機能不能顯示在即時動態:後台只認得有推播配對(開了通知)的主機。預設都可以;app 組裝時換成看推播配對的版本。
    /// 不能的聊天選不進來(`add` 回 `.needsNotifications`),已選的也不佔 3 筆名額、不送後台。
    @ObservationIgnored public var isHostEligible: (String) -> Bool = { _ in true }

    @ObservationIgnored private let store: any LiveActivityChoiceStoring

    public init(store: any LiveActivityChoiceStoring = InMemoryLiveActivityChoiceStore()) {
        self.store = store
        let saved = store.load()
        // 存檔被改過或將來調降上限時,多出來的丟掉(保留先選的)。
        choices = Self.deduplicated(saved.items)
        hintAcknowledged = saved.hintAcknowledged
    }

    private static func deduplicated(_ items: [LiveActivityChoice]) -> [LiveActivityChoice] {
        var result: [LiveActivityChoice] = []
        for item in items where !result.contains(item) && result.count < limit {
            result.append(item)
        }
        return result
    }

    /// 算進 3 筆名額的選擇:主機能顯示在即時動態的(沒開通知的主機不佔名額)。
    public var activeChoices: [LiveActivityChoice] { choices.filter { isHostEligible($0.host) } }

    public var isFull: Bool { activeChoices.count >= Self.limit }

    public func contains(host: String, tab: String) -> Bool {
        choices.contains { $0.host == host && $0.tab == tab }
    }

    @discardableResult
    public func add(_ choice: LiveActivityChoice) -> AddOutcome {
        guard !choices.contains(choice) else { return .alreadyChosen }
        guard isHostEligible(choice.host) else { return .needsNotifications }
        guard !isFull else { return .full }
        choices.append(choice)
        persist()
        acknowledgeHint()
        return .added
    }

    public func remove(_ choice: LiveActivityChoice) {
        guard let index = choices.firstIndex(of: choice) else { return }
        choices.remove(at: index)
        persist()
    }

    /// 滿 3 筆時換掉一筆:新的放在被換掉那一筆的位置。`old` 不在清單、`new` 已在清單時不動。
    @discardableResult
    public func replace(_ old: LiveActivityChoice, with new: LiveActivityChoice) -> Bool {
        guard let index = choices.firstIndex(of: old), !choices.contains(new), isHostEligible(new.host) else { return false }
        choices[index] = new
        persist()
        acknowledgeHint()
        return true
    }

    /// 自動移除已不存在的聊天。
    /// - Parameters:
    ///   - knownHosts: 目前還存在的主機(已刪除的主機,選擇一併移除)。
    ///   - liveTabs: 主機 → 目前快照裡的 Tab;沒有快照的主機(離線、剛啟動、Demo 中被收起來)不在裡面,選擇保留,免得暫時連不上就被清掉。
    public func prune(knownHosts: Set<String>, liveTabs: [String: Set<String>]) {
        let kept = choices.filter { choice in
            guard knownHosts.contains(choice.host) else { return false }
            guard let tabs = liveTabs[choice.host] else { return true }
            return tabs.contains(choice.tab)
        }
        guard kept != choices else { return }
        choices = kept
        persist()
    }

    /// Tab 改名後更新存的標題(設定頁顯示目前的名稱;查不到的聊天維持原標題)。
    public func refreshTitles(_ titles: [String: String]) {
        var changed = false
        for index in choices.indices {
            if let title = titles["\(choices[index].host)/\(choices[index].tab)"], !title.isEmpty, title != choices[index].title {
                choices[index].title = title
                changed = true
            }
        }
        if changed { persist() }
    }

    /// 第一次說明提示(行為改變:只顯示自己選的聊天)要不要出現。
    public var showsHint: Bool { !hintAcknowledged }

    public func acknowledgeHint() {
        guard !hintAcknowledged else { return }
        hintAcknowledged = true
        persist()
    }

    private func persist() {
        store.save(LiveActivityChoices(items: choices, hintAcknowledged: hintAcknowledged))
    }
}
