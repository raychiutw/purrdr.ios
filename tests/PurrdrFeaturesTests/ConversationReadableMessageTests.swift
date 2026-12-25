import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// #473:開啟聊天時「可讀訊息」的定義(使用者訊息、Agent 文字、備註、skill、subagent、shell…都算,只有摺起來的工具步驟不算)、
/// 補讀上限、已完成的聊天不多讀、follow 追加不丟補讀內容、快取尾端沒有可讀訊息就不還原。
@MainActor
@Suite("對話開啟:可讀訊息")
struct ConversationReadableMessageTests {
    typealias W = ConversationWorkingOpenTests

    /// 依 `lines` 回應主機腳本的對話紀錄請求。
    static func answering(_ connection: FakeHostConnection, lines: [String]) async {
        let offsets = ConversationWorkingOpenTests.offsets(of: lines)
        let size = offsets.last ?? 0
        await connection.serveTranscript(.init(
            locate: { _ in TranscriptFile(path: W.path, size: size) },
            window: { _, end, count, maxBytes in
                let last = offsets.lastIndex { $0 <= end } ?? 0
                var first = max(0, last - count)
                while maxBytes > 0, first < last - 1, offsets[last] - offsets[first] > maxBytes { first += 1 }
                return TranscriptChunk(start: offsets[first], end: offsets[last], lines: Array(lines[first..<last]))
            },
            tail: { _, cursor, _, _ in
                guard cursor == TranscriptReader.probeCursor else { throw FakeHostConnectionError.unsupported }
                return TranscriptTailRead(tail: .shrank(size: size), size: size)
            }))
    }

    static func model(_ connection: FakeHostConnection, cache: any ConversationCache = InMemoryConversationCache()) -> ConversationModel {
        ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: W.paneID,
            knownSessionID: W.sessionID, cache: cache, clock: TestClock().clock)
    }

    static func windowRequests(_ connection: FakeHostConnection) async -> Int {
        await connection.transcriptWindowReads.count
    }

    /// 開啟後等到第一輪讀取結束(追蹤已開,開啟時往前補讀舊頁也讀完):run 開始等下一輪輪詢就是結束。
    /// 只等「有內容」不夠:補讀還在途時訊息數會再增加,機器忙時測試量到的是半途的數字。
    static func open(_ model: ConversationModel, _ connection: FakeHostConnection) async throws -> Task<Void, Never> {
        let sleeper = RecordingSleeper()
        let chat = Task { await model.run(sleep: sleeper.sleep) }
        try await waitUntil { await connection.transcriptFollowOpenings.count == 1 }
        try await waitUntil {
            let interval = await MainActor.run { model.pollInterval }
            return await sleeper.requested.contains(interval)
        }
        return chat
    }

    nonisolated static let fixture = Fixtures.transcriptLines()

    @Test("尾端是 skill 卡加一串工具步驟:skill 卡算可讀訊息,不為了找使用者／Agent 文字多讀")
    func skillCardCountsAsReadable() async throws {
        // fixture 第 15–17 行是 Skill 呼叫、結果與載入;前面 15 行有使用者與 Agent 文字,中間接很多工具步驟,最後是 skill。
        let lines = Array(Self.fixture[0..<15]) + (0..<60).flatMap { W.toolPair($0) } + Array(Self.fixture[15...17])
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: lines)
        let model = Self.model(connection)
        let chat = try await Self.open(model, connection)
        defer { chat.cancel() }

        #expect(model.items.contains { if case .skill = $0 { true } else { false } })
        #expect(await Self.windowRequests(connection) == 1, "尾端已有 skill 卡,不該再往前補讀")
    }

    @Test("已完成的聊天(尾端是 Agent 文字):只讀一個視窗,不多讀")
    func finishedChatReadsOneWindow() async throws {
        let lines = Array(Self.fixture[0..<28])
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: lines)
        let model = Self.model(connection)
        let chat = try await Self.open(model, connection)
        defer { chat.cancel() }

        #expect(await Self.windowRequests(connection) == 1)
    }

    @Test("整份紀錄都是工具步驟:補讀有頁數上限,不會無止境下載")
    func backfillIsBounded() async throws {
        let lines = (0..<1_500).flatMap { W.toolPair($0) }
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: lines)
        let model = Self.model(connection)
        let chat = try await Self.open(model, connection)
        defer { chat.cancel() }

        // 開啟一次加最多 1 頁補讀(#656)。
        #expect(await Self.windowRequests(connection) <= 1 + ConversationModel.maximumEmptyWindowPages)
    }

    @Test("#586 補讀好幾頁:時間軸只在補讀完整份重建一次,不是每頁一次")
    func backfillRebuildsTimelineOnce() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: Self.shortToolTail)
        let model = Self.model(connection)
        var updates: [ConversationTimeline.Update] = []
        let attachment = model.attachList()
        attachment.onTimelineUpdate = { updates.append($0) }
        defer { withExtendedLifetime(attachment) {} }
        let chat = try await Self.open(model, connection)
        defer { chat.cancel() }

        #expect(await Self.windowRequests(connection) == 2, "開啟加補讀 1 頁")
        try await waitUntil { await MainActor.run { W.hasReadableMessage(model.items) } }  // 補讀在背景完成
        #expect(W.hasReadableMessage(model.items))
        // 開啟視窗一次、補讀完一次;舊實作每補一頁各整份取代一次。
        #expect(updates.filter { $0.cause == .refreshed }.count <= 2, "實際 \(updates.map(\.cause))")
    }

    @Test("補讀回來的可讀訊息:follow 持續追加工具步驟也不會被丟掉")
    func followAppendsKeepBackfilledMessages() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: W.lines)
        let model = Self.model(connection)
        let chat = try await Self.open(model, connection)
        defer { chat.cancel() }
        try await waitUntil { await MainActor.run { W.hasReadableMessage(model.items) } }  // 補讀在背景完成
        #expect(W.hasReadableMessage(model.items))

        var cursor = W.size
        for index in 300..<306 {
            let added = W.toolPair(index)
            let end = cursor + added.reduce(0) { $0 + $1.utf8.count + 1 }
            try await connection.send(.appended(TranscriptChunk(start: cursor, end: end, lines: added)), toFollow: 0)
            cursor = end
        }
        // 最後一組(index 305)進了快取就是整批追加套用完(每組一個追加,依序)。
        try await waitUntil(waitingFor: "追加的工具步驟套用完") {
            model.cacheSnapshot()?.messages.contains { $0.id.contains("0000000c0131") } == true
        }

        #expect(W.hasReadableMessage(model.items), "追加工具步驟後補讀的訊息不見了")
    }

    @Test("快取尾端沒有可讀訊息:視為沒有可用快取,不還原只有工具步驟的畫面")
    func toolOnlyCacheIsNotRestored() async throws {
        let cache = InMemoryConversationCache()
        let messages = (0..<5).flatMap { W.toolPair($0) }.flatMap(HostSideClaudeTranscript.messages(in:))
        #expect(!messages.isEmpty)
        await cache.save(
            CachedConversation(sessionID: W.sessionID, messages: messages, metadata: TranscriptMetadata(), path: W.path, cursor: 100, windowStart: 0),
            chatKey: W.paneID)
        let model = Self.model(FakeHostConnection(), cache: cache)

        await model.restoreFromCache()

        #expect(model.items.isEmpty)
        #expect(model.phase == .loading)
    }

    @Test("快取有可讀訊息:照常還原")
    func readableCacheIsRestored() async throws {
        let cache = InMemoryConversationCache()
        let messages = Array(Self.fixture[0..<28]).flatMap(HostSideClaudeTranscript.messages(in:))
        await cache.save(
            CachedConversation(sessionID: W.sessionID, messages: messages, metadata: TranscriptMetadata(), path: W.path, cursor: 100, windowStart: 0),
            chatKey: W.paneID)
        let model = Self.model(FakeHostConnection(), cache: cache)

        await model.restoreFromCache()

        try await waitUntil { await MainActor.run { W.hasReadableMessage(model.items) } }  // 補讀在背景完成
        #expect(W.hasReadableMessage(model.items))
    }

    // MARK: - #508:開啟工作中的聊天,尾端大量工具步驟

    /// 開啟視窗(300 行)全是工具步驟,但可讀訊息就在補讀的那 1 頁裡。
    nonisolated static let shortToolTail: [String] = Fixtures.transcriptLines() + (0..<200).flatMap { W.toolPair($0) }
    nonisolated static let longToolTail: [String] = Fixtures.transcriptLines() + (0..<500).flatMap { W.toolPair($0) }

    @Test("#656 可讀訊息在補讀的 1 頁之外:停下來顯示工具步驟,頂端保留載入更早訊息的入口")
    func stopsAfterOnePageWhenStillNothingReadable() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: Self.longToolTail)
        let model = Self.model(connection)
        let chat = try await Self.open(model, connection)
        defer { chat.cancel() }

        #expect(await Self.windowRequests(connection) == 2)
        #expect(!W.hasReadableMessage(model.items))
        #expect(!model.items.isEmpty, "工具步驟仍要顯示")
        #expect(model.older == .available, "頂端要能再載入更早的訊息")
    }

    @Test("#508 尾端幾百行都是工具步驟:補讀往返次數要少(開啟加 1 頁,每次往返都是使用者等待)")
    func backfillNeedsFewRoundTrips() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: Self.shortToolTail)
        let model = Self.model(connection)
        let chat = try await Self.open(model, connection)
        defer { chat.cancel() }

        try await waitUntil { await MainActor.run { W.hasReadableMessage(model.items) } }  // 補讀在背景完成
        #expect(W.hasReadableMessage(model.items))
        let requests = await Self.windowRequests(connection)
        #expect(requests <= 2, "window 請求 \(requests) 次")
    }

    @Test("#508 補讀出的可讀訊息寫進快取:第二次開啟立刻有內容,不必再補讀")
    func backfilledMessagesArePersistedForNextOpen() async throws {
        let cache = InMemoryConversationCache()
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: Self.shortToolTail)
        let first = Self.model(connection, cache: cache)
        let chat = try await Self.open(first, connection)
        chat.cancel()
        try await waitUntil { await MainActor.run { W.hasReadableMessage(first.items) } }  // 補讀在背景完成
        #expect(W.hasReadableMessage(first.items))

        let second = Self.model(FakeHostConnection(), cache: cache)
        await second.restoreFromCache()

        #expect(W.hasReadableMessage(second.items), "第二次開啟快取沒有可讀訊息")
    }

    @Test("#508 開啟補讀不當成往上翻:時間軸原因是整份取代(跟隨最新時維持在底部,不跳位置)")
    func backfillDoesNotReportOlderLoaded() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await Self.answering(connection, lines: Self.shortToolTail)
        let model = Self.model(connection)
        var causes: [ConversationTimeline.Cause] = []
        let attachment = model.attachList()
        attachment.onTimelineUpdate = { causes.append($0.cause) }
        defer { withExtendedLifetime(attachment) {} }
        let chat = try await Self.open(model, connection)
        defer { chat.cancel() }

        try await waitUntil { await MainActor.run { W.hasReadableMessage(model.items) } }  // 補讀在背景完成
        #expect(W.hasReadableMessage(model.items))
        #expect(!causes.contains(.olderLoaded), "causes \(causes)")
    }
}
