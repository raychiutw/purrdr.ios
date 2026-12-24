import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 讀其他來源的對話(#1602):來源斷線、恢復、重連換參照、快取與列表預覽。來源用虛構名稱。
@MainActor
@Suite("其他對話來源:閱讀")
struct AgentSourceReadingTests {
    typealias ReferenceHost = ConversationHostReferenceTests.ReferenceHost
    typealias Page = HostServiceProtocol.ConversationPage

    private static let paneID = "n:chat-1"

    private static func chat(reference: String? = "ref-1", session: String? = "s-1") -> Agent {
        Agent(
            paneID: paneID, workspaceID: nil, kind: "claude", status: reference == nil ? .unknown : .idle, userTitle: "Seeds",
            session: session.map { AgentSessionReference(kind: "id", value: $0) }, conversationReference: reference,
            source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: reference == nil ? [] : [.read]))
    }

    private static func page(_ ids: [String], reset: Bool, cursor: String) -> Page {
        Page(reset: reset, messages: ids.map { ConversationHostReferenceTests.json($0) }, cursor: cursor)
    }

    private static func model(
        _ host: ReferenceHost, cache: InMemoryConversationCache = InMemoryConversationCache(), knownAgent: Agent? = nil,
        updates: HostUpdates? = nil
    ) -> ConversationModel {
        ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: paneID,
            knownSessionID: knownAgent?.sessionID, knownAgent: knownAgent, cache: cache, clock: TestClock().clock, updates: updates)
    }

    private static func ids(_ model: ConversationModel) -> [String] { model.items.map(\.id) }

    private static func snapshot(_ agent: Agent) -> HostSnapshot {
        var snapshot = HostSnapshot(version: "", agents: [agent])
        snapshot.agentSources = [
            AgentSourceStatus(id: "nimbus", name: "Nimbus", state: agent.conversationReference == nil ? .notRunning : .available)
        ]
        snapshot.herdrUnreadiness = .notInstalled
        return snapshot
    }

    @Test("來源斷線:已開著的對話仍在並標明無法使用;恢復後用新參照接著讀,不重複不漏")
    func unavailableAndResume() async {
        let fake = FakeHostConnection()
        for agent in [Self.chat(), Self.chat(reference: nil), Self.chat(reference: "ref-2")] {
            await fake.stub(.snapshot, Self.snapshot(agent))
        }
        let host = ReferenceHost(base: fake, openPages: [
            Self.page(["m1", "m2"], reset: true, cursor: "c1"), Self.page(["m2", "m3"], reset: false, cursor: "c2"),
        ])
        let model = Self.model(host)

        await model.poll()
        let loaded = Self.ids(model)
        #expect(loaded.count == 2)
        #expect(model.banner == nil)

        await model.poll()
        #expect(model.banner == .sourceUnavailable("Nimbus"))
        #expect(model.phase == .ready)
        #expect(Self.ids(model) == loaded)

        await host.reconnect(issuing: "ref-2")
        await model.poll()
        #expect(model.banner == nil)
        #expect(Self.ids(model).count == 3)
        #expect(Array(Self.ids(model).prefix(2)) == loaded)
        #expect(await host.opened.map(\.location) == [.hostReference("ref-1"), .hostReference("ref-2")])
        #expect(await host.opened.map(\.cursor) == [nil, "c1"])
    }

    @Test("打開時來源已斷線:有快取就顯示快取並標明;沒有 session 的對話也一樣", arguments: ["s-1", nil] as [String?])
    func unavailableShowsCache(_ session: String?) async {
        let cache = InMemoryConversationCache()
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, Self.snapshot(Self.chat(session: session)))
        await fake.stub(.snapshot, Self.snapshot(Self.chat(reference: nil, session: session)))
        let host = ReferenceHost(base: fake, openPages: [Self.page(["m1"], reset: true, cursor: "c1")])
        let first = Self.model(host, cache: cache)
        await first.poll()

        let reopened = Self.model(host, cache: cache, knownAgent: Self.chat(reference: nil, session: session))
        await reopened.poll()

        #expect(reopened.banner == .sourceUnavailable("Nimbus"))
        #expect(reopened.phase == .ready)
        #expect(Self.ids(reopened) == Self.ids(first))
    }

    @Test("打開時來源已斷線又沒有快取:說明看不到")
    func unavailableWithoutCache() async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, Self.snapshot(Self.chat(reference: nil)))
        let model = Self.model(ReferenceHost(base: fake, openPages: []))

        await model.poll()

        #expect(model.phase == .sourceUnreadable)
    }

    @Test("追蹤中主機回來源無法使用:標明,不當成一般讀取失敗")
    func streamReportsUnavailable() async throws {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, Self.snapshot(Self.chat()))
        let host = ReferenceHost(base: fake, openPages: [Self.page(["m1"], reset: true, cursor: "c1")])
        let model = Self.model(host)
        await model.poll()

        await host.breakStream(HostServiceError.agentSourceUnavailable(message: "gone"))

        try await waitUntil { await MainActor.run { model.banner == .sourceUnavailable("Nimbus") } }
        #expect(Self.ids(model).count == 1)
    }

    @Test("第一次讀取就回來源無法使用、手上沒有內容:說明看不到")
    func openReportsUnavailable() async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, Self.snapshot(Self.chat()))
        let host = ReferenceHost(base: fake, openPages: [])
        await host.failOpen(HostServiceError.agentSourceUnavailable(message: "gone"))
        let model = Self.model(host)

        await model.poll()

        #expect(model.phase == .sourceUnreadable)
        #expect(model.banner == nil)
    }

    @Test("主機不認得手上的參照:下一輪先重讀 Agent 清單拿新參照")
    func staleReferenceRereadsAgentList() async throws {
        let fake = FakeHostConnection()
        await fake.setAdvertisedFeatures([.agentSources])
        await fake.expectSubscription()
        // 訂閱建立前後各讀一次快照。
        for _ in 0..<2 { await fake.stub(.snapshot, Self.snapshot(Self.chat())) }
        let host = ReferenceHost(base: fake, issued: "ref-2", openPages: [Self.page(["m1"], reset: true, cursor: "c1")])
        let updates = HostUpdates(client: HerdrClient(connection: host), sleep: RecordingSleeper { _ in true }.sleep)
        let task = Task { await updates.run() }
        defer { task.cancel() }
        try await waitUntil { await updates.isSubscribed }
        let model = Self.model(host, updates: updates)

        await model.poll()
        await fake.stub(.snapshot, Self.snapshot(Self.chat(reference: "ref-2")))
        await model.poll()

        #expect(await host.opened.map(\.location) == [.hostReference("ref-1"), .hostReference("ref-2")])
        #expect(model.banner == nil)
        #expect(Self.ids(model).count == 1)
    }

    @Test("來源好好的、只是這段對話沒有能力:已讀到的留著,不標成斷線")
    func noCapabilityIsNotUnavailable() async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, Self.snapshot(Self.chat()))
        var snapshot = Self.snapshot(Self.chat(reference: nil))
        snapshot.agentSources = [AgentSourceStatus(id: "nimbus", name: "Nimbus", state: .available)]
        await fake.stub(.snapshot, snapshot)
        let host = ReferenceHost(base: fake, openPages: [Self.page(["m1"], reset: true, cursor: "c1")])
        let model = Self.model(host)

        await model.poll()
        await model.poll()

        #expect(model.phase == .ready)
        #expect(Self.ids(model).count == 1)
        #expect(model.banner == nil)
    }

    @Test(
        "換了對話之後讀取失敗:舊內容不會用新的對話鍵存進快取",
        arguments: [
            TranscriptTarget(dialect: .claude, hostReference: "ref-gone", key: .session("s-2")),
            TranscriptTarget(
                dialect: .claude, location: .id(TranscriptDialect.claude.locator, "00000000-0000-0000-0000-000000000002", cwd: "/Users/demo/p"), key: .session("s-2")),
        ])
    func failedSwitchDoesNotCacheOldContent(_ next: TranscriptTarget) async {
        let host = ReferenceHost(openPages: [Self.page(["m1"], reset: true, cursor: "c1")])
        let cache = InMemoryConversationCache()
        let feed = TranscriptFeed(
            reader: TranscriptReader(connection: host), cache: cache, chatKey: Self.paneID, knownKey: nil,
            clock: TestClock().clock, readLimits: { TranscriptReadLimits(openLines: 40, maxBytes: 0, emptyWindowBackfillPages: 0) },
            pageLines: 200, timings: nil)
        let first = TranscriptTarget(dialect: .claude, hostReference: "ref-1", key: .session("s-1"))
        _ = await feed.bind(to: first)
        _ = await feed.read(first)

        // `/clear` 之後新的對話檔還沒出現。
        await host.failOpen(TranscriptReadError.absent)
        _ = await feed.bind(to: next)
        #expect(await feed.read(next) != .caughtUp)
        await feed.saveCache()

        #expect(await cache.load(chatKey: Self.paneID) == nil)
        feed.stopFollowing()
    }

    @Test("放掉讀不到的位置之後,已讀到的內容照樣寫得進快取")
    func cacheDoesNotNeedLocation() async throws {
        let host = ReferenceHost(openPages: [Self.page(["m1"], reset: true, cursor: "c1")])
        let cache = InMemoryConversationCache()
        let feed = TranscriptFeed(
            reader: TranscriptReader(connection: host), cache: cache, chatKey: Self.paneID, knownKey: .pane(Self.paneID),
            clock: TestClock().clock, readLimits: { TranscriptReadLimits(openLines: 40, maxBytes: 0, emptyWindowBackfillPages: 0) },
            pageLines: 200, timings: nil)
        let target = TranscriptTarget(dialect: nil, hostReference: "ref-1", key: .pane(Self.paneID))
        _ = await feed.bind(to: target)
        #expect(await feed.read(target) == .caughtUp)
        await host.reconnect(issuing: "ref-2")
        try await waitUntil { await MainActor.run { feed.isFollowingForTesting == false } }

        _ = await feed.read(target)

        #expect(feed.cacheSnapshot()?.messages.map(\.id).count == 1)
        feed.stopFollowing()
    }

    @Test("來源斷線時列表預覽保留,恢復後重讀")
    func previewKeptWhileUnavailable() async throws {
        let fake = FakeHostConnection()
        for agent in [Self.chat(), Self.chat(reference: nil), Self.chat(reference: "ref-2")] {
            await fake.stub(.snapshot, Self.snapshot(agent))
        }
        let host = ReferenceHost(base: fake, openPages: [])
        await host.preview("Sow the basil")
        let list = AgentListModel(client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host))

        await list.load()
        #expect(list.previews[Self.paneID]?.text == "Sow the basil")
        await list.load()
        #expect(list.previews[Self.paneID]?.text == "Sow the basil")
        await host.preview("Basil is up")
        await list.load()

        #expect(list.previews[Self.paneID]?.text == "Basil is up")
        #expect(await host.previewKeys == [[Self.paneID], [Self.paneID]])
    }
}
