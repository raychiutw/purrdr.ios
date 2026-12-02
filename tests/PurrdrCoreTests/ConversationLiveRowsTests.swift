import Foundation
import PurrdrCore
import Synchronization
import Testing

/// 串流即時部分(#762):事件日誌的新事件接到聊天列,串流與最後內容不重複、列身分不變。
@Suite("聊天串流列")
struct ConversationLiveRowsTests {
    static func message(_ id: String, text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\"", with: "\\\"")
        return "{\"id\":\"\(id)\",\"role\":\"assistant\",\"isSidechain\":false,\"parts\":[{\"type\":\"text\",\"text\":\"\(escaped)\"}]}"
    }

    static func readResult(
        journal: String = "J1", reset: Bool = false, events: [(seq: Int, kind: String, id: String, text: String)], lastSeq: Int? = nil
    ) -> HostServiceProtocol.JournalReadResult {
        HostServiceProtocol.JournalReadResult(
            requestId: "r", hostId: "H1", journalId: journal, reset: reset,
            events: events.map {
                HostServiceProtocol.JournalEvent(
                    seq: $0.seq, kind: $0.kind == "correction" ? .correction : .message, message: message($0.id, text: $0.text))
            },
            lastSeq: lastSeq ?? events.last?.seq ?? 0, more: false)
    }

    static func replica(applying results: [HostServiceProtocol.JournalReadResult]) throws -> ConversationReplica {
        var replica: ConversationReplica?
        for result in results {
            guard case .updated(let merged, _) = ConversationReplica.merge(replica, with: result, connectedHostId: "H1") else {
                throw ReplicaSyncError.inconsistent
            }
            replica = merged
        }
        return try #require(replica)
    }

    @Test("第一次:所有訊息都是新插入的列")
    func firstApplyInsertsAllRows() throws {
        var rows = ConversationLiveRows()
        let replica = try Self.replica(applying: [Self.readResult(events: [(1, "message", "a", "A"), (2, "message", "b", "B")])])

        let applied = rows.apply(replica)
        let update = try #require(applied)

        #expect(update.messages.map(\.id) == ["a", "b"])
        #expect(update.increment.applied(to: []) == ["a", "b"])
    }

    @Test("串流中的訊息被最後內容更正:同一列就地換內容,不新增、不刪除、順序不變")
    func correctionReplacesInPlaceKeepingIdentity() throws {
        var rows = ConversationLiveRows()
        let streaming = Self.readResult(events: [(1, "message", "a", "A"), (2, "message", "b", "你好")])
        _ = rows.apply(try Self.replica(applying: [streaming]))
        let final = Self.readResult(events: [(3, "correction", "b", "你好,世界")])

        let applied = rows.apply(try Self.replica(applying: [streaming, final]))
        let update = try #require(applied)

        #expect(update.messages.map(\.id) == ["a", "b"])
        #expect(update.messages.last?.parts == [.text("你好,世界")])
        #expect(update.increment.operations.isEmpty)
        #expect(update.increment.reconfiguredIDs == ["b"])
    }

    @Test("同一個 id 再送一次 message:只有一列")
    func duplicateMessageIdNeverDuplicatesRow() throws {
        var rows = ConversationLiveRows()
        let first = Self.readResult(events: [(1, "message", "a", "A")])
        _ = rows.apply(try Self.replica(applying: [first]))
        let again = Self.readResult(events: [(2, "message", "a", "A 更新")])

        let applied = rows.apply(try Self.replica(applying: [first, again]))
        let update = try #require(applied)

        #expect(update.messages.map(\.id) == ["a"])
        #expect(update.increment.operations.isEmpty)
    }

    @Test("讀回來的副本即使有重複 id(壞掉的檔):也只有一列,以後面的內容為準")
    func duplicateIdsInLoadedReplicaCollapse() throws {
        var rows = ConversationLiveRows()
        let json = """
        {"hostId":"H1","journalId":"J1","lastSeq":2,"entries":[
        {"id":"a","seq":1,"message":\(try Self.quoted(Self.message("a", text: "舊")))},
        {"id":"a","seq":2,"message":\(try Self.quoted(Self.message("a", text: "新")))}]}
        """
        let replica = try JSONDecoder().decode(ConversationReplica.self, from: Data(json.utf8))

        let applied = rows.apply(replica)
        let update = try #require(applied)

        #expect(update.messages.map(\.id) == ["a"])
    }

    static func quoted(_ text: String) throws -> String {
        String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
    }

    @Test("新訊息接在後面:只插入新的,舊列不動也不重畫")
    func newMessageAppendsOnly() throws {
        var rows = ConversationLiveRows()
        let first = Self.readResult(events: [(1, "message", "a", "A")])
        _ = rows.apply(try Self.replica(applying: [first]))
        let next = Self.readResult(events: [(2, "message", "b", "B")])

        let applied = rows.apply(try Self.replica(applying: [first, next]))
        let update = try #require(applied)

        #expect(update.increment.operations == [.insert(["b"], after: "a")])
        #expect(update.increment.reconfiguredIDs.isEmpty)
    }

    @Test("沒有變化:不送更新")
    func noChangeNoUpdate() throws {
        var rows = ConversationLiveRows()
        let replica = try Self.replica(applying: [Self.readResult(events: [(1, "message", "a", "A")])])
        _ = rows.apply(replica)

        let second = rows.apply(replica)

        #expect(second == nil)
    }

    @Test("日誌重建(reset):以新的內容整份換上")
    func resetRebuildsRows() throws {
        var rows = ConversationLiveRows()
        _ = rows.apply(try Self.replica(applying: [Self.readResult(events: [(1, "message", "a", "A"), (2, "message", "b", "B")])]))
        let rebuilt = try Self.replica(applying: [Self.readResult(journal: "J2", reset: true, events: [(1, "message", "x", "X")])])

        let applied = rows.apply(rebuilt)
        let update = try #require(applied)

        #expect(update.messages.map(\.id) == ["x"])
        #expect(update.increment.applied(to: ["a", "b"]) == ["x"])
    }

    @Test("看不懂的事件不成為列,不影響其他列")
    func undecodableEventIsSkipped() throws {
        var rows = ConversationLiveRows()
        let broken = HostServiceProtocol.JournalReadResult(
            requestId: "r", hostId: "H1", journalId: "J1", reset: false,
            events: [
                .init(seq: 1, kind: .message, message: "壞掉"),
                .init(seq: 2, kind: .message, message: Self.message("a", text: "A")),
            ], lastSeq: 2, more: false)

        let applied = rows.apply(try Self.replica(applying: [broken]))
        let update = try #require(applied)

        #expect(update.messages.map(\.id) == ["a"])
    }
}

/// 跟著事件日誌:觸發一次就續讀一次,只送有變化的列。
@Suite("事件日誌跟隨", .timeLimit(.minutes(1)))
struct ConversationJournalFollowerTests {
    private final class ScriptedJournal: JournalReading {
        private let results: Mutex<[HostServiceProtocol.JournalReadResult]>
        let positions = Mutex<[Int?]>([])

        init(_ results: [HostServiceProtocol.JournalReadResult]) { self.results = Mutex(results) }

        func readJournal(path: String, position: HostServiceProtocol.JournalPosition?) async throws -> HostServiceProtocol.JournalReadResult {
            positions.withLock { $0.append(position?.seq) }
            return results.withLock { $0.isEmpty ? nil : $0.removeFirst() } ?? ConversationLiveRowsTests.readResult(events: [], lastSeq: position?.seq ?? 0)
        }
    }

    private static func follower(_ journal: ScriptedJournal) -> ConversationJournalFollower {
        let sync = ConversationReplicaSync(reader: journal, store: InMemoryConversationReplicaStore(), scope: "host", hostId: "H1")
        return ConversationJournalFollower(sync: sync, path: "/t.jsonl", chatKey: "c1")
    }

    @Test("開始時先同步一次;每個觸發續讀一次並從上次的位置接著讀")
    func syncsThenFollowsTriggers() async throws {
        let journal = ScriptedJournal([
            ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A")]),
            ConversationLiveRowsTests.readResult(events: [(2, "message", "b", "B")]),
        ])
        let (triggers, trigger) = AsyncStream<Void>.makeStream()
        var updates = Self.follower(journal).updates(triggers: triggers).makeAsyncIterator()

        let firstUpdate = try await updates.next()
        let first = try #require(firstUpdate)
        trigger.yield()
        let secondUpdate = try await updates.next()
        let second = try #require(secondUpdate)

        #expect(first.messages.map(\.id) == ["a"])
        #expect(second.messages.map(\.id) == ["a", "b"])
        #expect(second.increment.operations == [.insert(["b"], after: "a")])
        #expect(journal.positions.withLock { $0 } == [nil, 1])
    }

    @Test("續讀沒有新內容:不送更新")
    func quietTriggerSendsNothing() async throws {
        let journal = ScriptedJournal([
            ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A")]),
            ConversationLiveRowsTests.readResult(events: [], lastSeq: 1),
            ConversationLiveRowsTests.readResult(events: [(2, "correction", "a", "A 完整")]),
        ])
        let (triggers, trigger) = AsyncStream<Void>.makeStream()
        var updates = Self.follower(journal).updates(triggers: triggers).makeAsyncIterator()
        _ = try await updates.next()

        trigger.yield()
        trigger.yield()
        let nextUpdate = try await updates.next()
        let next = try #require(nextUpdate)

        #expect(next.messages.first?.parts == [.text("A 完整")])
        #expect(next.increment.reconfiguredIDs == ["a"])
        #expect(journal.positions.withLock { $0 } == [nil, 1, 1])
    }

    @Test("觸發結束:串流結束")
    func endsWhenTriggersEnd() async throws {
        let journal = ScriptedJournal([ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A")])])
        let (triggers, trigger) = AsyncStream<Void>.makeStream()
        var updates = Self.follower(journal).updates(triggers: triggers).makeAsyncIterator()
        _ = try await updates.next()

        trigger.finish()

        let ended = try await updates.next()

        #expect(ended == nil)
    }
}
