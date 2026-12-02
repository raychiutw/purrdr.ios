import Foundation
import PurrdrCore
import Testing

private typealias Journal = HostServiceProtocol

private func message(_ id: String, text: String = "內容") -> String {
    "{\"id\":\"\(id)\",\"role\":\"assistant\",\"isSidechain\":false,\"parts\":[{\"type\":\"text\",\"text\":\"\(text)\"}]}"
}

private func event(_ seq: Int, _ id: String, kind: Journal.JournalEventKind = .message, text: String = "內容") -> Journal.JournalEvent {
    Journal.JournalEvent(seq: seq, kind: kind, message: message(id, text: text))
}

private func result(
    host: String? = "H1", journal: String = "J1", reset: Bool = false, events: [Journal.JournalEvent], lastSeq: Int? = nil, more: Bool = false
) -> Journal.JournalReadResult {
    Journal.JournalReadResult(requestId: "r", hostId: host, journalId: journal, reset: reset, events: events, lastSeq: lastSeq ?? (events.last?.seq ?? 0), more: more)
}

private final class ScriptedReader: JournalReading, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Journal.JournalReadResult]
    private var sent: [Journal.JournalPosition?] = []

    init(_ results: [Journal.JournalReadResult]) { queue = results }

    var positions: [Journal.JournalPosition?] { lock.withLock { sent } }

    func readJournal(path: String, position: Journal.JournalPosition?) async throws -> Journal.JournalReadResult {
        lock.withLock {
            sent.append(position)
            return queue.isEmpty ? result(events: []) : queue.removeFirst()
        }
    }
}

private final class MemoryStore: ConversationReplicaStore, @unchecked Sendable {
    private let lock = NSLock()
    private var replicas: [String: ConversationReplica] = [:]

    func load(scope: String, chatKey: String) -> ConversationReplica? { lock.withLock { replicas[scope + "/" + chatKey] } }
    func save(_ replica: ConversationReplica, scope: String, chatKey: String) { lock.withLock { replicas[scope + "/" + chatKey] = replica } }
    func remove(scope: String, chatKey: String) { lock.withLock { replicas[scope + "/" + chatKey] = nil } }
    func removeAll(scope: String) { lock.withLock { replicas = replicas.filter { !$0.key.hasPrefix(scope + "/") } } }
}

private func temporaryDirectory() -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(path: "replica-\(UUID().uuidString)", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func jsonFiles(under root: URL) -> [URL] {
    (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "json" }
}

@Suite("對話副本與續讀")
struct ConversationReplicaTests {
    private func sync(_ reader: ScriptedReader, store: any ConversationReplicaStore, hostId: String = "H1") -> ConversationReplicaSync {
        ConversationReplicaSync(reader: reader, store: store, scope: "host-a", hostId: hostId)
    }

    @Test("第一次不帶位置,收下事件並記住位置")
    func firstSyncStoresEventsAndPosition() async throws {
        let reader = ScriptedReader([result(events: [event(1, "a"), event(2, "b")])])
        let store = MemoryStore()
        let replica = try await sync(reader, store: store).sync(path: "/t.jsonl", chatKey: "c1")
        #expect(reader.positions.count == 1)
        #expect(reader.positions[0] == nil)
        #expect(replica.entries.map(\.id) == ["a", "b"])
        #expect(replica.position == Journal.JournalPosition(hostId: "H1", journalId: "J1", seq: 2))
        #expect(store.load(scope: "host-a", chatKey: "c1") == replica)
    }

    @Test("斷線回來帶上次的位置,只補之後的事件")
    func resumeReadsOnlyTheDifference() async throws {
        let store = MemoryStore()
        _ = try await sync(ScriptedReader([result(events: [event(1, "a"), event(2, "b")])]), store: store).sync(path: "/t", chatKey: "c1")
        let reader = ScriptedReader([result(events: [event(3, "c")])])
        let replica = try await sync(reader, store: store).sync(path: "/t", chatKey: "c1")
        #expect(reader.positions == [Journal.JournalPosition(hostId: "H1", journalId: "J1", seq: 2)])
        #expect(replica.entries.map(\.id) == ["a", "b", "c"])
        #expect(replica.lastSeq == 3)
    }

    @Test("還有更多時接著讀到讀完")
    func pagesUntilNoMore() async throws {
        let reader = ScriptedReader([
            result(events: [event(1, "a"), event(2, "b")], lastSeq: 3, more: true),
            result(events: [event(3, "c")])
        ])
        let replica = try await sync(reader, store: MemoryStore()).sync(path: "/t", chatKey: "c1")
        #expect(reader.positions.count == 2)
        #expect(reader.positions[1] == Journal.JournalPosition(hostId: "H1", journalId: "J1", seq: 2))
        #expect(replica.entries.map(\.id) == ["a", "b", "c"])
    }

    @Test("日誌 ID 對不上:丟掉副本、不帶位置重抓")
    func journalIdMismatchRefetches() async throws {
        let store = MemoryStore()
        _ = try await sync(ScriptedReader([result(events: [event(1, "a"), event(2, "b")])]), store: store).sync(path: "/t", chatKey: "c1")
        let reader = ScriptedReader([
            result(journal: "J2", events: [event(7, "x")]),
            result(journal: "J2", events: [event(1, "n1"), event(2, "n2")])
        ])
        let replica = try await sync(reader, store: store).sync(path: "/t", chatKey: "c1")
        #expect(reader.positions.count == 2)
        #expect(reader.positions[1] == nil)
        #expect(replica.journalId == "J2")
        #expect(replica.entries.map(\.id) == ["n1", "n2"])
    }

    @Test("日誌 ID 不同但序號剛好接得上:仍不接到舊副本,重抓")
    func journalIdMismatchWithContiguousSequenceRefetches() async throws {
        let store = MemoryStore()
        _ = try await sync(ScriptedReader([result(events: [event(1, "a"), event(2, "b")])]), store: store).sync(path: "/t", chatKey: "c1")
        let reader = ScriptedReader([
            result(journal: "J2", events: [event(3, "x")]),
            result(journal: "J2", events: [event(1, "n1"), event(2, "n2"), event(3, "x")])
        ])
        let replica = try await sync(reader, store: store).sync(path: "/t", chatKey: "c1")
        #expect(reader.positions[1] == nil)
        #expect(replica.entries.map(\.id) == ["n1", "n2", "x"])
    }

    @Test("主機 ID 與副本不同:不帶舊位置,直接重抓")
    func hostIdMismatchDropsReplicaBeforeReading() async throws {
        let store = MemoryStore()
        _ = try await sync(ScriptedReader([result(events: [event(1, "a")])]), store: store).sync(path: "/t", chatKey: "c1")
        let reader = ScriptedReader([result(host: "H2", journal: "J9", events: [event(1, "z")])])
        let replica = try await sync(reader, store: store, hostId: "H2").sync(path: "/t", chatKey: "c1")
        #expect(reader.positions == [nil])
        #expect(replica.hostId == "H2")
        #expect(replica.entries.map(\.id) == ["z"])
    }

    @Test("序號接不上(跳號):重抓,不拼出缺漏的對話")
    func sequenceGapRefetches() async throws {
        let store = MemoryStore()
        _ = try await sync(ScriptedReader([result(events: [event(1, "a"), event(2, "b")])]), store: store).sync(path: "/t", chatKey: "c1")
        let reader = ScriptedReader([
            result(events: [event(5, "e")]),
            result(events: [event(1, "a"), event(2, "b"), event(3, "c"), event(4, "d"), event(5, "e")])
        ])
        let replica = try await sync(reader, store: store).sync(path: "/t", chatKey: "c1")
        #expect(reader.positions[1] == nil)
        #expect(replica.entries.map(\.id) == ["a", "b", "c", "d", "e"])
    }

    @Test("日誌比副本短(序號倒退):重抓")
    func shorterJournalRefetches() async throws {
        let store = MemoryStore()
        _ = try await sync(ScriptedReader([result(events: [event(1, "a"), event(2, "b")])]), store: store).sync(path: "/t", chatKey: "c1")
        let reader = ScriptedReader([result(events: [], lastSeq: 1), result(events: [event(1, "a")])])
        let replica = try await sync(reader, store: store).sync(path: "/t", chatKey: "c1")
        #expect(reader.positions[1] == nil)
        #expect(replica.entries.map(\.id) == ["a"])
    }

    @Test("主機回 reset:以這次的事件重建")
    func resetRebuilds() async throws {
        let store = MemoryStore()
        _ = try await sync(ScriptedReader([result(events: [event(1, "a"), event(2, "b")])]), store: store).sync(path: "/t", chatKey: "c1")
        let reader = ScriptedReader([result(journal: "J2", reset: true, events: [event(1, "n")])])
        let replica = try await sync(reader, store: store).sync(path: "/t", chatKey: "c1")
        #expect(reader.positions.count == 1)
        #expect(replica.journalId == "J2")
        #expect(replica.entries.map(\.id) == ["n"])
    }

    @Test("重抓後仍對不上:回報不一致,不留半套副本")
    func persistentMismatchThrows() async throws {
        let reader = ScriptedReader([
            result(journal: "J2", events: [event(9, "x")]),
            result(host: "H9", journal: "J3", events: [event(1, "y")])
        ])
        let store = MemoryStore()
        store.save(ConversationReplica(hostId: "H1", journalId: "J1", lastSeq: 1, entries: [.init(id: "a", seq: 1, message: message("a"))]), scope: "host-a", chatKey: "c1")
        await #expect(throws: ReplicaSyncError.inconsistent) {
            try await sync(reader, store: store).sync(path: "/t", chatKey: "c1")
        }
        #expect(store.load(scope: "host-a", chatKey: "c1") == nil)
    }

    @Test("更正事件取代同 id 的訊息、位置不變,也作廢它的列高")
    func correctionReplacesInPlace() async throws {
        let store = MemoryStore()
        let reader = ScriptedReader([result(events: [event(1, "a", text: "舊"), event(2, "b")])])
        var replica = try await sync(reader, store: store).sync(path: "/t", chatKey: "c1")
        replica.recordHeight(120, for: "a", width: 390, category: "L")
        replica.recordHeight(80, for: "b", width: 390, category: "L")
        store.save(replica, scope: "host-a", chatKey: "c1")
        let next = ScriptedReader([result(events: [event(3, "a", kind: .correction, text: "新")])])
        let corrected = try await sync(next, store: store).sync(path: "/t", chatKey: "c1")
        #expect(corrected.entries.map(\.id) == ["a", "b"])
        #expect(corrected.entries[0].message.contains("新"))
        #expect(corrected.lastSeq == 3)
        #expect(corrected.knownHeight(for: "a", width: 390, category: "L") == nil)
        #expect(corrected.knownHeight(for: "b", width: 390, category: "L") == 80)
    }

    @Test("列高存在副本裡;列寬或字級換了就作廢")
    func heightsFollowWidthAndCategory() {
        var replica = ConversationReplica(hostId: "H1", journalId: "J1")
        replica.recordHeight(100, for: "a", width: 390, category: "L")
        #expect(replica.knownHeight(for: "a", width: 390, category: "L") == 100)
        #expect(replica.knownHeight(for: "a", width: 430, category: "L") == nil)
        #expect(replica.knownHeight(for: "a", width: 390, category: "XXXL") == nil)
        replica.recordHeight(200, for: "a", width: 430, category: "L")
        #expect(replica.knownHeight(for: "a", width: 390, category: "L") == nil)
        #expect(replica.knownHeight(for: "a", width: 430, category: "L") == 200)
    }
}

@Suite("對話副本的檔案")
struct FileConversationReplicaStoreTests {
    private func sampleReplica() -> ConversationReplica {
        var replica = ConversationReplica(hostId: "H1", journalId: "J1", lastSeq: 1, entries: [.init(id: "a", seq: 1, message: message("a"))])
        replica.recordHeight(90, for: "a", width: 390, category: "L")
        return replica
    }

    @Test("存了再讀得回同樣內容(含列高),重開後仍在")
    func roundTrip() {
        let root = temporaryDirectory()
        FileConversationReplicaStore(root: root).save(sampleReplica(), scope: "host-a", chatKey: "c1")
        #expect(FileConversationReplicaStore(root: root).load(scope: "host-a", chatKey: "c1") == sampleReplica())
    }

    @Test("壞掉的副本讀回 nil 並刪掉,之後可重建")
    func corruptFileIsDiscarded() throws {
        let root = temporaryDirectory()
        let store = FileConversationReplicaStore(root: root)
        store.save(sampleReplica(), scope: "host-a", chatKey: "c1")
        let files = jsonFiles(under: root)
        #expect(files.count == 1)
        try Data("{壞掉".utf8).write(to: files[0])
        #expect(store.load(scope: "host-a", chatKey: "c1") == nil)
        #expect(!FileManager.default.fileExists(atPath: files[0].path))
        store.save(sampleReplica(), scope: "host-a", chatKey: "c1")
        #expect(store.load(scope: "host-a", chatKey: "c1") == sampleReplica())
    }

    @Test("內容自相矛盾(最後序號小於事件序號)的副本視同壞掉")
    func inconsistentReplicaIsDiscarded() throws {
        let root = temporaryDirectory()
        let store = FileConversationReplicaStore(root: root)
        store.save(sampleReplica(), scope: "host-a", chatKey: "c1")
        let file = try #require(jsonFiles(under: root).first)
        let tampered = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\"lastSeq\":1", with: "\"lastSeq\":0")
        #expect(tampered.contains("\"lastSeq\":0"))
        try Data(tampered.utf8).write(to: file)
        #expect(store.load(scope: "host-a", chatKey: "c1") == nil)
    }

    @Test("刪除主機:只清那台主機的全部副本")
    func removeAllForHost() {
        let store = FileConversationReplicaStore(root: temporaryDirectory())
        store.save(sampleReplica(), scope: "host-a", chatKey: "c1")
        store.save(sampleReplica(), scope: "host-a", chatKey: "c2")
        store.save(sampleReplica(), scope: "host-b", chatKey: "c1")
        store.removeAll(scope: "host-a")
        #expect(store.load(scope: "host-a", chatKey: "c1") == nil)
        #expect(store.load(scope: "host-a", chatKey: "c2") == nil)
        #expect(store.load(scope: "host-b", chatKey: "c1") != nil)
    }

    @Test("remove 只刪一個聊天")
    func removeOne() {
        let store = FileConversationReplicaStore(root: temporaryDirectory())
        store.save(sampleReplica(), scope: "host-a", chatKey: "c1")
        store.save(sampleReplica(), scope: "host-a", chatKey: "c2")
        store.remove(scope: "host-a", chatKey: "c1")
        #expect(store.load(scope: "host-a", chatKey: "c1") == nil)
        #expect(store.load(scope: "host-a", chatKey: "c2") != nil)
    }

    #if !os(Windows)
    @Test("檔案只有本人可讀寫")
    func filesAreOwnerOnly() throws {
        let root = temporaryDirectory()
        FileConversationReplicaStore(root: root).save(sampleReplica(), scope: "host-a", chatKey: "c1")
        let file = try #require(jsonFiles(under: root).first)
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }
    #endif

    @Test("舊快取不轉換、保留一版:只刪比上一版更舊的")
    func oldVersionsKeptForOneRelease() throws {
        let parent = temporaryDirectory()
        for version in 1...3 {
            try FileManager.default.createDirectory(at: parent.appending(path: "replica-v\(version)"), withIntermediateDirectories: true)
        }
        try Data().write(to: parent.appending(path: "conversations.sqlite"))
        FileConversationReplicaStore.pruneOldVersions(in: parent, currentVersion: 3)
        #expect(!FileManager.default.fileExists(atPath: parent.appending(path: "replica-v1").path))
        #expect(FileManager.default.fileExists(atPath: parent.appending(path: "replica-v2").path))
        #expect(FileManager.default.fileExists(atPath: parent.appending(path: "replica-v3").path))
        #expect(FileManager.default.fileExists(atPath: parent.appending(path: "conversations.sqlite").path))
    }
}
