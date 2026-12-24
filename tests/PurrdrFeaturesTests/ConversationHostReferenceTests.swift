import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 讀取位置是主機給的不透明參照(#1600):開啟、往前翻、續讀不定位檔案,需要路徑的功能不提供;快取與釘選仍以 session 為身分。
@MainActor
@Suite("對話的讀取位置:不透明參照")
struct ConversationHostReferenceTests {
    typealias Page = HostServiceProtocol.ConversationPage

    nonisolated static let sessionID = TranscriptFeedChannelTests.sessionID
    nonisolated static let paneID = "orca:chat-1"

    nonisolated static func json(_ id: String, _ text: String = "text") -> String { TranscriptFeedChannelTests.json(id, "assistant", text) }

    nonisolated static func target(_ reference: String) -> TranscriptTarget {
        TranscriptTarget(dialect: .claude, hostReference: reference, key: .session(sessionID))
    }

    /// 扮演主機:只認得目前發出的參照(重連後換一個),記下每次收到的讀取位置與游標。
    actor ReferenceHost: ForwardingHostConnection, ConversationPreviewReading {
        nonisolated let base: any HostConnection
        private var issued: String
        private var openPages: [Page]
        private var olderPages: [Page]
        private(set) var opened: [(location: ConversationLocation, cursor: String?)] = []
        private(set) var older: [(location: ConversationLocation, cursor: String)] = []
        private(set) var locateCount = 0
        private(set) var awayPaths: [String] = []
        private(set) var previewKeys: [[String]] = []
        /// 第一次預覽讀取讀不到的 key(主機那一組丟錯)。
        private var failingOnce: Set<String> = []
        func failOnce(_ key: String) { failingOnce = [key] }
        /// 預覽回這段文字(`nil` 是沒有可讀訊息)。
        private var previewText: String?
        func preview(_ text: String) { previewText = text }
        /// 之後的開啟都丟這個錯。
        private var openError: (any Error & Sendable)?
        func failOpen(_ error: (any Error & Sendable)?) { openError = error }
        func conversationPreviewReadings(of requests: [PreviewRequest]) async throws -> [String: PreviewReading] {
            previewKeys.append(requests.map(\.key).sorted())
            let failing = failingOnce
            failingOnce = []
            return Dictionary(uniqueKeysWithValues: requests.map {
                ($0.key, failing.contains($0.key)
                    ? .failed
                    : PreviewReading(version: nil, change: .whole, preview: previewText.map { MessagePreview(text: $0, date: nil, isFromUser: false) }))
            })
        }
        private var continuation: AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.Continuation?

        init(base: any HostConnection = FakeHostConnection(), issued: String = "ref-1", openPages: [Page], olderPages: [Page] = []) {
            self.base = base
            self.issued = issued
            self.openPages = openPages
            self.olderPages = olderPages
        }

        func reconnect(issuing reference: String) {
            issued = reference
            continuation?.finish()
            continuation = nil
        }

        func push(_ page: Page) { continuation?.yield(.init(streamId: "s", page: page)) }

        func breakStream(_ error: any Error & Sendable) { continuation?.finish(throwing: error) }

        func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile {
            locateCount += 1
            return TranscriptFile(path: TranscriptFeedChannelTests.path, size: 1)
        }

        private func accept(_ location: ConversationLocation) throws {
            if let reference = location.hostReference, reference != issued { throw TranscriptReadError.invalidReference }
        }

        func openConversation(_ location: ConversationLocation, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
            opened.append((location, cursor))
            if let openError { throw openError }
            try accept(location)
            let (updates, newContinuation) = AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.makeStream()
            continuation = newContinuation
            return ConversationStream(streamID: "s", page: openPages.removeFirst(), ended: nil, updates: updates)
        }

        func closeConversation(streamID: String) async {}

        func readOlderConversation(_ location: ConversationLocation, cursor: String, limit: Int, maxBytes: Int?) async throws -> Page {
            older.append((location, cursor))
            try accept(location)
            return olderPages.removeFirst()
        }

        func supportsPagedToolOutput() async -> Bool { true }
        func readConversationPreviews(_ entries: [HostServiceProtocol.TranscriptPreviewEntry]) async throws -> [HostServiceProtocol.ConversationPreview] { [] }
        func readConversationSubagent(
            path: String, callID: String, agentID: String?, knownChecksum: String?
        ) async throws -> HostServiceProtocol.ConversationSubagentResult { throw FakeHostConnectionError.unsupported }
        func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult {
            awayPaths.append(path)
            return .init(requestId: "a", turns: 3, workMinutes: 1)
        }
        func readWorkflowRun(
            sessionFolder: String, runID: String, knownChecksum: String?
        ) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult { throw FakeHostConnectionError.unsupported }
    }

    private static func feed(_ host: ReferenceHost, cache: InMemoryConversationCache = InMemoryConversationCache()) -> TranscriptFeed {
        TranscriptFeed(
            reader: TranscriptReader(connection: host), cache: cache, chatKey: paneID, knownKey: .session(sessionID), clock: TestClock().clock,
            readLimits: { TranscriptReadLimits(openLines: 40, maxBytes: 0, emptyWindowBackfillPages: 25) }, pageLines: 200, timings: nil)
    }

    private static func ids(_ feed: TranscriptFeed) -> [String] { feed.messages.map(\.id) }

    @Test("開啟、追蹤、往前翻、重連續讀:只用主機給的參照與游標,不定位檔案,訊息不重複不漏")
    func readsByReference() async throws {
        let host = ReferenceHost(
            openPages: [
                Page(reset: true, messages: [Self.json("m3"), Self.json("m4")], cursor: "c1", olderCursor: "o1"),
                Page(reset: false, messages: [Self.json("m5"), Self.json("m6")], cursor: "c3"),
            ],
            olderPages: [Page(reset: false, messages: [Self.json("m1"), Self.json("m2"), Self.json("m3")])])
        let feed = Self.feed(host)
        _ = await feed.bind(to: Self.target("ref-1"))

        #expect(await feed.read(Self.target("ref-1")) == .caughtUp)
        #expect(Self.ids(feed) == ["m3", "m4"])
        #expect(feed.path == nil)

        await host.push(Page(reset: false, messages: [Self.json("m4"), Self.json("m5")], cursor: "c2"))
        try await waitUntil { await MainActor.run { Self.ids(feed) == ["m3", "m4", "m5"] } }

        await feed.loadOlder()
        #expect(Self.ids(feed) == ["m1", "m2", "m3", "m4", "m5"])

        await host.reconnect(issuing: "ref-2")
        try await waitUntil { await MainActor.run { feed.isFollowingForTesting == false } }
        #expect(await feed.read(Self.target("ref-2")) == .caughtUp)
        #expect(Self.ids(feed) == ["m1", "m2", "m3", "m4", "m5", "m6"])

        #expect(await host.opened.map(\.location) == [.hostReference("ref-1"), .hostReference("ref-2")])
        #expect(await host.opened.map(\.cursor) == [nil, "c2"])
        #expect(await host.older.map(\.location) == [.hostReference("ref-1")])
        #expect(await host.older.map(\.cursor) == ["o1"])
        #expect(await host.locateCount == 0)
        feed.stopFollowing()
    }

    @Test("快取:戳記仍是 session,不保存參照與路徑;重開後先還原,再用新的參照開啟")
    func cacheDoesNotKeepReference() async throws {
        let cache = InMemoryConversationCache()
        let first = ReferenceHost(openPages: [Page(reset: true, messages: [Self.json("a")], cursor: "c1")])
        let feed = Self.feed(first, cache: cache)
        _ = await feed.bind(to: Self.target("ref-1"))
        _ = await feed.read(Self.target("ref-1"))
        feed.stopFollowing()

        let saved = try #require(await cache.load(chatKey: Self.paneID))
        #expect(saved.matches(sessionID: Self.sessionID))
        #expect(saved.path == nil)
        let encoded = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        #expect(!encoded.contains("ref-1"))

        let second = ReferenceHost(issued: "ref-2", openPages: [Page(reset: true, messages: [Self.json("a"), Self.json("b")], cursor: "c9")])
        let reopened = Self.feed(second, cache: cache)
        #expect(await reopened.restoreFromCache())
        #expect(Self.ids(reopened) == ["a"])
        _ = await reopened.bind(to: Self.target("ref-2"))
        #expect(await reopened.read(Self.target("ref-2")) == .caughtUp)
        #expect(Self.ids(reopened) == ["a", "b"])
        #expect(await second.opened.map(\.location) == [.hostReference("ref-2")])
        reopened.stopFollowing()
    }

    @Test("主機不認得手上的參照:回報 notLocated,下一次讀取用新的參照恢復")
    func staleReferenceRecovers() async {
        let host = ReferenceHost(issued: "ref-2", openPages: [Page(reset: true, messages: [Self.json("a")], cursor: "c1")])
        let feed = Self.feed(host)
        _ = await feed.bind(to: Self.target("ref-1"))

        guard case .failed(TranscriptReferenceFailure.notLocated) = await feed.read(Self.target("ref-1")) else {
            Issue.record("要回報 notLocated")
            return
        }
        #expect(await feed.read(Self.target("ref-2")) == .caughtUp)
        #expect(Self.ids(feed) == ["a"])
        feed.stopFollowing()
    }

    @Test("換回要定位的目標:不沿用手上的參照,重新定位路徑")
    func locateTargetDropsReference() async throws {
        let host = ReferenceHost(openPages: [
            Page(reset: true, messages: [Self.json("a")], cursor: "c1"), Page(reset: false, messages: [Self.json("b")], cursor: "c2"),
        ])
        let feed = Self.feed(host)
        _ = await feed.bind(to: Self.target("ref-1"))
        _ = await feed.read(Self.target("ref-1"))
        await host.reconnect(issuing: "ref-2")
        try await waitUntil { await MainActor.run { feed.isFollowingForTesting == false } }

        let byPath = TranscriptFeedChannelTests.target()
        _ = await feed.bind(to: byPath)
        #expect(await feed.read(byPath) == .caughtUp)

        #expect(await host.opened.map(\.location) == [.hostReference("ref-1"), .transcript(path: TranscriptFeedChannelTests.path)])
        feed.stopFollowing()
    }

    @Test("離開摘要只在有對話紀錄路徑時提供", arguments: [(String?.none, Int?.some(3)), ("/opaque/looks-like-a-path.jsonl", nil)])
    func awayTurnsNeedAPath(reference: String?, turns: Int?) async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: [Self.agent(reference: reference)]))
        let host = ReferenceHost(base: fake, openPages: [])
        let model = AgentListModel(client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host))
        await model.load()
        let now = Date(timeIntervalSince1970: 1_764_723_723)

        #expect(await model.awayTurns(paneID: Self.paneID, openedAt: now.addingTimeInterval(-3600), now: now) == turns)
        #expect(await host.awayPaths == (turns == nil ? [] : [TranscriptFeedChannelTests.path]))
    }

    @Test("預覽:這次沒讀到的聊天不算讀過,下一次快照再讀")
    func unreadPreviewIsRetried() async {
        let fake = FakeHostConnection()
        let snapshot = HostSnapshot(version: "0.9.5", agents: [Self.agent(reference: "ref-1")])
        await fake.stub(.snapshot, snapshot)
        await fake.stub(.snapshot, snapshot)
        let host = ReferenceHost(base: fake, openPages: [])
        await host.failOnce(Self.paneID)
        let model = AgentListModel(client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host))

        await model.load()
        await model.load()

        #expect(await host.previewKeys == [[Self.paneID], [Self.paneID]])
    }

    @Test("舊版寫的快取(path 是字串)照樣讀得回路徑")
    func decodesCacheWrittenWithPath() throws {
        let written = CachedConversation(
            sessionID: Self.sessionID, messages: [], metadata: TranscriptMetadata(), path: "/t.jsonl", cursor: 0, windowStart: 0)
        let data = try JSONEncoder().encode(written)
        #expect(try JSONDecoder().decode(CachedConversation.self, from: data).path == "/t.jsonl")
        #expect((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["path"] as? String == "/t.jsonl")
    }

    private static func agent(reference: String?) -> Agent {
        Agent(
            paneID: paneID, workspaceID: "", kind: "claude", status: .idle, cwd: "/Users/demo/p",
            session: AgentSessionReference(kind: "id", value: sessionID), conversationReference: reference)
    }

    @Test("釘選與快取的身分是 session:有沒有參照、參照換了都一樣")
    func identityIsTheSession() {
        for reference in [nil, "ref-1", "ref-2"] {
            let agent = Self.agent(reference: reference)
            #expect(agent.sessionID == Self.sessionID)
            #expect(agent.transcriptTarget?.key == .session(Self.sessionID))
        }
    }

    @Test("需要檔案路徑的功能只在讀對話紀錄路徑時提供", arguments: [(String?.none, true), ("ref-1", false)])
    func pathFeaturesNeedAPath(reference: String?, offered: Bool) async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: [Self.agent(reference: reference)]))
        let host = ReferenceHost(base: fake, openPages: [Page(reset: true, messages: [Self.json("a")], cursor: "c1")])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: Self.paneID,
            knownSessionID: Self.sessionID, knownTarget: nil, cache: InMemoryConversationCache(), clock: TestClock().clock)

        await model.poll()
        model.toolOutputs.supported = true

        #expect(!model.items.isEmpty, "兩種位置都讀得到內容")
        let card = SubagentCard(id: "c", callID: "toolu_1", title: "t", agentType: nil, isBackground: false, status: .running)
        let workflow = WorkflowCard(id: "w", callID: "toolu_2", name: "n", runID: "wf_1")
        #expect(model.canOpen(card) == offered)
        #expect((model.subagentModel(for: card) != nil) == offered)
        #expect((model.workflowModel(for: workflow) != nil) == offered)
        #expect(model.canReadFullOutput() == offered)
        #expect((model.toolOutputModel(source: "s") != nil) == offered)
        #expect(model.fileAccessScope.transcriptPaths.isEmpty == !offered)
    }
}
