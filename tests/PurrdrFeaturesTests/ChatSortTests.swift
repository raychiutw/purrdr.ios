import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

@MainActor
@Suite("聊天排序")
struct ChatSortTests {
    static let now = Date(timeIntervalSince1970: 1_000_000)

    static func tab(
        _ id: String, host: String = "Mac", name: String? = nil, status: AgentStatus? = .idle, time: AgentRow.Time? = nil,
        shell: ShellActivity? = nil
    ) -> SpacesTab {
        var tab = SpacesTab(
            host: .demo, key: id, title: name ?? id, target: .pane(ChatRoute(host: .demo, paneID: id)),
            avatar: status.map { .agent(kind: "claude", status: $0) } ?? .terminal, tabName: name ?? id,
            shellActivity: shell)
        tab.location = SpacesTab.Location(hostName: host, workspaceID: "w1", workspace: "ledger")
        if let status {
            tab.agent = AgentRow(paneID: id, title: id, subtitle: "", preview: .none, time: time, status: status)
        }
        return tab
    }

    static func ids(_ tabs: [SpacesTab]) -> [String] { tabs.map(\.key) }

    @Test("需要你優先:狀態級別再最近活動,完成與閒置同級,是順序不是分段")
    func needsYouFirst() {
        let tabs = [
            Self.tab("idleOld", status: .idle, time: .date(Self.now.addingTimeInterval(-500))),
            Self.tab("done", status: .done, time: .date(Self.now.addingTimeInterval(-10))),
            Self.tab("working", status: .working, time: .now),
            Self.tab("blockedOld", status: .blocked, time: .date(Self.now.addingTimeInterval(-900))),
            Self.tab("blockedNew", status: .blocked, time: .date(Self.now.addingTimeInterval(-5))),
            Self.tab("shellRun", status: nil, shell: .working),
            Self.tab("shellIdle", status: nil, shell: .idle),
        ]
        #expect(Self.ids(ChatSort.ordered(tabs, by: .needsYouFirst))
            == ["blockedNew", "blockedOld", "working", "shellRun", "done", "idleOld", "shellIdle"])
    }

    @Test("最近活動:工作中最前、新到舊、沒有時間的最後")
    func recent() {
        let tabs = [
            Self.tab("shell", status: nil),
            Self.tab("old", time: .date(Self.now.addingTimeInterval(-100))),
            Self.tab("new", status: .done, time: .date(Self.now)),
            Self.tab("working", status: .working, time: .now),
        ]
        #expect(Self.ids(ChatSort.ordered(tabs, by: .recent)) == ["working", "new", "old", "shell"])
    }

    @Test("主機:依主機名稱排,同主機維持原順序")
    func host() {
        let tabs = [Self.tab("a", host: "zeta"), Self.tab("b", host: "alpha"), Self.tab("c", host: "zeta"), Self.tab("d", host: "Alpha")]
        #expect(Self.ids(ChatSort.ordered(tabs, by: .host)) == ["b", "d", "a", "c"])
    }

    @Test("名稱:依 Tab 名稱排(不分大小寫、數字照大小)")
    func name() {
        let tabs = [Self.tab("1", name: "Tab 10"), Self.tab("2", name: "tab 2"), Self.tab("3", name: "Build")]
        #expect(Self.ids(ChatSort.ordered(tabs, by: .name)) == ["3", "2", "1"])
    }

    @Test("狀態順序規則:需要你、進行中、完成與閒置")
    func statusTiers() {
        #expect([AgentStatus.blocked, .working, .done, .idle, .unknown].map(ChatStatusOrder.tier(of:)) == [0, 1, 2, 2, 2])
        #expect(ChatStatusOrder.tier(of: ShellActivity.working) == 1)
        #expect(ChatStatusOrder.tier(of: nil as ShellActivity?) == 2)
    }

    @Test("空陣列與單一列")
    func emptyAndSingle() {
        for order in ChatSortOrder.allCases {
            #expect(ChatSort.ordered([], by: order).isEmpty)
            #expect(Self.ids(ChatSort.ordered([Self.tab("a")], by: order)) == ["a"])
        }
    }

    @Test("需要你優先:同級同時間(都是 now 或都沒有時間)維持原順序,與輸入順序無關的穩定")
    func needsYouFirstStable() {
        let nows = [Self.tab("n1", status: .working, time: .now), Self.tab("n2", status: .working, time: .now), Self.tab("n3", status: .working, time: .now)]
        #expect(Self.ids(ChatSort.ordered(nows, by: .needsYouFirst)) == ["n1", "n2", "n3"])
        #expect(Self.ids(ChatSort.ordered(nows.reversed(), by: .needsYouFirst)) == ["n3", "n2", "n1"])
        let nils = [Self.tab("x", status: .blocked), Self.tab("y", status: .blocked), Self.tab("z", status: .blocked)]
        #expect(Self.ids(ChatSort.ordered(nils, by: .needsYouFirst)) == ["x", "y", "z"])
    }

    @Test("同級內日期與沒有時間混排:有時間的在前")
    func datesMixedWithNil() {
        let tabs = [
            Self.tab("nil1", status: .done), Self.tab("old", status: .done, time: .date(Self.now.addingTimeInterval(-50))),
            Self.tab("nil2", status: .done), Self.tab("new", status: .done, time: .date(Self.now)),
        ]
        #expect(Self.ids(ChatSort.ordered(tabs, by: .needsYouFirst)) == ["new", "old", "nil1", "nil2"])
    }

    @Test("主機排序:hostName 為 nil 的排最前並維持原順序")
    func hostNameNil() {
        var noHost = Self.tab("none")
        noHost.location = nil
        let tabs = [Self.tab("a", host: "Beta"), noHost, Self.tab("b", host: "Alpha")]
        #expect(Self.ids(ChatSort.ordered(tabs, by: .host)) == ["none", "b", "a"])
    }

    @Test("名稱排序:沒有 tabName 時退回內容標題")
    func nameFallsBackToContentTitle() {
        var unnamed = Self.tab("u")
        unnamed.tabName = nil
        unnamed.contentTitle = "Alpha work"
        let tabs = [Self.tab("b", name: "Beta"), unnamed, Self.tab("c", name: "Charlie")]
        #expect(Self.ids(ChatSort.ordered(tabs, by: .name)) == ["u", "b", "c"])
    }

    @Test("單一比較器:級別優先,同級最近在前,全同為 nil")
    func comparator() {
        let t1 = AgentRow.Time.date(Self.now)
        #expect(ChatStatusOrder.isOrderedBefore((0, nil), (1, .now)) == true)
        #expect(ChatStatusOrder.isOrderedBefore((2, .now), (1, nil)) == false)
        #expect(ChatStatusOrder.isOrderedBefore((1, t1), (1, .now)) == false)
        #expect(ChatStatusOrder.isOrderedBefore((1, t1), (1, nil)) == true)
        #expect(ChatStatusOrder.isOrderedBefore((1, nil), (1, nil)) == nil)
        #expect(ChatStatusOrder.isOrderedBefore((1, .now), (1, .now)) == nil)
    }

    @Test("主機清單:改排序會存起來,重開還原;預設是需要你優先")
    func hostsModelPersists() {
        let store = InMemoryChatSortStore()
        func make() -> HostsModel {
            let model = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), chatSort: store, makeChannel: ChannelFactory().make)
            model.load()
            return model
        }
        let first = make()
        #expect(first.agentList.chatSort == .needsYouFirst)
        first.agentList.chatSort = .host
        #expect(store.load() == .host)
        #expect(make().agentList.chatSort == .host)
    }

    @Test("排序存本機,讀不懂的值退回預設")
    func persistence() {
        let defaults = UserDefaults(suiteName: "chat-sort-\(UUID().uuidString)")!
        let store = UserDefaultsChatSortStore(defaults: defaults)
        #expect(store.load() == .needsYouFirst)
        store.save(.name)
        #expect(UserDefaultsChatSortStore(defaults: defaults).load() == .name)
        defaults.set("bogus", forKey: "chatSort")
        #expect(store.load() == .needsYouFirst)
    }
}
