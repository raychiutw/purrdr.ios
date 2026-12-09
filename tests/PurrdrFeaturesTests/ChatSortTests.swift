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
        tab.hostName = host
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
