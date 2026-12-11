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
///   基準要等預覽讀完第一輪才建立(`AgentListModel.previewsAreSettled`),否則晚到的預覽會讓完成的聊天被當成新動態。
/// 記錄只存這支裝置(不同步、不進分享連結、不上傳),以主機鍵與 Tab 為鍵,刪除主機時清掉。
public enum ChatActivity: String, Codable, Equatable, Sendable {
    case needsYou
    case done

    /// 一列的動態:頭像狀態是需要你、完成(未讀的回覆)才有;終端機與其他狀態沒有。
    public init?(tab: SpacesTab) {
        guard case .agent(_, let status) = tab.avatar else { return nil }
        switch status {
        case .blocked: self = .needsYou
        case .done: self = .done
        case .working, .idle, .unknown: return nil
        }
    }
}

/// 一台主機的記錄:每個 Tab 上次觀察到的動態,與其中使用者還沒看過的。
public struct ChatSeenRecord: Codable, Equatable, Sendable {
    /// 這台主機已經觀察過(基準已建立)。
    public var initialized = false
    /// Tab key → 上次觀察到的動態(沒有動態的 Tab 不存)。
    public var known: [String: ChatActivity] = [:]
    /// 還沒看過動態的 Tab key。
    public var unseen: Set<String> = []

    public init() {}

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
    @discardableResult
    public mutating func observe(_ tabs: [Observed]) -> Bool {
        let before = self
        if !initialized {
            known = Dictionary(tabs.compactMap { tab in tab.activity.map { (tab.key, $0) } }, uniquingKeysWith: { first, _ in first })
            unseen = []
            initialized = true
            return self != before
        }
        for tab in tabs {
            let previous = known[tab.key]
            if let activity = tab.activity {
                known[tab.key] = activity
                if activity != previous && !tab.isVisible { unseen.insert(tab.key) }
            } else {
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
        return self != before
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
    @ObservationIgnored private let store: any ChatSeenStoring
    @ObservationIgnored private var driver: Task<Void, Never>?

    public init(store: any ChatSeenStoring = InMemoryChatSeenStore()) { self.store = store }

    private func record(_ hostKey: String) -> ChatSeenRecord {
        records[hostKey] ?? store.load(hostKey: hostKey)
    }

    private func commit(_ record: ChatSeenRecord, hostKey: String) {
        guard records[hostKey] != record else { return }
        records[hostKey] = record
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
        public init(host: HostSelection, tabs: [SpacesTab]) {
            self.host = host
            self.tabs = tabs
        }
    }

    /// `visible` 是開在畫面上的聊天。
    public func observe(_ hosts: [HostInput], visible: Set<ChatRoute>) {
        for input in hosts {
            let hostKey = input.host.storedValue
            var updated = record(hostKey)
            updated.observe(input.tabs.map { tab in
                .init(key: tab.key, activity: ChatActivity(tab: tab), isVisible: Self.isVisible(tab, in: visible))
            })
            commit(updated, hostKey: hostKey)
        }
    }

    private static func isVisible(_ tab: SpacesTab, in visible: Set<ChatRoute>) -> Bool {
        if case .pane(let route) = tab.target, visible.contains(route) { return true }
        if let agent = tab.agent { return visible.contains(agent.route) }
        return false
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
        for await input in Observations({ merged.chatSeenInput }) {
            observe(input.hosts, visible: input.visible)
        }
    }
}

extension MergedAgentListModel {
    package struct ChatSeenInput: Equatable {
        package var hosts: [ChatSeenModel.HostInput]
        package var visible: Set<ChatRoute>
    }

    /// 有快照、且預覽讀完第一輪的主機與它們的 Tab(不受主機篩選與搜尋影響)。
    package var chatSeenInput: ChatSeenInput {
        let tabs = Dictionary(grouping: allTabs, by: \.host)
        return ChatSeenInput(
            hosts: sources.filter { $0.list.previewsAreSettled }.map { .init(host: $0.host, tabs: tabs[$0.host] ?? []) },
            visible: visibleChats)
    }
}
