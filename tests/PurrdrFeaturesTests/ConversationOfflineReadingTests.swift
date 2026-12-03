import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 離線閱讀與搜尋(#820、ADR-0024):連不上主機時顯示手機上看過的內容(快取)並標示最後更新;搜尋範圍是已載入的訊息。
@MainActor
@Suite("離線閱讀與搜尋", .timeLimit(.minutes(1)))
struct ConversationOfflineReadingTests {
    private static let bridge = ConversationModelTests.bridge

    /// 開過一次聊天(寫入快取),再用同一份快取開一個連不上主機的 model。
    private static func offlineSecondOpen() async throws -> (first: ConversationModelTests.Setup, second: ConversationModelTests.Setup) {
        let cache = InMemoryConversationCache()
        let first = try ConversationModelTests.setup(cache: cache)
        await first.host.bridge.expect(bridge, reply: ConversationModelTests.snapshot())
        await first.model.poll()

        let second = try ConversationModelTests.setup(transcript: nil, cache: cache)
        for _ in 0..<2 { await second.host.bridge.expect(bridge, reply: FakeReply(exitCode: 255)) }
        await second.model.poll()
        return (first, second)
    }

    @Test("看過的內容存進快取時記下時間")
    func cacheRecordsWhenItWasSaved() async throws {
        let cache = InMemoryConversationCache()
        let first = try ConversationModelTests.setup(cache: cache)
        await first.host.bridge.expect(Self.bridge, reply: ConversationModelTests.snapshot())
        await first.model.poll()

        let cached = await cache.load(chatKey: ConversationModelTests.paneID)

        #expect(cached?.updatedAt == first.clock.now)
    }

    @Test("離線:顯示快取的訊息並帶最後更新時間")
    func offlineShowsCachedMessagesWithUpdatedAt() async throws {
        let (first, second) = try await Self.offlineSecondOpen()

        #expect(second.model.isOffline)
        #expect(second.model.items.count == ConversationModelTests.fixtureItemCount)
        #expect(second.model.offlineUpdatedAt == first.clock.now)
    }

    @Test("沒有快取:離線照舊,沒有最後更新時間")
    func offlineWithoutCache() async throws {
        let setup = try ConversationModelTests.setup(transcript: nil)
        for _ in 0..<2 { await setup.host.bridge.expect(Self.bridge, reply: FakeReply(exitCode: 255)) }

        await setup.model.poll()

        #expect(setup.model.isOffline)
        #expect(setup.model.offlineUpdatedAt == nil)
    }

    @Test("離線搜尋:只在已載入(快取)的訊息裡找")
    func searchFindsInLoadedMessagesOffline() async throws {
        let (_, second) = try await Self.offlineSecondOpen()

        second.model.searchQuery = "欄位"

        #expect(!second.model.searchResults.isEmpty)
    }

    @Test("連上後清掉離線時間")
    func reconnectClearsUpdatedAt() async throws {
        let (_, second) = try await Self.offlineSecondOpen()
        await second.host.bridge.expect(Self.bridge, reply: ConversationModelTests.snapshot())
        await second.host.bridge.expect(Self.bridge, reply: ConversationModelTests.noSuggestionScreen)

        await second.model.poll()

        #expect(!second.model.isOffline)
        #expect(second.model.offlineUpdatedAt == nil)
    }
}
