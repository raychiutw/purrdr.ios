import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 事件日誌(host#123):`HTTPSHostConnection` 以 `journal.read` 實作 `JournalReading`,並交出對話副本同步器。以腳本化的內存連線驗證。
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

    private static func start(_ replies: [String], hostID: String? = "H1") -> (connection: HTTPSHostConnection, socket: JournalSocket) {
        let socket = JournalSocket(replies: replies, hostID: hostID)
        return (HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" }), socket)
    }

    private static func temporaryStore() -> FileConversationReplicaStore {
        FileConversationReplicaStore(root: FileManager.default.temporaryDirectory.appending(path: "journal-\(UUID().uuidString)", directoryHint: .isDirectory))
    }

    @Test("journal.read 帶路徑與位置,回傳事件")
    func readSendsPositionAndDecodes() async throws {
        let (connection, socket) = Self.start([Self.reply(events: [(42, "a")])])
        let position = HostServiceProtocol.JournalPosition(hostId: "H1", journalId: "J1", seq: 41)

        let result = try await connection.readJournal(path: "/t.jsonl", position: position)

        #expect(result.events.map(\.seq) == [42])
        let sent = try #require(socket.messages(ofType: "journal.read").first)
        #expect(sent["path"] as? String == "/t.jsonl")
        let sentPosition = try #require(sent["position"] as? [String: Any])
        #expect(sentPosition["host_id"] as? String == "H1")
        #expect(sentPosition["journal_id"] as? String == "J1")
        #expect(sentPosition["seq"] as? Int == 41)
    }

    @Test("不帶位置時不送 position")
    func readWithoutPositionOmitsIt() async throws {
        let (connection, socket) = Self.start([Self.reply(events: [(1, "a")])])

        _ = try await connection.readJournal(path: "/t.jsonl", position: nil)

        let sent = try #require(socket.messages(ofType: "journal.read").first)
        #expect(sent["position"] == nil)
    }

    @Test("副本同步器:斷線回來第二次帶上次的位置,只補差異")
    func replicaSyncResumesFromStoredPosition() async throws {
        let (connection, socket) = Self.start([Self.reply(events: [(1, "a"), (2, "b")]), Self.reply(events: [(3, "c")])])
        let store = Self.temporaryStore()

        let first = try #require(try await connection.replicaSync(store: store, scope: "host-a"))
        _ = try await first.sync(path: "/t.jsonl", chatKey: "c1")
        let second = try #require(try await connection.replicaSync(store: store, scope: "host-a"))
        let replica = try await second.sync(path: "/t.jsonl", chatKey: "c1")

        let sent = socket.messages(ofType: "journal.read")
        #expect(sent.count == 2)
        #expect(sent[0]["position"] == nil)
        #expect((sent[1]["position"] as? [String: Any])?["seq"] as? Int == 2)
        #expect(replica.entries.map(\.id) == ["a", "b", "c"])
    }

    @Test("主機服務沒回報主機 ID:沒有副本同步器")
    func noHostIdMeansNoReplicaSync() async throws {
        let (connection, _) = Self.start([], hostID: nil)

        let sync = try await connection.replicaSync(store: Self.temporaryStore(), scope: "host-a")

        #expect(sync == nil)
    }

    @Test("回了別種訊息:丟 unexpectedResponse,不當成空的日誌")
    func wrongReplyTypeThrows() async throws {
        let (connection, _) = Self.start([#"{"type":"queue.list.result","queues":[]}"#])

        await #expect(throws: HostServiceError.unexpectedResponse) {
            try await connection.readJournal(path: "/t.jsonl", position: nil)
        }
    }

    @Test("日誌已關閉:讀取丟錯,不當成空對話")
    func disabledJournalThrows() async throws {
        let (connection, _) = Self.start([#"{"type":"error","code":"journal_disabled","message":"off"}"#])

        await #expect(throws: (any Error).self) {
            try await connection.readJournal(path: "/t.jsonl", position: nil)
        }
    }
}

/// 照協定回應的內存主機服務:`hello` 回 welcome(可帶 host_id),`journal.read` 依序回 `replies`。
private final class JournalSocket: HostServiceTransport, WebSocketSession {
    private let hostID: String?
    private let pending: Mutex<[String]>
    private let recorded = Mutex<[String]>([])
    private let mailbox = JournalMailbox()

    init(replies: [String], hostID: String?) {
        self.hostID = hostID
        pending = Mutex(replies)
    }

    func messages(ofType type: String) -> [[String: Any]] {
        recorded.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .filter { $0["type"] as? String == type }
    }

    func open(bearerToken: String) async throws -> any WebSocketSession { self }

    func send(_ text: String) async throws {
        recorded.withLock { $0.append(text) }
        let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        guard let type = message["type"] as? String, let requestID = message["request_id"] as? String else { return }
        var reply: [String: Any]
        switch type {
        case "hello":
            reply = [
                "type": "welcome", "protocol_version": HostServiceProtocol.version, "host_service_version": "0.19.0",
                "herdr": ["version": "0.9.5", "protocol": 22, "capabilities": [String]()] as [String: Any], "read_only": false,
            ]
            if let hostID { reply["host_id"] = hostID }
        case "journal.read":
            guard let scripted = pending.withLock({ $0.isEmpty ? nil : $0.removeFirst() }),
                  let object = try JSONSerialization.jsonObject(with: Data(scripted.utf8)) as? [String: Any] else { return }
            reply = object
        default:
            return
        }
        reply["request_id"] = requestID
        await mailbox.put(String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self))
    }

    func receive() async throws -> WebSocketMessage { .text(await mailbox.take()) }
    func sendPing() async throws {}
    func close() async {}
}

private actor JournalMailbox {
    private var queued: [String] = []
    private var waiting: [CheckedContinuation<String, Never>] = []

    func put(_ text: String) {
        if waiting.isEmpty {
            queued.append(text)
        } else {
            waiting.removeFirst().resume(returning: text)
        }
    }

    func take() async -> String {
        if !queued.isEmpty { return queued.removeFirst() }
        return await withCheckedContinuation { waiting.append($0) }
    }
}
