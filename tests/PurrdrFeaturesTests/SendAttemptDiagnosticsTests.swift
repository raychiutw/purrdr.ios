import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrSSH
import PurrdrTestSupport
import Synchronization
import Testing

/// 每次「送出進主機」都記一筆診斷(#1540):來源、識別碼前 8 碼、文字長度與短雜湊,不含原文。
/// 記錄點只在 `SendLane.run`,聊天送出、重試、改送、離線佇列補送都經過它。
@MainActor
@Suite("送出診斷事件")
struct SendAttemptDiagnosticsTests {
    typealias Harness = IdempotentSendFeatureTests

    final class Captured: Sendable {
        let events = Mutex<[DiagnosticEvent]>([])
        func diagnostics() -> DiagnosticEvents {
            DiagnosticEvents(sink: nil, isEnabled: { false }, console: { [self] event in events.withLock { $0.append(event) } })
        }
    }

    static func attempts(_ captured: Captured, _ events: DiagnosticEvents) async -> [DiagnosticEvent] {
        await events.flush()
        return captured.events.withLock { $0 }.filter {
            if case .sendAttempt = $0 { return true }
            return false
        }
    }

    static func model(lane: SendLane) async -> (FakeHostConnection, ConversationModel) {
        await Harness.opened(lane: lane)
    }

    @Test("一般送出:記 submit、識別碼前 8 碼、長度與短雜湊,不含原文")
    func submitIsRecorded() async throws {
        let captured = Captured()
        let events = captured.diagnostics()
        let (connection, model) = await Self.model(lane: SendLane(diagnostics: { events }))
        await connection.expect(.snapshot, wire: Harness.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        model.draft = "秘密文字 hello"
        await model.send()

        let found = await Self.attempts(captured, events)
        let key = try #require(await connection.promptKeys.first ?? nil)
        #expect(found == [.sendAttempt(source: "submit", keyPrefix: String(key.prefix(8)), length: 10, hash: String(DiagnosticHash.reason("秘密文字 hello").prefix(8)))])
        for event in found {
            #expect(!event.consoleText.contains("秘密文字"))
        }
    }

    @Test("重試:記 retry,識別碼是這次實際送出的")
    func retryIsRecorded() async throws {
        let captured = Captured()
        let events = captured.diagnostics()
        let (connection, model) = await Self.model(lane: SendLane(diagnostics: { events }))
        await connection.expect(.snapshot, wire: Harness.snapshot())
        await connection.stub(.agentPrompt, failure: HostServiceError.connectionLost)
        model.draft = "再試"
        await model.send()
        let echo = try #require(model.echoes.first)
        await connection.expect(.snapshot, wire: Harness.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await model.retry(echoID: echo.id)

        let found = await Self.attempts(captured, events)
        let keys = await connection.promptKeys
        let prefixes = keys.compactMap { $0.map { String($0.prefix(8)) } }
        #expect(found.compactMap(\.sendSource) == ["submit", "retry"])
        #expect(found.compactMap(\.sendKeyPrefix) == prefixes)
    }

    @Test("離線佇列補送:記 offline,識別碼是佇列保存的那個")
    func offlineIsRecorded() async throws {
        let captured = Captured()
        let events = captured.diagnostics()
        let lane = SendLane(diagnostics: { events })
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore(), now: { Harness.start }, lane: lane) { _, _ in .delivered }
        let prompt = OutgoingPrompt(text: "排隊", paneID: Harness.paneID, expectedSession: "s-1", createdAt: Harness.start, workspaceID: "w1")
        queue.enqueue(prompt)
        await queue.reconcile(with: HostSnapshot(version: "0.9.5", agents: [
            Agent(paneID: Harness.paneID, workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: "s-1"))
        ]))

        let found = await Self.attempts(captured, events)
        #expect(found == [.sendAttempt(source: "offline", keyPrefix: String(prompt.idempotencyKey.prefix(8)), length: 2, hash: String(DiagnosticHash.reason("排隊").prefix(8)))])
    }

    @Test("正式組合:各主機的依序送出線經 HostOfflineQueues 接上診斷入口")
    func hostLanesAreWiredToDiagnostics() async {
        let captured = Captured()
        let events = captured.diagnostics()
        let queues = HostOfflineQueues(store: InMemoryOfflineQueueStore())
        queues.diagnosticEvents = { events }
        _ = await queues.lane(for: .host(UUID())).run(pane: "p", attempt: SendAttempt(source: .offline, idempotencyKey: "abcdefghijkl", text: "x")) { 1 }

        let found = await Self.attempts(captured, events)
        #expect(found.compactMap(\.sendKeyPrefix) == ["abcdefgh"])
    }

    final class MemorySink: DiagnosticLogStoring, Sendable {
        private let stored = Mutex<[DiagnosticEntry]>([])
        func append(_ entries: [DiagnosticEntry]) { stored.withLock { $0.append(contentsOf: entries) } }
        func exportFile(meta: DiagnosticEntry?) async -> URL? { nil }
        func clear() async {}
        var records: [DiagnosticEventRecord] { stored.withLock { $0 }.compactMap { if case .event(let record) = $0 { record } else { nil } } }
        var lines: [String] { stored.withLock { $0 }.map(DiagnosticLogEncoder.line) }
    }

    @Test("操作記錄(診斷檔)寫入的紀錄:category send、code send_attempt,不含原文")
    func recordShape() async throws {
        let sink = MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let (connection, model) = await Self.model(lane: SendLane(diagnostics: { events }))
        await connection.expect(.snapshot, wire: Harness.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        model.draft = "機密原文"
        await model.send()
        await events.flush()

        let record = try #require(sink.records.first)
        #expect(record.category == "send")
        #expect(record.code == "send_attempt")
        #expect(record.value == 4)
        #expect(record.reason?.hasPrefix("submit ") == true)
        #expect(try !#require(sink.lines.first).contains("機密原文"))
    }
}

extension DiagnosticEvent {
    fileprivate var sendSource: String? { if case .sendAttempt(let s, _, _, _) = self { s } else { nil } }
    fileprivate var sendKeyPrefix: String? { if case .sendAttempt(_, let k, _, _) = self { k } else { nil } }
}
