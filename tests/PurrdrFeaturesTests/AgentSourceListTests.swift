import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 不經 herdr 的對話在聊天列表(#1599、#1601):自成一列、第二行的標籤是來源名稱(#1701)。
/// 來源用虛構名稱:功能只依能力,不認名稱。
@Suite("其他對話來源:聊天列表")
@MainActor
struct AgentSourceListTests {
    private static let host = HostSelection.host(UUID())

    private static func chat(
        _ id: String, status: AgentStatus = .idle, title: String? = "整理種子清單", session: String? = "s-1", sourceName: String = "Nimbus"
    ) -> Agent {
        Agent(
            paneID: id, workspaceID: nil, kind: "claude", status: status, terminalTitle: title, titleIsDefault: false, userTitle: title,
            cwd: "/Users/demo/seed", session: session.map { AgentSessionReference(kind: "id", value: $0) },
            conversationReference: "ref-\(id)", source: ConversationSource(id: sourceName.lowercased(), name: sourceName, capabilities: [.read]))
    }

    private static let herdrAgent = Agent(
        paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .idle, workspaceLabel: "ledger", cwd: "/Users/demo/ledger",
        session: AgentSessionReference(kind: "id", value: "h-1"), tabID: "w1:t1")

    private static func snapshot(_ agents: [Agent]) -> HostSnapshot {
        HostSnapshot(
            version: "", workspaces: [Workspace(id: "w1", number: 1, label: "ledger")], agents: agents,
            tabs: [Tab(id: "w1:t1", workspaceID: "w1", number: 1, label: "api")], panes: [])
    }

    private static func source(_ agents: [Agent], preferences: ChatPreferences = ChatPreferences()) -> AgentListProjection.Source {
        AgentListProjection.Source(host: host, name: "Studio", snapshot: snapshot(agents), previews: [:], preferences: preferences)
    }

    private static func tabs(_ agents: [Agent], query: String = "", preferences: ChatPreferences = ChatPreferences()) -> [SpacesTab] {
        AgentListProjection.spacesSections(sources: [source(agents, preferences: preferences)], query: query).flatMap(\.tabs)
    }

    @Test("沒有 Tab 的對話自成一列,標籤是來源名稱;herdr 的列標籤是 herdr、不寫 Workspace")
    func standaloneRows() throws {
        let rows = Self.tabs([Self.herdrAgent, Self.chat("n:1"), Self.chat("n:2", title: "Water the plants", session: "s-2")])

        #expect(rows.map(\.key) == ["w1:t1", "n:1", "n:2"])
        let row = try rows.element(at: 1)
        #expect(row.tabName == nil)
        #expect(row.target == .pane(ChatRoute(host: Self.host, paneID: "n:1")))
        #expect(row.location == SpacesTab.Location(hostName: "Studio", source: "Nimbus"))
        let content = ChatRowContent(tab: row)
        #expect(content.lines.prefix(2) == [.title("整理種子清單"), .location(ChatRowLocation(hostName: "Studio", source: "Nimbus"))])
        let herdr = try rows.element(at: 0)
        #expect(herdr.location == SpacesTab.Location(hostName: "Studio", workspaceID: "w1", workspace: "ledger", source: "herdr"))
        #expect(try ChatRowContent(tab: herdr).lines.element(at: 1) == .location(ChatRowLocation(hostName: "Studio", source: "herdr")))
    }

    private static func merged(_ hosts: [(HostSelection, [Agent])], selecting current: HostSelection? = nil, query: String = "") async -> MergedAgentListModel {
        let model = MergedAgentListModel()
        var sources: [MergedAgentListModel.Source] = []
        for (host, agents) in hosts {
            let connection = FakeHostConnection()
            await connection.stub(.snapshot, snapshot(agents))
            sources.append(HerdrNotReadyScreensTests.source(connection, host: host))
        }
        model.update(sources: sources, selected: host)
        await model.load()
        model.currentHost = current
        model.query = query
        return model
    }

    @Test("列表裡有兩種來源才顯示標籤;只有一種時不顯示")
    func tagsOnlyWhenMixed() async {
        let mixed = await Self.merged([(Self.host, [Self.herdrAgent, Self.chat("n:1")])])
        #expect(Set(mixed.chatRows(in: .chats).map(\.location?.source)) == ["herdr", "Nimbus"])

        for only in [Self.herdrAgent, Self.chat("n:1")] {
            let model = await Self.merged([(Self.host, [only])])
            #expect(model.chatRows(in: .chats).map(\.location?.source) == [nil], "\(only.paneID)")
        }
    }

    @Test("搜尋縮到只剩一種時標籤還在,不會邊打字邊消失;Workspace 照舊找得到")
    func searchingKeepsTags() async {
        let model = await Self.merged([(Self.host, [Self.herdrAgent, Self.chat("n:1")])], query: "ledger")

        #expect(model.chatRows(in: .chats).map(\.key) == ["w1:t1"])
        #expect(model.chatRows(in: .chats).map(\.location?.source) == ["herdr"])
    }

    @Test("篩選主機後只看留在列表上的列;別台主機釘選的也算")
    func filteredHost() async throws {
        let lab = HostSelection.host(UUID())
        let model = await Self.merged([(Self.host, [Self.herdrAgent]), (lab, [Self.chat("n:1")])], selecting: Self.host)
        #expect(model.chatRows(in: .chats).map(\.location?.source) == [nil])

        model.actions(for: lab)?.togglePin(sessionID: "s-1")
        #expect(model.chatRows(in: .chats).map(\.location?.source) == ["herdr"])
        #expect(model.pinnedTabs(in: .chats).map(\.location?.source) == ["Nimbus"])
    }

    @Test("VoiceOver 念出主機、Workspace 與標籤")
    func spokenLocation() throws {
        let rows = Self.tabs([Self.herdrAgent, Self.chat("n:1")])

        #expect(try ChatRowView.accessibilityText(rows.element(at: 0)).contains("On Studio, ledger, herdr"))
        #expect(try ChatRowView.accessibilityText(rows.element(at: 1)).contains("On Studio, Nimbus"))
    }

    @Test("沒有標題的對話用 Agent 名稱,不用 pane id;兩則不算兄弟")
    func titleFallback() {
        let rows = Self.tabs([Self.chat("n:1", title: nil), Self.chat("n:2", title: nil, session: "s-2")])

        #expect(rows.map(\.title) == ["Claude Code", "Claude Code"])
    }

    @Test("搜尋比對標題、來源名稱與主機", arguments: ["種子", "nimbus", "studio"])
    func search(_ query: String) {
        #expect(Self.tabs([Self.chat("n:1")], query: query).map(\.key) == ["n:1"])
    }

    @Test("Agent 列的搜尋也比對來源名稱", arguments: ["種子", "nimbus"])
    func rowSearch(_ query: String) {
        let rows = AgentListProjection.sections(sources: [Self.source([Self.chat("n:1")])], query: query, visible: []).flatMap(\.rows)

        #expect(rows.map(\.paneID) == ["n:1"])
    }

    @Test("釘選以 session 為身分;沒有 session 不能釘")
    func pinning() throws {
        let preferences = ChatPreferences(pinned: ["s-1": Date(timeIntervalSince1970: 1)])

        let pinned = Self.tabs([Self.chat("n:1")], preferences: preferences)
        #expect(try pinned.element(at: 0).pinnedAt == Date(timeIntervalSince1970: 1))
        #expect(try pinned.element(at: 0).chatSessionIDs == ["s-1"])
        let without = Self.tabs([Self.chat("n:2", session: nil)], preferences: preferences)
        #expect(try without.element(at: 0).pinnedAt == nil)
        #expect(try without.element(at: 0).chatSessionIDs.isEmpty)
    }

    @Test("需要你:沒有 Workspace 的對話各算一個,並排在前面")
    func needsYou() {
        let agents = [Self.herdrAgent, Self.chat("n:1", status: .blocked), Self.chat("n:2", status: .blocked, session: "s-2")]

        #expect(ChatUnread.attentionCount(sources: [Self.source(agents)], visible: []) == 2)
        #expect(ChatSort.ordered(Self.tabs(agents), by: .needsYouFirst).map(\.key) == ["n:1", "n:2", "w1:t1"])
    }

    @Test("長按選單沒有版面圖、重新命名、關閉與在此新增聊天")
    func menu() {
        #expect(WorkspaceMenuLevel.tabless(WorkspaceMenuAvailability(newWindow: true, chats: true)).entries == [.openInNewWindow, .pin, .mute])
        #expect(WorkspaceMenuLevel.tabless(WorkspaceMenuAvailability()).entries.isEmpty)
    }

    @Test("不進即時動態")
    func noLiveActivity() throws {
        let rows = AgentListProjection.sections(sources: [Self.source([Self.herdrAgent, Self.chat("n:1")])], query: "").flatMap(\.rows)
        let agents = LiveActivityTracker.agents(rows: rows, hostName: { _ in "Studio" }, pairings: [:])

        #expect(agents.map(\.paneID) == ["w1:p1"])
        #expect(Self.tabs([Self.chat("n:1")]).map(\.isStandalone) == [true])
        #expect(Self.tabs([Self.herdrAgent]).map(\.isStandalone) == [false])
    }

    @Test("來源名稱不影響任何行為", arguments: ["Orca", "herdr", "Nimbus"])
    func nameIsDisplayOnly(_ name: String) throws {
        let agent = Self.chat("n:1", sourceName: name)
        let rows = Self.tabs([agent])

        #expect(rows.map(\.isStandalone) == [true])
        #expect(rows.map(\.chatSessionIDs) == [["s-1"]])
        #expect(try rows.element(at: 0).location?.source == name)
        #expect(agent.transcriptTarget?.source == .hostReference("ref-n:1"))
    }
}
