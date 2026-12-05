import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// #510:開啟聊天與追加內容時主執行緒的工作量——尾端全是工具步驟、補讀到 2000 則的情境。
/// 根因是 `Conversation.Builder` 每加一個步驟或配一個結果就複製並重算整串工具串(O(n²)),
/// 加上 `saveCache` 為了找可讀訊息一圈圈重建畫面項目。
@MainActor
@Suite("對話快取:主執行緒耗時")
struct ConversationMainThreadCostTests {
    typealias W = ConversationWorkingOpenTests
    typealias R = ConversationReadableMessageTests

    /// 前面 15 行有可讀訊息,後面接 `pairs` 組工具步驟。
    static func lines(pairs: Int) -> [String] {
        Array(R.fixture[0..<15]) + (0..<pairs).flatMap { W.toolPair($0) }
    }

    /// `W.toolPair(index)` 的工具呼叫 id(游標是主機給的不透明字串,以最後一組工具步驟出現判斷追加都套用了)。
    static func toolCallID(index: Int) -> String { "toolu_work" + String(format: "%04x", index) }

    static func contains(_ snapshot: CachedConversation?, toolCallID id: String) -> Bool {
        snapshot?.messages.contains { message in
            message.parts.contains { if case .toolCall(let callID, _, _, _) = $0 { callID == id } else { false } }
        } ?? false
    }

    /// 記錄寫入次數與最後一次內容的快取。
    actor CountingCache: ConversationCache {
        private(set) var saves = 0
        private(set) var last: CachedConversation?
        func load(chatKey: String) -> CachedConversation? { last }
        func save(_ conversation: CachedConversation, chatKey: String) { saves += 1; last = conversation }
        func remove(chatKey: String) {}
        func removeAll(chatKeyPrefix prefix: String) {}
    }

    /// 開啟聊天後追加 `pairs` 組工具步驟(每組一段),等到都套用;回傳模型與取消用的 task。
    func openAppending(pairs: Int) async throws -> (model: ConversationModel, chat: Task<Void, Never>) {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await R.answering(connection, lines: Self.lines(pairs: 3))
        let model = R.model(connection)
        model.isFollowingLatest = false
        let chat = try await R.open(model, connection)
        var cursor = W.size
        for index in 5_000..<(5_000 + pairs) {
            let added = W.toolPair(index)
            let end = cursor + added.reduce(0) { $0 + $1.utf8.count + 1 }
            await connection.send(.appended(TranscriptChunk(start: cursor, end: end, lines: added)), toFollow: 0)
            cursor = end
        }
        // 不靠固定睡眠:等到追蹤事件都套用(訊息數到齊;游標是主機給的不透明字串)再取快照。
        let lastID = Self.toolCallID(index: 5_000 + pairs - 1)
        try await waitUntil { await Self.contains(model.cacheSnapshot(), toolCallID: lastID) }
        return (model, chat)
    }

    @Test("補讀到 2000 則、很多小段:組快取內容的結果正確")
    func cacheSnapshotWithManySegmentsKeepsReadableMessage() async throws {
        let (model, chat) = try await openAppending(pairs: 700)
        defer { chat.cancel() }
        let messages = try #require(model.cacheSnapshot()).messages
        #expect(messages.count > CachedConversation.maxMessages, "尾端沒有可讀訊息時應多留到可讀訊息")
        #expect(ConversationModel.hasReadableMessage(in: messages))
    }

    /// 守門 #510(每加一個步驟就重算整串,平方成長):不看絕對秒數,看追加組數 ×4 時「追加到套用完成」的耗時比。
    /// 線性約 4 倍;每則追加多做一次整串掃描就是平方,約 16 倍。門檻 8 倍
    /// (現在每則追加合併整份訊息仍是 O(n),常數小,實測比值約 5.3)。
    /// (測試慢的原因曾是假連線每則追加都重讀整份行,#926——與這裡守的產品成本無關。)
    static let ratioLimit = 8.0

    func applyCost(pairs: Int) async throws -> Duration {
        let start = ContinuousClock.now
        let (_, chat) = try await openAppending(pairs: pairs)
        chat.cancel()
        return ContinuousClock.now - start
    }

    @Test("補讀到 2000 則、很多小段:追加套用耗時不隨段數平方成長")
    func applyCostGrowsLinearlyWithSegments() async throws {
        let small = try await min(applyCost(pairs: 250), applyCost(pairs: 250))
        let large = try await applyCost(pairs: 1_000)
        let ratio = large / small
        #expect(ratio < Self.ratioLimit, "追加 ×4 時耗時放大 \(ratio) 倍(線性約 4、平方約 16)")
    }

    @Test("串流追加:節流期間不重複寫快取,離開時補寫最新內容")
    func throttlesCacheWritesWhileStreaming() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await R.answering(connection, lines: W.lines)
        let cache = CountingCache()
        let model = R.model(connection, cache: cache)
        let chat = try await R.open(model, connection)
        let savesAfterOpen = await cache.saves

        var cursor = W.size
        for index in 400..<410 {
            let added = W.toolPair(index)
            let end = cursor + added.reduce(0) { $0 + $1.utf8.count + 1 }
            await connection.send(.appended(TranscriptChunk(start: cursor, end: end, lines: added)), toFollow: 0)
            cursor = end
        }
        // 等到 10 組都套用(訊息數到齊);節流時鐘是固定的 TestClock,所以第一次寫入後的追加一律只標記未寫入。
        let lastID = Self.toolCallID(index: 409)
        try await waitUntil { await Self.contains(model.cacheSnapshot(), toolCallID: lastID) }
        #expect(await cache.saves <= savesAfterOpen + 1, "10 則追加不該各存一次")
        #expect(model.cacheIsDirty)

        chat.cancel()
        await chat.value
        #expect(!model.cacheIsDirty)
        let saved = try #require(await cache.last)
        #expect(Self.contains(saved, toolCallID: lastID), "離開時要補寫最新的內容")
    }

    @Test("從 2000 則的快取還原(列表預載後開啟聊天時在主執行緒同步做):還原結果完整")
    func restoringLargeCacheIsCheap() async throws {
        let lines = Array(R.fixture[0..<15]) + (0..<950).flatMap { W.toolPair($0) }
        let messages = lines.flatMap(HostSideClaudeTranscript.messages(in:))
        #expect(messages.count > 1_800)
        let cache = InMemoryConversationCache()
        await cache.save(
            CachedConversation(
                sessionID: W.sessionID, messages: messages, metadata: TranscriptMetadata(), path: W.path, cursor: 100, windowStart: 0,
                limit: CachedConversation.maxMessagesWithReadable),
            chatKey: W.paneID)
        let model = R.model(FakeHostConnection(), cache: cache)

        // 不斷言牆鐘時間(CI 負載下會偶發超時):O(n²) 回歸由核心的 ConversationLongToolRunTests 以比例測試守門,
        // 這裡只確認還原結果的結構。
        await model.restoreFromCache()

        #expect(!model.items.isEmpty)
        #expect(model.items.count > 1)
    }

    @Test("可讀訊息的線性檢查與畫面項目的結果一致")
    func linearReadableCheckMatchesItems() {
        let cases: [[String]] = [
            Array(R.fixture[0..<28]),
            (0..<5).flatMap { W.toolPair($0) },
            Array(R.fixture[0..<15]) + (0..<5).flatMap { W.toolPair($0) },
            Array(R.fixture[15..<18]),
        ]
        for lines in cases {
            let messages = lines.flatMap(HostSideClaudeTranscript.messages(in:))
            let expected = Conversation.items(from: messages).contains { if case .toolRun = $0 { false } else { true } }
            #expect(ConversationModel.hasReadableMessage(in: messages) == expected)
        }
    }
}
