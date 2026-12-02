import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Synchronization
import Testing

/// 聊天跟著事件日誌即時更新(#762b):接手時機、續讀、換路徑與停止。
@MainActor
@Suite("聊天日誌即時跟隨", .timeLimit(.minutes(1)))
struct JournalLiveFeedTests {
    private final class ScriptedJournal: JournalReading {
        private let results: Mutex<[HostServiceProtocol.JournalReadResult]>
        let paths = Mutex<[String]>([])
        let failsFromRead: Int?
        private let reads = Mutex(0)

        init(_ results: [HostServiceProtocol.JournalReadResult], failsFromRead: Int? = nil) {
            self.results = Mutex(results)
            self.failsFromRead = failsFromRead
        }

        func readJournal(path: String, position: HostServiceProtocol.JournalPosition?) async throws -> HostServiceProtocol.JournalReadResult {
            paths.withLock { $0.append(path) }
            let count = reads.withLock { value -> Int in
                value += 1
                return value
            }
            if let failsFromRead, count >= failsFromRead { throw HostServiceError.connectionLost }
            return results.withLock { $0.isEmpty ? nil : $0.removeFirst() } ?? ConversationLiveRowsTests.readResult(events: [], lastSeq: position?.seq ?? 0)
        }
    }

    private static func feed(_ journal: ScriptedJournal?, limit: Int = 500) -> JournalLiveFeed {
        JournalLiveFeed(sync: {
            guard let journal else { return nil }
            return ConversationReplicaSync(reader: journal, store: InMemoryConversationReplicaStore(), scope: "h", hostId: "H1")
        }, chatKey: "c1", limit: limit)
    }

    private static func waitWhile(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<300 where condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private final class Received {
        var updates: [(update: ConversationLiveUpdate, isInitial: Bool)] = []
    }

    @Test("開始:第一份更新標為第一次,之後才算接手")
    func firstUpdateActivates() async {
        let journal = ScriptedJournal([ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A")])])
        let feed = Self.feed(journal)
        let received = Received()
        feed.onUpdate = { received.updates.append(($0, $1)) }
        #expect(!feed.isActive)

        feed.start(path: "/t.jsonl")
        await Self.waitWhile { received.updates.isEmpty }

        #expect(received.updates.first?.update.messages.map(\.id) == ["a"])
        #expect(received.updates.first?.isInitial == true)
        #expect(feed.isActive)
        feed.stop()
    }

    @Test("nudge:續讀,更正以非第一次送出")
    func nudgeFollowsUp() async {
        let journal = ScriptedJournal([
            ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "你")]),
            ConversationLiveRowsTests.readResult(events: [(2, "correction", "a", "你好")]),
        ])
        let feed = Self.feed(journal)
        let received = Received()
        feed.onUpdate = { received.updates.append(($0, $1)) }
        feed.start(path: "/t.jsonl")
        await Self.waitWhile { received.updates.isEmpty }

        feed.nudge()
        await Self.waitWhile { received.updates.count < 2 }

        #expect(received.updates.count == 2)
        #expect(received.updates.last?.isInitial == false)
        #expect(received.updates.last?.update.increment.reconfiguredIDs == ["a"])
        feed.stop()
    }

    @Test("沒有日誌(沒有同步器):不接手、不送更新")
    func noSyncNeverActivates() async {
        let feed = Self.feed(nil)
        let received = Received()
        feed.onUpdate = { received.updates.append(($0, $1)) }

        feed.start(path: "/t.jsonl")
        try? await Task.sleep(for: .milliseconds(200))

        #expect(!feed.isActive)
        #expect(received.updates.isEmpty)
    }

    @Test("讀取失敗:不再接手,聊天退回對話紀錄追蹤")
    func readFailureDeactivates() async {
        let journal = ScriptedJournal([ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A")])], failsFromRead: 2)
        let feed = Self.feed(journal)
        let received = Received()
        feed.onUpdate = { received.updates.append(($0, $1)) }
        feed.start(path: "/t.jsonl")
        await Self.waitWhile { !feed.isActive }

        feed.nudge()
        await Self.waitWhile { feed.isActive }

        #expect(!feed.isActive)
    }

    @Test("同一個路徑再 start:不重開(不再讀一次)")
    func sameInPathStartIsIdempotent() async {
        let journal = ScriptedJournal([ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A")])])
        let feed = Self.feed(journal)
        feed.start(path: "/t.jsonl")
        await Self.waitWhile { !feed.isActive }

        feed.start(path: "/t.jsonl")
        try? await Task.sleep(for: .milliseconds(150))

        #expect(journal.paths.withLock { $0 } == ["/t.jsonl"])
        feed.stop()
    }

    @Test("換路徑:改讀新的路徑,第一份更新又標為第一次")
    func newPathRestarts() async {
        let journal = ScriptedJournal([
            ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A")]),
            ConversationLiveRowsTests.readResult(events: [(1, "message", "x", "X")]),
        ])
        let feed = Self.feed(journal)
        let received = Received()
        feed.onUpdate = { received.updates.append(($0, $1)) }
        feed.start(path: "/old.jsonl")
        await Self.waitWhile { received.updates.isEmpty }

        feed.start(path: "/new.jsonl")
        await Self.waitWhile { received.updates.count < 2 }

        #expect(journal.paths.withLock { $0.last } == "/new.jsonl")
        #expect(received.updates.last?.isInitial == true)
        feed.stop()
    }

    @Test("stop:不再接手也不再送更新")
    func stopEndsFollowing() async {
        let journal = ScriptedJournal([
            ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A")]),
            ConversationLiveRowsTests.readResult(events: [(2, "message", "b", "B")]),
        ])
        let feed = Self.feed(journal)
        let received = Received()
        feed.onUpdate = { received.updates.append(($0, $1)) }
        feed.start(path: "/t.jsonl")
        await Self.waitWhile { received.updates.isEmpty }

        feed.stop()
        feed.nudge()
        try? await Task.sleep(for: .milliseconds(200))

        #expect(!feed.isActive)
        #expect(received.updates.count == 1)
    }

    @Test("limit:只送最後幾則")
    func limitAppliesToUpdates() async {
        let journal = ScriptedJournal([ConversationLiveRowsTests.readResult(events: [(1, "message", "a", "A"), (2, "message", "b", "B"), (3, "message", "c", "C")])])
        let feed = Self.feed(journal, limit: 2)
        let received = Received()
        feed.onUpdate = { received.updates.append(($0, $1)) }

        feed.start(path: "/t.jsonl")
        await Self.waitWhile { received.updates.isEmpty }

        #expect(received.updates.first?.update.messages.map(\.id) == ["b", "c"])
        feed.stop()
    }
}
