import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 離線閱讀與搜尋(#781):連不上主機時以手機上的對話副本當內容、標示最後更新;搜尋範圍是已載入的訊息。
@MainActor
@Suite("離線閱讀與搜尋", .timeLimit(.minutes(1)))
struct ConversationOfflineReadingTests {
    private nonisolated static let syncedAt = Date(timeIntervalSince1970: 1_700_000_000)

    private static func offline(_ messages: [(String, String)]) -> @Sendable () -> OfflineConversation? {
        let rows = messages.map { TranscriptMessage(id: $0.0, role: .assistant, date: nil, parts: [.text($0.1)]) }
        return { OfflineConversation(messages: rows, updatedAt: syncedAt) }
    }

    private static func offlineSetup(_ messages: [(String, String)]) throws -> ConversationModelTests.Setup {
        let links = ConversationModel.HostLinks(offlineConversation: offline(messages))
        return try ConversationModelTests.setup(transcript: nil, links: links)
    }

    private static func pollOffline(_ setup: ConversationModelTests.Setup) async {
        for _ in 0..<2 {
            await setup.host.bridge.expect(ConversationModelTests.bridge, reply: FakeReply(exitCode: 255))
        }
        await setup.model.poll()
    }

    @Test("離線且沒有快取:顯示副本的訊息,並帶最後更新時間")
    func offlineShowsReplicaMessages() async throws {
        let setup = try Self.offlineSetup([("m1", "第一則"), ("m2", "第二則")])

        await Self.pollOffline(setup)

        #expect(setup.model.isOffline)
        #expect(setup.model.items.count == 2)
        #expect(setup.model.offlineUpdatedAt == Self.syncedAt)
    }

    @Test("沒有副本:離線照舊,沒有最後更新時間")
    func offlineWithoutReplica() async throws {
        let setup = try ConversationModelTests.setup(transcript: nil)

        await Self.pollOffline(setup)

        #expect(setup.model.isOffline)
        #expect(setup.model.offlineUpdatedAt == nil)
    }

    @Test("離線搜尋:在副本的訊息裡找,不分大小寫")
    func searchFindsInOfflineReplica() async throws {
        let setup = try Self.offlineSetup([("m1", "Fixed the Login bug"), ("m2", "other")])
        await Self.pollOffline(setup)

        setup.model.searchQuery = "login"

        #expect(setup.model.searchResults.map(\.messageID) == ["m1"])
    }

    @Test("點搜尋命中:清掉搜尋、要求捲到那一列並標示;找不到的訊息不動")
    func revealRequestsScrollAndHighlight() async throws {
        let setup = try Self.offlineSetup([("m1", "Fixed the Login bug"), ("m2", "other")])
        await Self.pollOffline(setup)
        setup.model.searchQuery = "login"

        setup.model.reveal(messageID: "m1")

        #expect(setup.model.searchQuery.isEmpty)
        let request = try #require(setup.model.revealRequest)
        #expect(setup.model.highlightedRowID == request.rowID)
        #expect(setup.model.items.contains { $0.id.hasPrefix("m1") })

        setup.model.reveal(messageID: "nope")
        #expect(setup.model.revealRequest == request)
    }

    @Test("連上後清掉離線時間")
    func reconnectClearsUpdatedAt() async throws {
        let setup = try Self.offlineSetup([("m1", "第一則")])
        await Self.pollOffline(setup)
        await setup.host.bridge.expect(ConversationModelTests.bridge, reply: ConversationModelTests.snapshot())
        await setup.host.bridge.expect(ConversationModelTests.bridge, reply: ConversationModelTests.noSuggestionScreen)

        await setup.model.poll()

        #expect(!setup.model.isOffline)
        #expect(setup.model.offlineUpdatedAt == nil)
    }
}
