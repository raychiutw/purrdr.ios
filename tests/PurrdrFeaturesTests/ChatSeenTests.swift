import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
@testable import PurrdrFeatures
import Testing

/// 聊天列「未看過的動態」(粗體 Tab 名稱)的判定規則、記錄存取與接線。
@MainActor
@Suite("聊天列未看過的動態")
struct ChatSeenTests {
    typealias Obs = ChatSeenRecord.Observed

    private static func obs(_ activity: ChatActivity?, visible: Bool = false, key: String = "t1") -> [Obs] {
        [Obs(key: key, activity: activity, isVisible: visible)]
    }

    /// 已建立基準(第一次觀察是「沒有動態」)的記錄。
    private static func baselined(_ first: ChatActivity? = nil) -> ChatSeenRecord {
        var record = ChatSeenRecord()
        record.observe(obs(first))
        return record
    }

    // MARK: 判定規則(表格:前一次觀察 × 這次 × 結果)

    struct Transition: Sendable, CustomTestStringConvertible {
        var from: ChatActivity?
        var to: ChatActivity?
        var unseen: Bool
        var testDescription: String { "\(String(describing: from)) → \(String(describing: to)) = \(unseen)" }
    }

    @Test("狀態轉換:只有變成(或換成)需要你、完成才是未看過;其餘都清掉", arguments: [
        Transition(from: nil, to: .needsYou, unseen: true),
        Transition(from: nil, to: .done, unseen: true),
        Transition(from: .needsYou, to: .done, unseen: true),
        Transition(from: .done, to: .needsYou, unseen: true),
        Transition(from: .needsYou, to: nil, unseen: false),
        Transition(from: .done, to: nil, unseen: false),
        Transition(from: nil, to: nil, unseen: false),
        Transition(from: .needsYou, to: .needsYou, unseen: false),
        Transition(from: .done, to: .done, unseen: false),
    ])
    func transitions(_ row: Transition) {
        var record = Self.baselined(row.from)
        record.observe(Self.obs(row.to))
        #expect(record.unseen.contains("t1") == row.unseen)
    }

    @Test("看過之後:同一個動態維持一般字重;動態離開再回來才又算新動態")
    func seenStaysSeenUntilNewActivity() {
        var record = Self.baselined()
        record.observe(Self.obs(.needsYou))
        #expect(record.unseen == ["t1"])
        record.markSeen("t1")
        record.observe(Self.obs(.needsYou))
        #expect(record.unseen.isEmpty)
        record.observe(Self.obs(nil))
        record.observe(Self.obs(.needsYou))
        #expect(record.unseen == ["t1"])
    }

    @Test("第一次升級(沒有任何記錄):既有的需要你與完成都視為已看,不變粗體;之後的新變化才算")
    func firstObservationIsBaseline() {
        var record = ChatSeenRecord()
        record.observe([Obs(key: "a", activity: .needsYou, isVisible: false), Obs(key: "b", activity: .done, isVisible: false)])
        #expect(record.unseen.isEmpty)
        #expect(record.initialized)
        record.observe([Obs(key: "a", activity: .needsYou, isVisible: false), Obs(key: "b", activity: nil, isVisible: false)])
        #expect(record.unseen.isEmpty)
        record.observe([Obs(key: "a", activity: .needsYou, isVisible: false), Obs(key: "b", activity: .done, isVisible: false)])
        #expect(record.unseen == ["b"])
    }

    @Test("基準建立後新出現的聊天,一出現就是需要你,算未看過")
    func newChatAfterBaselineCounts() {
        var record = Self.baselined()
        record.observe([Obs(key: "t1", activity: nil, isVisible: false), Obs(key: "new", activity: .needsYou, isVisible: false)])
        #expect(record.unseen == ["new"])
    }

    @Test("聊天正開著時發生的動態不算未看過")
    func visibleActivityIsSeen() {
        var record = Self.baselined()
        record.observe(Self.obs(.needsYou, visible: true))
        #expect(record.unseen.isEmpty)
        record.observe(Self.obs(.needsYou, visible: false))
        #expect(record.unseen.isEmpty)
    }

    @Test("聊天關閉(Tab 消失)就清掉;快照暫時是空的不清")
    func closedTabsArePruned() {
        var record = Self.baselined()
        record.observe(Self.obs(.needsYou))
        record.observe([])
        #expect(record.unseen == ["t1"])
        record.observe(Self.obs(.needsYou, key: "other"))
        #expect(record.unseen == ["other"])
        #expect(record.known.keys.contains("t1") == false)
    }

    // MARK: ChatRowContent 與 VoiceOver

    private static func tab(status: AgentStatus, key: String = "t1") -> SpacesTab {
        SpacesTab(
            host: .demo, key: key, title: "Tab 1", target: .pane(ChatRoute(host: .demo, paneID: "p1")),
            avatar: .agent(kind: "claude", status: status), tabName: "Tab 1", contentTitle: "CSV 匯出")
    }

    @Test("ChatRowContent 預設是一般字重,帶旗標才算未看過;頭像狀態決定動態種類")
    func contentFlagAndActivity() {
        #expect(ChatRowContent(tab: Self.tab(status: .done)).hasUnseenActivity == false)
        #expect(ChatRowContent(tab: Self.tab(status: .done), hasUnseenActivity: true).hasUnseenActivity)
        #expect(ChatActivity(tab: Self.tab(status: .blocked)) == .needsYou)
        #expect(ChatActivity(tab: Self.tab(status: .done)) == .done)
        #expect(ChatActivity(tab: Self.tab(status: .working)) == nil)
        #expect(ChatActivity(tab: Self.tab(status: .idle)) == nil)
    }

    @Test("VoiceOver 句子:未看過時念出 Unread,字重不是唯一差異")
    func accessibilityText() {
        let tab = Self.tab(status: .blocked)
        #expect(ChatRowView.accessibilityText(tab, hasUnseenActivity: true).contains("Unread"))
        #expect(!ChatRowView.accessibilityText(tab).contains("Unread"))
    }

    // MARK: 記錄存取與接線

    @Test("記錄存本機 UserDefaults:重開 app(新的 model)仍在,刪除主機清掉")
    func persistenceAndForget() throws {
        let suite = "ChatSeenTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostSelection.host(UUID())
        let first = ChatSeenModel(store: UserDefaultsChatSeenStore(defaults: defaults))
        first.observe([.init(host: host, tabs: [Self.tab(status: .idle)])], visible: [])
        first.observe([.init(host: host, tabs: [Self.tab(status: .blocked)])], visible: [])
        #expect(first.hasUnseenActivity(host: host, key: "t1"))

        let relaunched = ChatSeenModel(store: UserDefaultsChatSeenStore(defaults: defaults))
        #expect(relaunched.hasUnseenActivity(host: host, key: "t1"))
        // 重開後第一輪觀察到同一個動態:沒有變化,仍是未看過(不重設基準)。
        relaunched.observe([.init(host: host, tabs: [Self.tab(status: .blocked)])], visible: [])
        #expect(relaunched.hasUnseenActivity(host: host, key: "t1"))

        relaunched.forget(host: host)
        #expect(!relaunched.hasUnseenActivity(host: host, key: "t1"))
        #expect(defaults.data(forKey: "chatSeen.\(host.storedValue)") == nil)
        #expect(!ChatSeenModel(store: UserDefaultsChatSeenStore(defaults: defaults)).hasUnseenActivity(host: host, key: "t1"))
    }

    @Test("多台主機各自記錄:一台的基準不影響另一台")
    func hostsAreIndependent() {
        let model = ChatSeenModel()
        let a = HostSelection.host(UUID())
        let b = HostSelection.host(UUID())
        model.observe([.init(host: a, tabs: [Self.tab(status: .idle)])], visible: [])
        // b 第一次被看到時就已經需要你:當基準,不粗體。
        model.observe([.init(host: a, tabs: [Self.tab(status: .blocked)]), .init(host: b, tabs: [Self.tab(status: .blocked)])], visible: [])
        #expect(model.hasUnseenActivity(host: a, key: "t1"))
        #expect(!model.hasUnseenActivity(host: b, key: "t1"))
    }

    @Test("打開聊天就標記已看過(經 MergedAgentListModel.chatAppeared 對回 Tab)")
    func openingTheChatMarksSeen() async throws {
        let merged = await AgentListHostFilterTests.loadedModel { SnapshotEdit.agent("w1:pB", in: &$0) { $0["agent_status"] = "blocked" } }
        let tab = try #require(merged.allTabs.first { $0.blockedPaneIDs.contains("w1:pB") })
        var baseline = tab
        baseline.avatar = .agent(kind: "claude", status: .idle)
        merged.chatSeen.observe([.init(host: tab.host, tabs: [baseline])], visible: [])
        merged.chatSeen.observe([.init(host: tab.host, tabs: [tab])], visible: [])
        #expect(merged.chatSeen.hasUnseenActivity(tab))

        merged.chatAppeared(ChatRoute(host: tab.host, paneID: "w1:pB"))
        #expect(!merged.chatSeen.hasUnseenActivity(tab))
    }

    @Test("預覽讀完(或沒有預覽可讀)的主機才進觀察輸入:載入後的主機在裡面")
    func settledHostsAreObserved() async {
        let merged = await AgentListHostFilterTests.loadedModel { _ in }
        #expect(merged.sources.allSatisfy { $0.list.previewsAreSettled })
        #expect(merged.chatSeenInput.hosts.count == merged.sources.count)
    }
}
