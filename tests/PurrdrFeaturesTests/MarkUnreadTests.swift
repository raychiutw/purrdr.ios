import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 使用者自己把聊天標成未讀(#1721):疊在「未讀」(#41)與「未看過的動態」之上,只改這支裝置。
@MainActor
@Suite("聊天標成未讀")
struct MarkUnreadTests {
    typealias Base = UnreadPinnedTests
    static let p6 = ChatRoute(host: Base.studio, paneID: "w1:p6")

    /// 一台主機、`w1:p6` 閒置且沒有任何未讀。
    private static func loaded(
        _ clock: MarkerClock, preferences: any ChatPreferencesStore = InMemoryChatPreferencesStore(),
        snapshots: [((inout [String: Any]) -> Void)?] = [nil]
    ) async -> (MergedAgentListModel, Base.Host) {
        let studio = await Base.host(Base.studio, clock: clock, preferences: preferences, snapshots: snapshots)
        let model = Base.merged([studio])
        await model.load()
        return (model, studio)
    }

    private static func p6Tab(_ model: MergedAgentListModel) throws -> SpacesTab {
        try #require(model.allTabs.first { $0.agent?.paneID == "w1:p6" })
    }

    private static func status(_ tab: SpacesTab) -> AgentStatus? {
        guard case .agent(_, let status) = tab.avatar else { return nil }
        return status
    }

    @Test("標成未讀:和一般未讀一樣(實心的完成、粗體、VoiceOver 念有新動態);標成已讀還原")
    func markAndUnmark() async throws {
        let (model, _) = await Self.loaded(MarkerClock(Base.t0))
        var tab = try Self.p6Tab(model)
        #expect(!model.isUnread(tab))
        #expect(Self.status(tab) == .idle)

        model.markUnread(tab)
        tab = try Self.p6Tab(model)
        #expect(model.isUnread(tab))
        #expect(Self.status(tab) == .done)
        #expect(ChatRowContent(tab: tab).showsNewActivity)
        #expect(ChatRowView.accessibilityText(tab).hasPrefix("New Activity, "))
        #expect(Base.row("w1:p6", in: model)?.isUnread == true)

        model.markRead(tab)
        tab = try Self.p6Tab(model)
        #expect(!model.isUnread(tab))
        #expect(Self.status(tab) == .idle)
        #expect(!ChatRowContent(tab: tab).showsNewActivity)
    }

    @Test("已經未讀(有新回覆)的聊天:標成已讀清掉一般的未讀")
    func markReadClearsRealUnread() async throws {
        let (model, studio) = await Self.loaded(MarkerClock(Base.t0))
        studio.source.list.previews = ["w1:p6": Base.preview(Base.t0.addingTimeInterval(120))]
        let tab = try Self.p6Tab(model)
        #expect(model.isUnread(tab))

        model.markRead(tab)

        #expect(!model.isUnread(try Self.p6Tab(model)))
        #expect(Self.status(try Self.p6Tab(model)) == .idle)
    }

    @Test("標成未讀只改列表:即時動態看到的仍是閒置")
    func markDoesNotReachLiveActivity() async throws {
        let (model, _) = await Self.loaded(MarkerClock(Base.t0))
        model.markUnread(try Self.p6Tab(model))

        let agents = LiveActivityTracker.agents(rows: model.agentRows, hostName: { _ in "Studio" }, pairings: [:])

        #expect(agents.allSatisfy { $0.status != .done })
    }

    @Test("打開聊天就變成已讀;離開後不會回到未讀")
    func openingClearsTheMark() async throws {
        let (model, _) = await Self.loaded(MarkerClock(Base.t0))
        model.markUnread(try Self.p6Tab(model))

        model.chatAppeared(Self.p6)
        #expect(!model.isUnread(try Self.p6Tab(model)))
        model.chatDisappeared(Self.p6)
        #expect(!model.isUnread(try Self.p6Tab(model)))
    }

    @Test("正開著的聊天標成未讀:立刻看得到,離開後仍在,再打開才清掉")
    func markingTheOpenChatStays() async throws {
        let (model, _) = await Self.loaded(MarkerClock(Base.t0))
        model.chatAppeared(Self.p6)
        model.markUnread(try Self.p6Tab(model))
        #expect(model.isUnread(try Self.p6Tab(model)))
        model.chatDisappeared(Self.p6)
        #expect(model.isUnread(try Self.p6Tab(model)))
        model.chatAppeared(Self.p6)
        #expect(!model.isUnread(try Self.p6Tab(model)))
    }

    @Test("列表還沒讀到就打開聊天:離開時補清標記")
    func openedBeforeTheListLoaded() async throws {
        let preferences = InMemoryChatPreferencesStore(ChatPreferences(markedUnread: [Base.sessionP6]))
        let studio = await Base.host(Base.studio, clock: MarkerClock(Base.t0), preferences: preferences)
        let model = Base.merged([studio])

        model.chatAppeared(Self.p6)
        await model.load()
        model.chatDisappeared(Self.p6)

        #expect(preferences.load().markedUnread.isEmpty)
    }

    @Test("推播冷啟動打開的聊天:列表讀到就清標記,不必等離開")
    func coldStartClearsWhenTheListArrives() async throws {
        let preferences = InMemoryChatPreferencesStore(ChatPreferences(markedUnread: [Base.sessionP6]))
        let studio = await Base.host(Base.studio, clock: MarkerClock(Base.t0), preferences: preferences)
        let model = Base.merged([studio])
        let driver = Task { await model.chatSeen.run(observing: model) }
        defer { driver.cancel() }

        model.chatAppeared(Self.p6)
        await model.load()

        #expect(await pollUntil { preferences.load().markedUnread.isEmpty })
    }

    @Test("標別的聊天未讀,不影響同一台主機上還在等 session 的已開聊天")
    func markingAnotherChatKeepsPendingOpenings() async throws {
        let other = ChatRoute(host: Base.studio, paneID: "w1:pA")
        let session = "pending-session"
        let preferences = InMemoryChatPreferencesStore(ChatPreferences(markedUnread: [session]))
        let (model, _) = await Self.loaded(
            MarkerClock(Base.t0), preferences: preferences,
            snapshots: [
                { SnapshotEdit.agent(other.paneID, in: &$0) { $0["agent_session"] = nil } },
                { SnapshotEdit.agent(other.paneID, in: &$0) { $0["agent_session"] = ["source": "claude", "kind": "id", "value": session, "agent": "claude"] } },
            ])
        model.chatAppeared(other)

        model.markUnread(try Self.p6Tab(model))
        await model.load()
        model.chatDisappeared(other)

        #expect(preferences.load().markedUnread == [Base.sessionP6])
    }

    @Test("同一個 Tab 換了 session:新的聊天不沿用標記")
    func newSessionInTheSameTabIsNotMarked() async throws {
        let (model, _) = await Self.loaded(
            MarkerClock(Base.t0),
            snapshots: [nil, { SnapshotEdit.agent("w1:p6", in: &$0) { $0["agent_session"] = ["source": "claude", "kind": "id", "value": "new-session", "agent": "claude"] } }])
        model.markUnread(try Self.p6Tab(model))
        #expect(model.isUnread(try Self.p6Tab(model)))

        await model.load()

        #expect(!model.isUnread(try Self.p6Tab(model)))
    }

    @Test("「未看過的動態」規則不變:使用者標記不寫進它的記錄,之後真的完成仍算新動態")
    func markDoesNotPolluteSeenRecord() async throws {
        let (model, studio) = await Self.loaded(MarkerClock(Base.t0))
        var tab = try Self.p6Tab(model)
        model.chatSeen.observe([.init(host: tab.host, tabs: [tab])], visible: [])
        model.markUnread(tab)
        tab = try Self.p6Tab(model)
        #expect(ChatActivity(tab: tab) == nil)
        model.chatSeen.observe([.init(host: tab.host, tabs: [tab])], visible: [])
        #expect(!model.chatSeen.hasUnseenActivity(tab))

        studio.source.list.previews = ["w1:p6": Base.preview(Base.t0.addingTimeInterval(120))]
        tab = try Self.p6Tab(model)
        #expect(ChatActivity(tab: tab) == .done)
        model.chatSeen.observe([.init(host: tab.host, tabs: [tab])], visible: [])
        #expect(model.chatSeen.hasUnseenActivity(tab))
    }

    @Test("標記不算「離開期間」")
    func markIsNotAway() async throws {
        let clock = MarkerClock(Base.t0)
        let (model, _) = await Self.loaded(clock)
        model.chatAppeared(Self.p6)
        model.chatDisappeared(Self.p6)
        clock.now = Base.t0.addingTimeInterval(3600)
        model.markUnread(try Self.p6Tab(model))
        #expect(Base.row("w1:p6", in: model)?.isUnread == true)
        #expect(Base.row("w1:p6", in: model)?.isAway == false)
    }

    @Test("只改本機:不通知靜音清單;存起來重開仍在")
    func persistsLocally() async throws {
        let suite = "MarkUnreadTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (model, studio) = await Self.loaded(MarkerClock(Base.t0), preferences: UserDefaultsChatPreferencesStore(defaults: defaults))
        var notified = 0
        studio.source.actions.mutedChanged = { _ in notified += 1 }

        model.markUnread(try Self.p6Tab(model))

        #expect(notified == 0)
        #expect(await studio.fake.executions.count == 1, "只有載入那一次,沒有寫主機")
        #expect(UserDefaultsChatPreferencesStore(defaults: defaults).load().markedUnread == [Base.sessionP6])
    }

    @Test("舊的偏好(沒有 markedUnread)照樣讀出")
    func legacyPreferencesDecode() throws {
        let preferences = try JSONDecoder().decode(ChatPreferences.self, from: Data(#"{"pinned":{},"muted":["s"]}"#.utf8))
        #expect(preferences.muted == ["s"])
        #expect(preferences.markedUnread.isEmpty)
    }

    @Test("其他來源的聊天也能標;打開就清掉")
    func otherSources() async throws {
        let host = HostSelection.host(UUID())
        let agent = Agent(
            paneID: "n:1", workspaceID: nil, kind: "claude", status: .idle, terminalTitle: "整理", titleIsDefault: false, userTitle: "整理",
            session: AgentSessionReference(kind: "id", value: "s-1"), conversationReference: "ref",
            source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.read]))
        let connection = FakeHostConnection()
        await connection.stub(.snapshot, HostSnapshot(version: "", workspaces: [], agents: [agent], tabs: [], panes: []))
        let model = MergedAgentListModel()
        model.update(sources: [HerdrNotReadyScreensTests.source(connection, host: host)], selected: host)
        await model.load()

        model.markUnread(try #require(model.allTabs.first))
        #expect(model.isUnread(try #require(model.allTabs.first)))

        model.chatAppeared(ChatRoute(host: host, paneID: "n:1"))
        #expect(!model.isUnread(try #require(model.allTabs.first)))
    }

    @Test("選單:有 session 的聊天才有標成未讀／已讀,沒有 Tab 的對話也有")
    func menuEntries() {
        #expect(WorkspaceMenuLevel.tabless(WorkspaceMenuAvailability(chats: true, readState: true)).entries == [.readState, .pin, .mute])
        #expect(WorkspaceMenuLevel.tab(WorkspaceMenuAvailability(newWindow: true, chats: true, readState: true)).entries.prefix(3) == [.openInNewWindow, .readState, .pin])
        #expect(!WorkspaceMenuLevel.tab(WorkspaceMenuAvailability(newWindow: true, chats: true, tab: true)).entries.contains(.readState))
    }
}
