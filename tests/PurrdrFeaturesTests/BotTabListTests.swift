import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 聊天與 Bot 兩個分頁的清單(#1739):種類只看主機回報的 `chat_kind`。來源用虛構名稱。
@MainActor
@Suite("Bot 分頁:清單")
struct BotTabListTests {
    static func source(groupName: String? = nil) -> ConversationSource {
        ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.read, .send], groupName: groupName)
    }

    static func agent(
        _ pane: String, _ title: String, status: AgentStatus = .idle, kind: BotChatKind? = nil, group: String? = nil
    ) -> Agent {
        Agent(
            paneID: pane, workspaceID: nil, kind: "claude", status: status, titleIsDefault: false, userTitle: title,
            conversationReference: pane, source: source(groupName: group), botKind: kind)
    }

    static let snapshot = HostSnapshot(version: "1", workspaces: [], agents: [
        agent("n:1", "Tidy list"),
        // 名稱像群組、但主機沒回報種類:留在聊天。
        agent("n:2", "Bot Group", status: .blocked, group: "Crew"),
        agent("n:3", "Docs Helper", status: .blocked, kind: .bot),
        agent("n:4", "Watering rota", kind: .botGroup, group: "Crew"),
    ])

    static func model() async -> HostsModel {
        let service = InMemoryHostService.serving(snapshots: [snapshot])
        let model = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), demoHostService: service, makeChannel: { _, _, _ in InertHostChannel() })
        model.load()
        model.enterDemoMode()
        await model.agentList.load()
        return model
    }

    @Test("Bot 與 Bot 群組在 Bot 分頁,其餘在聊天分頁;第二行寫種類")
    func splitByReportedKind() async {
        let list = await Self.model().agentList

        #expect(Set(list.chatRows(in: .chats).map(\.title)) == ["Tidy list", "Bot Group"])
        #expect(Set(list.chatRows(in: .bots).map(\.title)) == ["Docs Helper", "Watering rota"])
        let second = Dictionary(uniqueKeysWithValues: list.chatRows(in: .bots).map { ($0.title, $0.location?.source) })
        #expect(second == ["Docs Helper": "Bot", "Watering rota": "Bot Group"])
        // 聊天分頁只有一種來源:照舊不標。
        #expect(list.chatRows(in: .chats).allSatisfy { $0.location?.source == nil })
    }

    @Test("需要你各分頁算自己的,加起來和原本一樣")
    func needsYouPerTab() async {
        let list = await Self.model().agentList

        #expect(list.needsYouCount(in: .chats) == 1)
        #expect(list.needsYouCount(in: .bots) == 1)
        #expect(list.needsYouCount() == 2)
    }

    @Test("搜尋、釘選各分頁各看自己的")
    func searchAndPinPerTab() async throws {
        let list = await Self.model().agentList

        list.botQuery = "docs"
        #expect(list.chatRows(in: .bots).map(\.title) == ["Docs Helper"])
        #expect(list.chatRows(in: .chats).count == 2)
        #expect(list.spacesSections(in: .chats).flatMap(\.tabs).count == 2)
    }

    @Test("打開哪個分頁看回報的種類;還沒讀到不下結論")
    func listKindOfRoute() async {
        let list = await Self.model().agentList

        #expect(list.listKind(of: ChatRoute(host: .demo, paneID: "n:3")) == .bots)
        #expect(list.listKind(of: ChatRoute(host: .demo, paneID: "n:2")) == .chats)
        #expect(list.listKind(of: ChatRoute(host: .demo, paneID: "n:9")) == nil)
    }

    @Test("只有 Bot 時聊天分頁是空的,Bot 分頁有列;反過來也是")
    func contentPerTab() async {
        let service = InMemoryHostService.serving(snapshots: [HostSnapshot(version: "1", workspaces: [], agents: [Self.agent("n:3", "Docs", kind: .bot)])])
        let model = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), demoHostService: service, makeChannel: { _, _, _ in InertHostChannel() })
        model.load()
        model.enterDemoMode()
        await model.agentList.load()

        #expect(model.agentList.content(in: .chats) == .empty)
        #expect(model.agentList.content(in: .bots) == .list)
    }
}
