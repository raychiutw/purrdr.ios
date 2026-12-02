import Foundation
import PurrdrCore
import Testing

private typealias Journal = HostServiceProtocol

private func messageJSON(_ id: String, role: String = "assistant", text: String) -> String {
    let quoted = String(decoding: (try? JSONEncoder().encode(text)) ?? Data(), as: UTF8.self)
    return "{\"id\":\"\(id)\",\"role\":\"\(role)\",\"isSidechain\":false,\"parts\":[{\"type\":\"text\",\"text\":\(quoted)}]}"
}

private func readResult(_ events: [Journal.JournalEvent], lastSeq: Int) -> Journal.JournalReadResult {
    Journal.JournalReadResult(requestId: "r", hostId: "H1", journalId: "J1", reset: false, events: events, lastSeq: lastSeq, more: false)
}

private struct StubReader: JournalReading {
    var result: Journal.JournalReadResult
    func readJournal(path: String, position: Journal.JournalPosition?) async throws -> Journal.JournalReadResult { result }
}

private func text(_ id: String, _ body: String, role: TranscriptMessage.Role = .assistant) -> TranscriptMessage {
    TranscriptMessage(id: id, role: role, date: nil, parts: [.text(body)])
}

@Suite("離線閱讀與搜尋", .timeLimit(.minutes(1)))
struct ConversationOfflineTests {
    private static let syncedAt = Date(timeIntervalSince1970: 1_000_000)

    private func seed(_ store: InMemoryConversationReplicaStore, messages: [(String, String)], at date: Date? = syncedAt) {
        let entries = messages.enumerated().map { index, pair in
            ConversationReplica.Entry(id: pair.0, seq: index + 1, message: messageJSON(pair.0, text: pair.1))
        }
        store.save(ConversationReplica(hostId: "H1", journalId: "J1", lastSeq: messages.count, entries: entries, updatedAt: date), scope: "host-a", chatKey: "p1")
    }

    @Test("同步成功就記下最後更新時間並存起來")
    func syncStampsUpdatedAt() async throws {
        let store = InMemoryConversationReplicaStore()
        let events = [Journal.JournalEvent(seq: 1, kind: .message, message: messageJSON("m1", text: "你好"))]
        let sync = ConversationReplicaSync(
            reader: StubReader(result: readResult(events, lastSeq: 1)), store: store, scope: "host-a", hostId: "H1", now: { Self.syncedAt })

        let replica = try await sync.sync(path: "/t", chatKey: "p1")

        #expect(replica.updatedAt == Self.syncedAt)
        #expect(store.load(scope: "host-a", chatKey: "p1")?.updatedAt == Self.syncedAt)
    }

    @Test("之後沒有新事件的同步也更新時間")
    func emptySyncAdvancesUpdatedAt() async throws {
        let store = InMemoryConversationReplicaStore()
        seed(store, messages: [("m1", "你好")], at: Self.syncedAt)
        let later = Self.syncedAt.addingTimeInterval(600)
        let sync = ConversationReplicaSync(
            reader: StubReader(result: readResult([], lastSeq: 1)), store: store, scope: "host-a", hostId: "H1", now: { later })

        let replica = try await sync.sync(path: "/t", chatKey: "p1")

        #expect(replica.updatedAt == later)
        #expect(replica.entries.count == 1)
    }

    @Test("離線:從副本讀出訊息與最後更新時間")
    func readsMessagesAndUpdatedAt() throws {
        let store = InMemoryConversationReplicaStore()
        seed(store, messages: [("m1", "第一則"), ("m2", "第二則")])

        let offline = try #require(OfflineConversation.read(store: store, scope: "host-a", chatKey: "p1"))

        #expect(offline.messages.map(\.id) == ["m1", "m2"])
        #expect(offline.updatedAt == Self.syncedAt)
    }

    @Test("沒有副本、或別台主機的副本:讀不到")
    func missingReplicaIsNil() {
        let store = InMemoryConversationReplicaStore()
        seed(store, messages: [("m1", "第一則")])

        #expect(OfflineConversation.read(store: store, scope: "host-a", chatKey: "other") == nil)
        #expect(OfflineConversation.read(store: store, scope: "host-b", chatKey: "p1") == nil)
    }

    @Test("舊副本沒有更新時間:仍讀得到訊息,時間是 nil")
    func replicaWithoutTimestamp() throws {
        let store = InMemoryConversationReplicaStore()
        seed(store, messages: [("m1", "第一則")], at: nil)

        let offline = try #require(OfflineConversation.read(store: store, scope: "host-a", chatKey: "p1"))

        #expect(offline.messages.count == 1)
        #expect(offline.updatedAt == nil)
    }

    @Test("長對話只留最後 limit 則")
    func limitKeepsNewest() throws {
        let store = InMemoryConversationReplicaStore()
        seed(store, messages: [("a", "A"), ("b", "B"), ("c", "C")])

        let offline = try #require(OfflineConversation.read(store: store, scope: "host-a", chatKey: "p1", limit: 2))

        #expect(offline.messages.map(\.id) == ["b", "c"])
    }

    @Test("搜尋:不分大小寫、依對話順序,附前後文片段")
    func searchFindsCaseInsensitively() throws {
        let messages = [text("a", "Fixed the Login bug"), text("b", "unrelated"), text("c", "login again?", role: .user)]

        let matches = ConversationSearch.matches(query: "LOGIN", in: messages)

        #expect(matches.map(\.messageID) == ["a", "c"])
        try #require(matches.count == 2)
        #expect(matches[1].role == .user)
        #expect(matches[0].snippet.contains("Login"))
    }

    @Test("搜尋:空白查詢沒有結果;沒有命中沒有結果")
    func searchEmptyAndMiss() {
        let messages = [text("a", "hello")]

        #expect(ConversationSearch.matches(query: "   ", in: messages).isEmpty)
        #expect(ConversationSearch.matches(query: "", in: messages).isEmpty)
        #expect(ConversationSearch.matches(query: "zzz", in: messages).isEmpty)
    }

    @Test("搜尋:一則訊息多處命中只算一筆;長訊息的片段有長度上限並含命中處")
    func searchSnippetIsBounded() throws {
        let long = String(repeating: "前文 ", count: 100) + "needle" + String(repeating: " 後文", count: 100) + " needle"

        let matches = ConversationSearch.matches(query: "needle", in: [text("a", long)])

        let only = try #require(matches.first)
        #expect(matches.count == 1)
        #expect(only.snippet.contains("needle"))
        #expect(only.snippet.count <= 120)
    }

    @Test("搜尋:也找得到系統註記,不找工具呼叫的內部欄位")
    func searchCoversNotesNotToolInternals() {
        let note = TranscriptMessage(id: "n", role: .system, date: nil, parts: [.note("compacted context")])
        let tool = TranscriptMessage(id: "t", role: .assistant, date: nil, parts: [.toolCall(id: "x", name: "Bash", input: "compacted", path: nil)])

        #expect(ConversationSearch.matches(query: "compacted", in: [note, tool]).map(\.messageID) == ["n"])
    }
}
