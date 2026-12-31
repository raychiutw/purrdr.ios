import Foundation
import Observation
import PurrdrCore

/// 聊天列「未看過的動態」(粗體 Tab 名稱)的規則與本機記錄。
///
/// **新動態**只有兩種:出現使用者尚未看過的「需要你」(blocked)或「新完成」(done,未讀的回覆)。
/// 工作中、閒置的轉換不算,所以列表不會一直閃粗體。判定以「上次觀察到的動態」比對:
/// - 動態從沒有變成某一種,或從一種變成另一種(需要你 → 完成、完成 → 需要你)= 新動態,記為未看過;
/// - 動態消失(回到工作中、閒置,或已讀)= 清掉;
/// - 打開那個聊天(`markSeen`)= 已看過,同一個動態不會再變粗體;
/// - 聊天正開著時發生的動態不算未看過(使用者正在看);
/// - 一台主機第一次被觀察(app 剛升級、剛新增主機)只記下現況當基準,不把既有的動態都算成未看過;
///   「完成」的基準要等預覽讀完第一輪才建立(`AgentListModel.previewsAreSettled`),否則晚到的預覽會讓完成的聊天被當成新動態;
///   預覽讀不到時完成沒有動態、不粗體,「需要你」與預覽無關、照常運作;
/// - 輪詢是取樣:若一輪的「工作中」完全落在兩次輪詢之間,前後同樣是完成,就不算新動態;
/// - 快照整個是空的(主機剛重啟或重連)時不修剪已記的 Tab,無害:之後有 Tab 時才依實際存在的清理。
/// 記錄只存這支裝置(不同步、不上傳),以主機鍵與 Tab 為鍵,刪除主機時清掉。
public enum ChatActivity: String, Codable, Equatable, Sendable {
    case needsYou
    case done

    /// 一列的動態:頭像狀態是需要你、完成(未讀的回覆)才有;終端機與其他狀態沒有。
    public init?(tab: SpacesTab) {
        guard case .agent(_, let status) = tab.avatar else { return nil }
        switch status {
        case .blocked: self = .needsYou
        // 使用者自己標的未讀不是 Agent 的新動態(#1721):不寫進「未看過的動態」的記錄。
        case .done where tab.isMarkedUnread && !tab.hasNewReply: return nil
        case .done: self = .done
        case .working, .idle, .unknown: return nil
        }
    }
}

/// 一台主機的記錄:每個 Tab 上次觀察到的動態,與其中使用者還沒看過的。
public struct ChatSeenRecord: Codable, Equatable, Sendable {
    /// 這台主機已經觀察過(「需要你」的基準已建立)。
    public var initialized = false
    /// 「完成」的基準已建立:完成是否未讀依預覽決定,預覽比快照晚到(或讀不到),所以完成的基準獨立、等預覽讀完第一輪才建。
    /// 預覽一直讀不到時永遠是 false:完成不會有動態(不粗體),需要你照常運作。
    public var doneBaselined = false
    /// Tab key → 上次觀察到的動態(沒有動態的 Tab 不存)。
    public var known: [String: ChatActivity] = [:]
    /// 還沒看過動態的 Tab key。
    public var unseen: Set<String> = []

    /// 上次知道在 Bot 分頁的 pane:主機還沒讀到、或 Agent 暫時不在快照時,靠它決定落點(#1739)。
    public var botPanes: Set<String> = []

    public init() {}

    private enum CodingKeys: String, CodingKey { case initialized, doneBaselined, known, unseen, botPanes }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        initialized = try c.decodeIfPresent(Bool.self, forKey: .initialized) ?? false
        doneBaselined = try c.decodeIfPresent(Bool.self, forKey: .doneBaselined) ?? initialized
        known = try c.decodeIfPresent([String: ChatActivity].self, forKey: .known) ?? [:]
        unseen = try c.decodeIfPresent(Set<String>.self, forKey: .unseen) ?? []
        botPanes = try c.decodeIfPresent(Set<String>.self, forKey: .botPanes) ?? []
    }

    /// 主機回報的種類為準;沒回報到的 pane 保留上次知道的。
    public mutating func remember(_ kinds: [String: ChatListKind]) {
        for (paneID, kind) in kinds {
            if kind == .bots { botPanes.insert(paneID) } else { botPanes.remove(paneID) }
        }
    }

    public struct Observed: Equatable, Sendable {
        public var key: String
        public var activity: ChatActivity?
        /// 這個聊天現在開在畫面上。
        public var isVisible: Bool

        public init(key: String, activity: ChatActivity?, isVisible: Bool) {
            self.key = key
            self.activity = activity
            self.isVisible = isVisible
        }
    }

    /// 吃一次觀察(這台主機目前的全部 Tab)。回傳記錄有沒有變。
    /// - Parameter previewsSettled: 預覽讀完第一輪了。沒讀完(或讀不到)時「完成」看不出來(沒有預覽就沒有未讀),
    ///   所以完成的動態一律不動(已記的保留、不新增、不清掉);「需要你」與預覽無關,照常判定。
    ///   預覽第一次讀完那一輪,完成只記基準、不算新動態(否則晚到的預覽會讓早已完成的聊天被當成剛完成)。
    @discardableResult
    public mutating func observe(_ tabs: [Observed], previewsSettled: Bool = true) -> Bool {
        let before = self
        let baselinesDone = previewsSettled && !doneBaselined
        defer { if baselinesDone { doneBaselined = true } }
        if !initialized {
            known = Dictionary(
                tabs.compactMap { tab in tab.activity.flatMap { $0 == .done && !previewsSettled ? nil : (tab.key, $0) } },
                uniquingKeysWith: { first, _ in first })
            unseen = []
            initialized = true
            return self != before || baselinesDone
        }
        for tab in tabs {
            let previous = known[tab.key]
            if let activity = tab.activity {
                if activity == .done && !previewsSettled { continue }
                known[tab.key] = activity
                if activity != previous && !tab.isVisible && !(activity == .done && baselinesDone) { unseen.insert(tab.key) }
            } else {
                if previous == .done && !previewsSettled { continue }
                known[tab.key] = nil
                unseen.remove(tab.key)
            }
        }
        // 已關閉的聊天:快照一個 Tab 都沒有時不修剪(主機剛重啟或重連時快照可能暫時是空的)。
        if !tabs.isEmpty {
            let live = Set(tabs.map(\.key))
            known = known.filter { live.contains($0.key) }
            unseen = unseen.filter { live.contains($0) }
        }
        return self != before || baselinesDone
    }

    public mutating func markSeen(_ key: String) { unseen.remove(key) }
}

/// 記錄的存放(依主機鍵)。
public protocol ChatSeenStoring: AnyObject {
    func load(hostKey: String) -> ChatSeenRecord
    func save(_ record: ChatSeenRecord, hostKey: String)
    /// 刪除主機時清掉這台的記錄。
    func forget(hostKey: String)
}

/// 記憶體實作(測試與 UI 測試)。
public final class InMemoryChatSeenStore: ChatSeenStoring {
    private var records: [String: ChatSeenRecord] = [:]
    public init() {}
    public func load(hostKey: String) -> ChatSeenRecord { records[hostKey] ?? ChatSeenRecord() }
    public func save(_ record: ChatSeenRecord, hostKey: String) { records[hostKey] = record }
    public func forget(hostKey: String) { records[hostKey] = nil }
}

/// 存在 `UserDefaults`(本機、不同步):每台主機一個 key(`chatSeen.<主機鍵>`)。
public final class UserDefaultsChatSeenStore: ChatSeenStoring {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func key(_ hostKey: String) -> String { "chatSeen.\(hostKey)" }

    public func load(hostKey: String) -> ChatSeenRecord {
        defaults.data(forKey: key(hostKey)).flatMap { try? JSONDecoder().decode(ChatSeenRecord.self, from: $0) } ?? ChatSeenRecord()
    }

    public func save(_ record: ChatSeenRecord, hostKey: String) {
        defaults.set(try? JSONEncoder().encode(record), forKey: key(hostKey))
    }

    public func forget(hostKey: String) { defaults.removeObject(forKey: key(hostKey)) }
}

/// 全 app 共用的「未看過動態」狀態(`MergedAgentListModel.chatSeen`)。畫面只讀 `hasUnseenActivity`;
/// 更新只在 app 前景由 `drive(observing:isActive:)` 的訂閱迴圈與「打開聊天」(`markSeen`)發生,不在 View 的更新中寫狀態。
@MainActor
@Observable
public final class ChatSeenModel {
    private var records: [String: ChatSeenRecord] = [:]
    /// 從存放處讀過的記錄快取:畫面求值(`hasUnseenActivity`)時 miss 也不重複解 JSON;不被觀察(求值中不能寫被觀察的狀態)。
    @ObservationIgnored private var loaded: [String: ChatSeenRecord] = [:]
    @ObservationIgnored private let store: any ChatSeenStoring
    @ObservationIgnored private var driver: Task<Void, Never>?

    public init(store: any ChatSeenStoring = InMemoryChatSeenStore()) { self.store = store }

    private func record(_ hostKey: String) -> ChatSeenRecord {
        // 先讀被觀察的 `records`(登記觀察),沒有再用讀過的快取、最後才讀存放處。
        if let record = records[hostKey] { return record }
        if let cached = loaded[hostKey] { return cached }
        let record = store.load(hostKey: hostKey)
        loaded[hostKey] = record
        return record
    }

    private func commit(_ record: ChatSeenRecord, hostKey: String) {
        guard self.record(hostKey) != record else { return }
        records[hostKey] = record
        loaded[hostKey] = record
        store.save(record, hostKey: hostKey)
    }

    /// 這列有沒有使用者還沒看過的新動態(粗體 Tab 名稱、VoiceOver 念「Unread」)。
    public func hasUnseenActivity(host: HostSelection, key: String) -> Bool {
        record(host.storedValue).unseen.contains(key)
    }

    public func hasUnseenActivity(_ tab: SpacesTab) -> Bool { hasUnseenActivity(host: tab.host, key: tab.key) }

    /// 一台主機目前的全部 Tab。
    public struct HostInput: Equatable, Sendable {
        public var host: HostSelection
        public var tabs: [SpacesTab]
        /// 這台主機的預覽讀完第一輪了(`AgentListModel.previewsAreSettled`);沒讀完時完成的動態不判定。
        public var previewsSettled: Bool
        /// 快照裡每個 Agent 的 pane 在哪個分頁。
        public var paneKinds: [String: ChatListKind]
        public init(host: HostSelection, tabs: [SpacesTab], previewsSettled: Bool = true, paneKinds: [String: ChatListKind] = [:]) {
            self.paneKinds = paneKinds
            self.host = host
            self.tabs = tabs
            self.previewsSettled = previewsSettled
        }
    }

    /// `visible` 是開在畫面上的聊天。
    public func observe(_ hosts: [HostInput], visible: Set<ChatRoute>) {
        for input in hosts {
            let hostKey = input.host.storedValue
            var updated = record(hostKey)
            updated.observe(input.tabs.map { tab in
                .init(key: tab.key, activity: ChatActivity(tab: tab), isVisible: Self.isVisible(tab, in: visible))
            }, previewsSettled: input.previewsSettled)
            updated.remember(input.paneKinds)
            commit(updated, hostKey: hostKey)
        }
    }

    private static func isVisible(_ tab: SpacesTab, in visible: Set<ChatRoute>) -> Bool {
        if case .pane(let route) = tab.target, visible.contains(route) { return true }
        if let agent = tab.agent { return visible.contains(agent.route) }
        return false
    }

    /// 這支手機上次知道這個 pane 在 Bot 分頁;沒記過是 `nil`。
    public func rememberedKind(of route: ChatRoute) -> ChatListKind? {
        record(route.host.storedValue).botPanes.contains(route.paneID) ? .bots : nil
    }

    /// 打開這個聊天:標記已看過。
    public func markSeen(host: HostSelection, key: String) {
        var updated = record(host.storedValue)
        updated.markSeen(key)
        commit(updated, hostKey: host.storedValue)
    }

    /// 刪除主機:清掉它的記錄。
    public func forget(host: HostSelection) {
        records[host.storedValue] = nil
        loaded[host.storedValue] = nil
        store.forget(hostKey: host.storedValue)
    }

    /// 整個 app 唯一的驅動點(app 層以整體 scenePhase 呼叫):`isActive` 才訂閱,背景不推進(#492)。
    public func drive(observing merged: MergedAgentListModel, isActive: Bool) {
        if isActive {
            guard driver == nil else { return }
            driver = Task { [self] in await run(observing: merged) }
        } else {
            driver?.cancel()
            driver = nil
        }
    }

    public func run(observing merged: MergedAgentListModel) async {
        // Observations 在任何相依變動時都會重算;值沒變就不往下處理(比對一次比逐台逐列寫記錄便宜)。
        var last: MergedAgentListModel.ChatSeenInput?
        for await input in Observations({ merged.chatSeenInput }) {
            if input == last { continue }
            last = input
            observe(input.hosts, visible: input.visible)
            merged.resolvePendingOpenings()
        }
    }
}

extension MergedAgentListModel {
    package struct ChatSeenInput: Equatable {
        package var hosts: [ChatSeenModel.HostInput]
        package var visible: Set<ChatRoute>
    }

    /// 有快照的主機與它們的 Tab(不受主機篩選與搜尋影響);預覽沒讀完的主機帶 `previewsSettled == false`(只影響完成的判定)。
    package var chatSeenInput: ChatSeenInput {
        let tabs = Dictionary(grouping: allTabs, by: \.host)
        return ChatSeenInput(
            hosts: sources.filter { $0.list.snapshot != nil }.map {
                .init(
                    host: $0.host, tabs: tabs[$0.host] ?? [], previewsSettled: $0.list.previewsAreSettled,
                    paneKinds: Dictionary(
                        (tabs[$0.host] ?? []).filter { $0.agent != nil }.flatMap { tab in tab.paneIDs.map { ($0, tab.listKind) } },
                        uniquingKeysWith: { first, _ in first }))
            },
            visible: visibleChats)
    }
}
