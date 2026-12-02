import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 事件日誌(host#123):`HTTPSHostConnection` 以 `journal.read` 實作 `JournalReading`,並交出對話副本同步器。
@Suite("HTTPS 主機事件日誌")
struct HTTPSJournalTests {
    private static func reply(host: String = "H1", journal: String = "J1", reset: Bool = false, events: [(Int, String)], more: Bool = false) -> String {
        let items = events.map { seq, id in
            let message = "{\\\"id\\\":\\\"\(id)\\\",\\\"role\\\":\\\"assistant\\\",\\\"isSidechain\\\":false,\\\"parts\\\":[]}"
            return "{\"seq\":\(seq),\"kind\":\"message\",\"message\":\"\(message)\"}"
        }
        let lastSeq = events.last?.0 ?? 0
        return "{\"type\":\"journal.read.result\",\"host_id\":\"\(host)\",\"journal_id\":\"\(journal)\",\"reset\":\(reset),"
            + "\"events\":[\(items.joined(separator: ","))],\"last_seq\":\(lastSeq),\"more\":\(more)}"
    }

    private static func start(_ replies: [String], hostID: String? = "H1") async throws -> FakeHostService {
        var settings = FakeHostService.Settings(deviceReplies: ["journal.read": replies], hostServiceVersion: "0.19.0")
        settings.hostID = hostID
        return try await FakeHostService.start(settings)
    }

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    private static func temporaryStore() -> FileConversationReplicaStore {
        FileConversationReplicaStore(root: FileManager.default.temporaryDirectory.appending(path: "journal-\(UUID().uuidString)", directoryHint: .isDirectory))
    }

    @Test("journal.read 帶路徑與位置,回傳事件")
    func readSendsPositionAndDecodes() async throws {
        let service = try await Self.start([Self.reply(events: [(42, "a")])])
        defer { Task { await service.stop() } }
        let position = HostServiceProtocol.JournalPosition(hostId: "H1", journalId: "J1", seq: 41)

        let result = try await Self.connection(service).readJournal(path: "/t.jsonl", position: position)

        #expect(result.events.map(\.seq) == [42])
        let sent = try #require(service.messages(ofType: "journal.read").first)
        #expect(sent["path"] as? String == "/t.jsonl")
        let sentPosition = try #require(sent["position"] as? [String: Any])
        #expect(sentPosition["host_id"] as? String == "H1")
        #expect(sentPosition["journal_id"] as? String == "J1")
        #expect(sentPosition["seq"] as? Int == 41)
    }

    @Test("不帶位置時不送 position")
    func readWithoutPositionOmitsIt() async throws {
        let service = try await Self.start([Self.reply(events: [(1, "a")])])
        defer { Task { await service.stop() } }

        _ = try await Self.connection(service).readJournal(path: "/t.jsonl", position: nil)

        let sent = try #require(service.messages(ofType: "journal.read").first)
        #expect(sent["position"] == nil)
    }

    @Test("副本同步器:斷線回來第二次帶上次的位置,只補差異")
    func replicaSyncResumesFromStoredPosition() async throws {
        let service = try await Self.start([Self.reply(events: [(1, "a"), (2, "b")]), Self.reply(events: [(3, "c")])])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)
        let store = Self.temporaryStore()

        let first = try #require(try await connection.replicaSync(store: store, scope: "host-a"))
        _ = try await first.sync(path: "/t.jsonl", chatKey: "c1")
        let second = try #require(try await connection.replicaSync(store: store, scope: "host-a"))
        let replica = try await second.sync(path: "/t.jsonl", chatKey: "c1")

        let sent = service.messages(ofType: "journal.read")
        #expect(sent.count == 2)
        #expect(sent[0]["position"] == nil)
        #expect((sent[1]["position"] as? [String: Any])?["seq"] as? Int == 2)
        #expect(replica.entries.map(\.id) == ["a", "b", "c"])
    }

    @Test("主機服務沒回報主機 ID:沒有副本同步器")
    func noHostIdMeansNoReplicaSync() async throws {
        let service = try await Self.start([], hostID: nil)
        defer { Task { await service.stop() } }

        let sync = try await Self.connection(service).replicaSync(store: Self.temporaryStore(), scope: "host-a")

        #expect(sync == nil)
    }

    @Test("日誌已關閉:讀取丟錯,不當成空對話")
    func disabledJournalThrows() async throws {
        let service = try await Self.start([#"{"type":"error","code":"journal_disabled","message":"off"}"#])
        defer { Task { await service.stop() } }

        await #expect(throws: (any Error).self) {
            try await Self.connection(service).readJournal(path: "/t.jsonl", position: nil)
        }
    }
}
