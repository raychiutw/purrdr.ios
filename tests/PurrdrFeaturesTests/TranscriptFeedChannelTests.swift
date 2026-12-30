import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 對話紀錄來源走聊天通道(ADR-0024、#824):open 快照、update 增量與更正、reset 整份換上、older 往前翻、
/// 重連帶回記憶體游標、游標不進快取;主機太舊時退回逐行讀法。
@MainActor
@Suite("對話紀錄來源:聊天通道")
struct TranscriptFeedChannelTests {
    typealias Page = HostServiceProtocol.ConversationPage

    nonisolated static let sessionID = "00000000-0000-0000-0000-000000000001"
    nonisolated static let path = "/Users/demo/.claude/projects/-Users-demo-Projects-garden-journal/\(sessionID).jsonl"

    nonisolated static func json(_ id: String, _ role: String = "assistant", _ text: String = "text") -> String {
        #"{"id":"\#(id)","role":"\#(role)","parts":[{"type":"text","text":"\#(text)"}]}"#
    }

    static func target() -> TranscriptTarget {
        let dialect = TranscriptDialect.claude
        return TranscriptTarget(
            dialect: dialect, location: dialect.location(kind: "id", value: sessionID, cwd: "/Users/demo/Projects/garden-journal")!,
            key: .session(sessionID))
    }

    /// 腳本化的通道:記下每次 open／older 的參數,更新由測試推送。
    actor ScriptedChannel: ForwardingHostConnection, ConversationChannel {
        nonisolated let base: any HostConnection
        var openPage: Page
        var olderPages: [Page] = []
        var openError: (any Error)?
        private(set) var openedCursors: [String?] = []
        private(set) var olderCursors: [String] = []
        private(set) var closedStreams: [String] = []
        private var continuation: AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.Continuation?

        init(base: any HostConnection, openPage: Page, locatedFile: TranscriptFile? = nil) {
            self.base = base
            self.openPage = openPage
            self.locatedFile = locatedFile
        }

        /// 有值時定位直接回它(不問底下的假連線);沒有就轉給底下。
        var locatedFile: TranscriptFile?
        func setLocatedFile(_ file: TranscriptFile?) { locatedFile = file }
        func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile {
            if let locatedFile { return locatedFile }
            return try await base.locateTranscript(location)
        }

        private var holdsOpens = false
        private var heldOpens: [CheckedContinuation<Void, Never>] = []
        /// 之後的 open 停住,直到 `releaseOpens()`(模擬主機回應慢)。
        func holdOpenCalls() { holdsOpens = true }
        func releaseOpens() {
            holdsOpens = false
            heldOpens.forEach { $0.resume() }
            heldOpens = []
        }

        private var holdsOlder = false
        private var heldOlder: [CheckedContinuation<Void, Never>] = []
        /// 之後的 older 讀取停住,直到 `releaseOlder()`(模擬往上翻的請求在途中)。
        func holdOlderCalls() { holdsOlder = true }
        func releaseOlder() {
            holdsOlder = false
            heldOlder.forEach { $0.resume() }
            heldOlder = []
        }
        var heldOlderCount: Int { heldOlder.count }

        func setOlderPages(_ pages: [Page]) { olderPages = pages }
        func setOpenError(_ error: (any Error)?) { openError = error }
        func setOpenPage(_ page: Page) { openPage = page }

        func push(_ page: Page) {
            continuation?.yield(HostServiceProtocol.ConversationUpdate(streamId: "s", page: page))
        }

        func finishStream() {
            continuation?.finish()
            continuation = nil
        }

        func openConversation(_ location: ConversationLocation, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
            openedCursors.append(cursor)
            if holdsOpens { await withCheckedContinuation { heldOpens.append($0) } }
            if let openError { throw openError }
            let (updates, newContinuation) = AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.makeStream()
            continuation = newContinuation
            return ConversationStream(streamID: "s", page: openPage, ended: nil, updates: updates)
        }

        func closeConversation(streamID: String) async { closedStreams.append(streamID) }

        func readOlderConversation(_ location: ConversationLocation, cursor: String, limit: Int, maxBytes: Int?) async throws -> Page {
            olderCursors.append(cursor)
            if holdsOlder { await withCheckedContinuation { heldOlder.append($0) } }
            return olderPages.isEmpty ? Page(reset: false, messages: []) : olderPages.removeFirst()
        }

        func readConversationPreviews(_ entries: [HostServiceProtocol.TranscriptPreviewEntry]) async throws -> [HostServiceProtocol.ConversationPreview] { [] }
        func readConversationSubagent(
            path: String, callID: String, agentID: String?, knownChecksum: String?
        ) async throws -> HostServiceProtocol.ConversationSubagentResult { throw FakeHostConnectionError.unsupported }
        func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult {
            throw FakeHostConnectionError.unsupported
        }
        func readWorkflowRun(
            sessionFolder: String, runID: String, knownChecksum: String?
        ) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult { throw FakeHostConnectionError.unsupported }
    }

    @MainActor
    final class Recorder {
        var events: [TranscriptFeed.Event] = []
        var deltas: [TranscriptDelta] { events.compactMap { if case .delta(let delta) = $0 { delta } else { nil } } }
    }

    struct Setup {
        let feed: TranscriptFeed
        let channel: ScriptedChannel
        let recorder: Recorder
        let cache: any ConversationStorage
    }

    static func setup(openPage: Page, cache: any ConversationStorage = InMemoryConversationCache()) async -> Setup {
        let fake = FakeHostConnection()
        await fake.serveTranscript(.init(
            locate: { _ in TranscriptFile(path: path, size: 1) },
            window: { _, _, _, _ in throw FakeHostConnectionError.unsupported },
            tail: { _, _, _, _ in throw FakeHostConnectionError.unsupported }))
        let channel = ScriptedChannel(base: fake, openPage: openPage)
        let recorder = Recorder()
        let feed = TranscriptFeed(
            reader: TranscriptReader(connection: channel), cache: cache, chatKey: "w1:p6", knownKey: .session(sessionID),
            clock: TestClock().clock, readLimits: { TranscriptReadLimits(openLines: 40, maxBytes: 0, emptyWindowBackfillPages: 25) },
            pageLines: 200, timings: nil)
        feed.onEvent = { recorder.events.append($0) }
        return Setup(feed: feed, channel: channel, recorder: recorder, cache: cache)
    }

    static func opened(_ setup: Setup) async -> TranscriptFeed.ReadResult {
        let target = target()
        _ = await setup.feed.bind(to: target)
        return await setup.feed.read(target)
    }

    @Test("開啟:快照整份換上,metadata 與進度取自頁面,不讀逐行視窗")
    func openHandsOverSnapshotFromPage() async throws {
        let page = Page(
            reset: true, messages: [Self.json("a", "user", "hi"), Self.json("b", "assistant", "yo")], cursor: "c1", olderCursor: "o1",
            metadata: .init(model: "claude-opus-4-7", effort: "high"),
            progress: .init(context: .init(tokens: 50_000, limit: 200_000), permissionMode: "plan", observedPermissionModes: ["normal", "plan"]))
        let setup = await Self.setup(openPage: page)

        let result = await Self.opened(setup)

        #expect(result == .caughtUp)
        let delta = try #require(setup.recorder.deltas.first)
        guard case .rebuild(let messages) = delta.timeline else { Issue.record("要整份換上"); return }
        #expect(messages.map(\.id) == ["a", "b"])
        #expect(delta.older == .available)
        #expect(delta.metadata.model == "claude-opus-4-7")
        #expect(delta.metadata.permissionMode == "plan")
        #expect(delta.progress.contextPercent == 25)
        #expect(await setup.channel.openedCursors == [nil])
        setup.feed.stopFollowing()
    }

    @Test("清除離線內容之前開始的讀取,讀完不存回;清除之後開新快照照常存(#1724)", arguments: [true, false])
    func readStartedBeforeEraseIsNotSaved(eraseWhileReading: Bool) async throws {
        let cache = MemoryFrontedConversationCache(base: InMemoryConversationCache())
        let channel = ScriptedChannel(
            base: FakeHostConnection(), openPage: Page(reset: true, messages: [Self.json("a", "user", "hi"), Self.json("b")], cursor: "c1"),
            locatedFile: TranscriptFile(path: Self.path, size: 1))
        let feed = TranscriptFeed(
            reader: TranscriptReader(connection: channel), cache: cache, chatKey: "w1:p6", knownKey: .session(Self.sessionID),
            clock: TestClock().clock, readLimits: { TranscriptReadLimits(openLines: 40, maxBytes: 0, emptyWindowBackfillPages: 25) },
            pageLines: 200, timings: nil)
        let target = Self.target()
        _ = await feed.bind(to: target)
        if eraseWhileReading {
            await channel.holdOpenCalls()
            let reading = Task { await feed.read(target) }
            #expect(await pollUntil { await channel.openedCursors.count == 1 })
            _ = await cache.eraseAll()
            await channel.releaseOpens()
            _ = await reading.value
        } else {
            _ = await feed.read(target)
            _ = await cache.eraseAll()
            await feed.saveCache()
        }

        #expect(await cache.load(chatKey: "w1:p6") == nil)

        // 清除之後重新開始的讀取照常存。
        let after = TranscriptFeed(
            reader: TranscriptReader(connection: channel), cache: cache, chatKey: "w1:p6", knownKey: .session(Self.sessionID),
            clock: TestClock().clock, readLimits: { TranscriptReadLimits(openLines: 40, maxBytes: 0, emptyWindowBackfillPages: 25) },
            pageLines: 200, timings: nil)
        _ = await after.bind(to: target)
        _ = await after.read(target)
        #expect(await cache.load(chatKey: "w1:p6") != nil)
        feed.stopFollowing()
        after.stopFollowing()
    }

    @Test("開著聊天清除離線內容:之後收到的新訊息照常存,清除前讀到的不存回")
    func messagesReceivedAfterEraseAreSaved() async throws {
        let setup = await Self.setup(
            openPage: Page(reset: true, messages: [Self.json("a", "user", "hi"), Self.json("b")], cursor: "c1"),
            cache: MemoryFrontedConversationCache(base: InMemoryConversationCache()))
        _ = await Self.opened(setup)
        _ = await setup.cache.eraseAll()

        await setup.channel.push(Page(reset: false, messages: [Self.json("c")], cursor: "c2"))
        try await waitUntil { await MainActor.run { setup.feed.messages.count == 3 } }
        await setup.feed.saveCache()

        let saved = await setup.cache.load(chatKey: "w1:p6")
        #expect(saved?.messages.map(\.id) == ["c"])
        setup.feed.stopFollowing()
    }

    @Test("增量:新訊息接在後面;同 id 的更正以整份原地更新交出")
    func updatesAppendAndCorrect() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: [Self.json("a", "assistant", "streaming")], cursor: "c1"))
        _ = await Self.opened(setup)

        await setup.channel.push(Page(reset: false, messages: [Self.json("b", "assistant", "next")], cursor: "c2"))
        try await waitUntil { await MainActor.run { setup.feed.messages.count == 2 } }
        guard case .append(let added, let dropped)? = setup.recorder.deltas.last?.timeline else { Issue.record("要新增"); return }
        #expect(added.map(\.id) == ["b"])
        #expect(dropped == nil)

        await setup.channel.push(Page(reset: false, messages: [Self.json("b", "assistant", "next, corrected")], cursor: "c3"))
        try await waitUntil { await MainActor.run { if case .replace? = setup.recorder.deltas.last?.timeline { true } else { false } } }
        #expect(setup.feed.messages.count == 2)
        guard case .replace(let all)? = setup.recorder.deltas.last?.timeline else { Issue.record("要原地更正"); return }
        #expect(all.map(\.id) == ["a", "b"])
        setup.feed.stopFollowing()
    }

    @Test("reset:整份換上,串流之後的增量不重複")
    func resetReplacesEverythingWithoutDuplicates() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: [Self.json("a"), Self.json("b")], cursor: "c1"))
        _ = await Self.opened(setup)

        await setup.channel.push(Page(reset: true, messages: [Self.json("b"), Self.json("c")], cursor: "c9", olderCursor: "o9"))
        try await waitUntil { await MainActor.run { setup.feed.messages.map(\.id) == ["b", "c"] } }
        guard case .rebuild? = setup.recorder.deltas.last?.timeline else { Issue.record("reset 要整份換上"); return }
        #expect(setup.recorder.deltas.last?.older == .available)

        await setup.channel.push(Page(reset: false, messages: [Self.json("c"), Self.json("d")], cursor: "c10"))
        try await waitUntil { await MainActor.run { setup.feed.messages.count == 3 } }
        #expect(setup.feed.messages.map(\.id) == ["b", "c", "d"])
        setup.feed.stopFollowing()
    }

    @Test("rewind(主機 0.58.0 起也送 reset):往上翻過的舊頁也一起換掉,舊分支一則都不留")
    func rewindResetDropsScrolledBackOldBranch() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: [Self.json("old-2")], cursor: "c1", olderCursor: "o1"))
        await setup.channel.setOlderPages([Page(reset: false, messages: [Self.json("old-1")])])
        _ = await Self.opened(setup)
        await setup.feed.loadOlder()
        #expect(setup.feed.messages.map(\.id) == ["old-1", "old-2"])

        // 使用者在電腦上 rewind 到較早的訊息重來:主機送目前分支的快照(reset)。
        await setup.channel.push(Page(reset: true, messages: [Self.json("first"), Self.json("new-2")], cursor: "c9"))
        try await waitUntil { await MainActor.run { setup.feed.messages.map(\.id) == ["first", "new-2"] } }
        guard case .rebuild? = setup.recorder.deltas.last?.timeline else { Issue.record("rewind 的 reset 要整份換上"); return }
        #expect(setup.feed.older == .reachedStart)
        setup.feed.stopFollowing()
    }

    @Test("往上翻在途中遇到 rewind 的 reset:舊分支的那一頁回來時丟掉,不接回新分支前面")
    func inFlightOlderPageIsDroppedAfterReset() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: [Self.json("old-2")], cursor: "c1", olderCursor: "o1"))
        await setup.channel.setOlderPages([Page(reset: false, messages: [Self.json("old-1")])])
        _ = await Self.opened(setup)
        await setup.channel.holdOlderCalls()

        let loading = Task { await setup.feed.loadOlder() }
        try await waitUntil { await setup.channel.heldOlderCount == 1 }
        // 往上翻還沒回來時,主機送 rewind 後的新分支快照(reset)。
        await setup.channel.push(Page(reset: true, messages: [Self.json("first"), Self.json("new-2")], cursor: "c9"))
        try await waitUntil { await MainActor.run { setup.feed.messages.map(\.id) == ["first", "new-2"] } }
        await setup.channel.releaseOlder()
        await loading.value

        #expect(setup.feed.messages.map(\.id) == ["first", "new-2"])
        #expect(setup.feed.older == .reachedStart)
        setup.feed.stopFollowing()
    }

    @Test("往上翻:用 older_cursor 往前接,沒有游標就到頂停止")
    func loadOlderUsesOlderCursorUntilTop() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: [Self.json("c")], cursor: "c1", olderCursor: "o1"))
        await setup.channel.setOlderPages([
            Page(reset: false, messages: [Self.json("b")], olderCursor: "o2"),
            Page(reset: false, messages: [Self.json("a")]),
        ])
        _ = await Self.opened(setup)

        await setup.feed.loadOlder()
        #expect(setup.feed.messages.map(\.id) == ["b", "c"])
        #expect(setup.feed.older == .available)

        await setup.feed.loadOlder()
        #expect(setup.feed.messages.map(\.id) == ["a", "b", "c"])
        #expect(setup.feed.older == .reachedStart)

        await setup.feed.loadOlder()
        #expect(await setup.channel.olderCursors == ["o1", "o2"])
        setup.feed.stopFollowing()
    }

    @Test("重連:串流結束後的下一次讀取帶回記憶體裡最新的游標")
    func reconnectCarriesCursor() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: [Self.json("a")], cursor: "c1"))
        let target = Self.target()
        _ = await Self.opened(setup)
        await setup.channel.push(Page(reset: false, messages: [Self.json("b")], cursor: "c2"))
        try await waitUntil { await MainActor.run { setup.feed.messages.count == 2 } }

        await setup.channel.finishStream()
        await setup.channel.setOpenPage(Page(reset: false, messages: [Self.json("c")], cursor: "c3"))
        // 串流結束要等追蹤放掉才會重新開啟:每次輪詢讀一次,直到真的重開。
        try await waitUntil {
            _ = await setup.feed.read(target)
            return await setup.channel.openedCursors.count == 2
        }

        #expect(await setup.channel.openedCursors == [nil, "c2"])
        #expect(setup.feed.messages.map(\.id) == ["a", "b", "c"])
        setup.feed.stopFollowing()
    }

    @Test("快取:游標不寫進快取檔,從快取還原後要等開啟快照才能往上翻")
    func cursorsNeverReachTheCache() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: [Self.json("a", "user", "hi")], cursor: "secret-cursor", olderCursor: "o1"))
        _ = await Self.opened(setup)

        let snapshot = try #require(setup.feed.cacheSnapshot())
        #expect(snapshot.cursor == 0)
        let encoded = try String(decoding: JSONEncoder().encode(snapshot), as: UTF8.self)
        #expect(!encoded.contains("secret-cursor"))
        #expect(!encoded.contains("o1"))
        setup.feed.stopFollowing()

        let restored = await Self.setup(openPage: Page(reset: true, messages: [], cursor: "c"))
        await restored.cache.save(snapshot, chatKey: "w1:p6")
        #expect(await restored.feed.restoreFromCache())
        #expect(restored.feed.older == .reachedStart)
    }

    @Test("離開或換成另一個 session:請主機關掉這個聊天開的串流(只關 conversation.open 開的)")
    func unbindClosesTheStream() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: [Self.json("a")], cursor: "c1"))
        _ = await Self.opened(setup)

        setup.feed.unbind(keepingDisplay: false)

        try await waitUntil { await setup.channel.closedStreams == ["s"] }
    }

    @Test("開啟快照沒有可讀訊息但前面還有:一頁一頁往前補讀到有可讀訊息為止")
    func backfillsUntilReadableMessage() async throws {
        let toolOnly = #"{"id":"t","role":"assistant","parts":[{"type":"toolCall","id":"x","name":"Bash","input":"ls"}]}"#
        let setup = await Self.setup(openPage: Page(reset: true, messages: [toolOnly], cursor: "c1", olderCursor: "o1"))
        await setup.channel.setOlderPages([Page(reset: false, messages: [Self.json("u", "user", "hi")])])

        let result = await Self.opened(setup)

        #expect(result == .caughtUp)
        #expect(setup.feed.messages.map(\.id) == ["u", "t"])
        #expect(await setup.channel.olderCursors == ["o1"])
        setup.feed.stopFollowing()
    }

    @Test("主機太舊(沒有聊天通道能力):讀取失敗並要求更新主機服務,不退回逐行讀法")
    func oldHostRequiresHostServiceUpdate() async throws {
        let setup = await Self.setup(openPage: Page(reset: true, messages: []))
        let updateRequired = HostServiceError.hostServiceUpdateRequired(.conversationChannel, installedVersion: "0.19.0")
        await setup.channel.setOpenError(updateRequired)

        let result = await Self.opened(setup)

        guard case .failed(let error) = result else { Issue.record("要失敗,不退回逐行讀法"); return }
        #expect(error as? HostServiceError == updateRequired)
        #expect(await setup.channel.openedCursors == [nil])
    }

    @Test("連線沒有聊天通道:讀取失敗並要求更新主機服務")
    func connectionWithoutChannelRequiresHostServiceUpdate() async throws {
        let feed = TranscriptFeed(
            reader: TranscriptReader(connection: FailingHostConnection(error: TranscriptReadError.absent)), cache: InMemoryConversationCache(),
            chatKey: "w1:p6",
            knownKey: .session(Self.sessionID), clock: TestClock().clock, pageLines: 200, timings: nil)
        let target = Self.target()
        _ = await feed.bind(to: target)

        let result = await feed.read(target)

        guard case .failed(let error) = result else { Issue.record("要失敗"); return }
        #expect(error as? HostServiceError == .hostServiceUpdateRequired(.conversationChannel, installedVersion: nil))
    }
}
