import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 聊天通道(ADR-0024)經 HTTPS 的型別化操作:驗證主機收到的訊息與 app 解出的結果。
@Suite("HTTPS 聊天通道", .timeLimit(.minutes(1)))
struct HTTPSConversationChannelTests {
    static let folder = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000001"
    static let path = folder + ".jsonl"
    static let features = ["conversation_channel", "workflow_parsed"]

    private static func connection(over service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    private static func page(reset: Bool = true, messages: [String] = [], cursor: String? = "c1", olderCursor: String? = nil) -> HostServiceProtocol.ConversationPage {
        .init(reset: reset, messages: messages, cursor: cursor, olderCursor: olderCursor)
    }

    @Test("開啟:送 conversation.open,游標原樣帶回,limit 與 max_bytes 夾到上限,回快照")
    func openSendsClampedRequestAndReturnsSnapshot() async throws {
        let snapshot = Self.page(messages: [#"{"id":"m1"}"#], cursor: "opaque-2", olderCursor: "older-1")
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationOpen(let request) = message else { return [] }
            return [.conversationOpenResult(.init(requestId: request.requestId, streamId: request.streamId, page: snapshot))]
        }

        let stream = try await Self.connection(over: service).openConversation(
            path: Self.path, limit: 5000, maxBytes: 64 << 20, cursor: "opaque-1")

        #expect(stream.page == snapshot)
        guard case .conversationOpen(let request) = service.requests.first else {
            Issue.record("預期送出 conversation.open")
            return
        }
        #expect(request.path == Self.path)
        #expect(request.limit == 1000)
        #expect(request.maxBytes == 8 << 20)
        #expect(request.cursor == "opaque-1")
        #expect(request.streamId == stream.streamID)
    }

    @Test("開啟:沒給 max_bytes 與游標時不帶")
    func openOmitsOptionalFields() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationOpen(let request) = message else { return [] }
            return [.conversationOpenResult(.init(requestId: request.requestId, streamId: request.streamId, page: Self.page()))]
        }

        _ = try await Self.connection(over: service).openConversation(path: Self.path, limit: 50, maxBytes: nil, cursor: nil)

        guard case .conversationOpen(let request) = service.requests.first else {
            Issue.record("預期送出 conversation.open")
            return
        }
        #expect(request.limit == 50)
        #expect(request.maxBytes == nil)
        #expect(request.cursor == nil)
    }

    @Test("開啟:主機沒有 conversation_channel 時要求更新主機服務,不送訊息")
    func openRequiresChannelFeature() async throws {
        let service = InMemoryHostService(features: []) { _ in [] }

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.conversationChannel, installedVersion: InMemoryHostService.currentHostServiceVersion)) {
            _ = try await Self.connection(over: service).openConversation(path: Self.path, limit: 50, maxBytes: nil, cursor: nil)
        }
        #expect(service.requests.isEmpty)
    }

    @Test("增量與 reset 快照依序由 updates 交出")
    func updatesArriveInOrder() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationOpen(let request) = message else { return [] }
            return [.conversationOpenResult(.init(requestId: request.requestId, streamId: request.streamId, page: Self.page()))]
        }
        let stream = try await Self.connection(over: service).openConversation(path: Self.path, limit: 50, maxBytes: nil, cursor: nil)
        let increment = Self.page(reset: false, messages: [#"{"id":"m2"}"#], cursor: "c2")
        let snapshot = Self.page(reset: true, messages: [#"{"id":"m3"}"#], cursor: "c3")

        service.push(.conversationUpdate(.init(streamId: stream.streamID, page: increment)))
        service.push(.conversationUpdate(.init(streamId: stream.streamID, page: snapshot, ended: .replaced)))

        var received: [HostServiceProtocol.ConversationUpdate] = []
        for try await update in stream.updates { received.append(update) }
        #expect(received.map(\.page) == [increment, snapshot])
        #expect(received.last?.ended == .replaced)
    }

    @Test("關閉:送 conversation.close(不是 transcript.unfollow),updates 結束")
    func closeSendsConversationClose() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            switch message {
            case .conversationOpen(let request):
                return [.conversationOpenResult(.init(requestId: request.requestId, streamId: request.streamId, page: Self.page()))]
            case .conversationClose(let request):
                return [.conversationCloseResult(.init(requestId: request.requestId))]
            default: return []
            }
        }
        let connection = Self.connection(over: service)
        let stream = try await connection.openConversation(path: Self.path, limit: 50, maxBytes: nil, cursor: nil)

        await connection.closeConversation(streamID: stream.streamID)

        let closes = service.requests.compactMap { message -> String? in
            if case .conversationClose(let request) = message { request.streamId } else { nil }
        }
        #expect(closes == [stream.streamID])
        #expect(!service.requests.contains { if case .transcriptUnfollow = $0 { true } else { false } })
        for try await _ in stream.updates {}
    }

    @Test("往前翻頁:送 conversation.older,游標原樣帶回")
    func olderSendsCursorAsIs() async throws {
        let older = Self.page(reset: false, messages: [#"{"id":"m0"}"#], cursor: nil, olderCursor: "older-2")
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationOlder(let request) = message else { return [] }
            return [.conversationOlderResult(.init(requestId: request.requestId, page: older))]
        }

        let page = try await Self.connection(over: service).readOlderConversation(path: Self.path, cursor: "older-1", limit: 2000, maxBytes: nil)

        #expect(page == older)
        guard case .conversationOlder(let request) = service.requests.first else {
            Issue.record("預期送出 conversation.older")
            return
        }
        #expect(request.cursor == "older-1")
        #expect(request.limit == 1000)
        #expect(request.path == Self.path)
    }

    @Test("預覽:送 conversation.previews,回主機給的預覽")
    func previewsRoundTrip() async throws {
        let entry = HostServiceProtocol.TranscriptPreviewEntry(key: "k1", path: Self.path, knownVersion: "v0")
        let preview = HostServiceProtocol.ConversationPreview(key: "k1", change: .whole, version: "v1", text: "你好", date: "2026-12-03T01:02:03.000Z", isFromUser: true)
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationPreviews(let request) = message else { return [] }
            return [.conversationPreviewsResult(.init(requestId: request.requestId, previews: [preview]))]
        }

        let previews = try await Self.connection(over: service).readConversationPreviews([entry])

        #expect(previews == [preview])
        guard case .conversationPreviews(let request) = service.requests.first else {
            Issue.record("預期送出 conversation.previews")
            return
        }
        #expect(request.entries == [entry])
    }

    @Test("subagent:送 conversation.subagent,agent_id 與 known_checksum 原樣帶上")
    func subagentRoundTrip() async throws {
        let subagentPath = Self.folder + "/subagents/agent-1.jsonl"
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationSubagent(let request) = message else { return [] }
            return [.conversationSubagentResult(.init(
                requestId: request.requestId, subagentPath: subagentPath, checksum: "s1", messages: [#"{"id":"d1"}"#]))]
        }

        let result = try await Self.connection(over: service).readConversationSubagent(
            path: Self.path, callID: "toolu_1", agentID: "a1", knownChecksum: "s0")

        #expect(result.subagentPath == subagentPath)
        #expect(result.messages == [#"{"id":"d1"}"#])
        guard case .conversationSubagent(let request) = service.requests.first else {
            Issue.record("預期送出 conversation.subagent")
            return
        }
        #expect(request.callId == "toolu_1")
        #expect(request.agentId == "a1")
        #expect(request.knownChecksum == "s0")
    }

    @Test("離開摘要:送 conversation.away,回輪數與工作分鐘")
    func awayRoundTrip() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationAway(let request) = message else { return [] }
            return [.conversationAwayResult(.init(requestId: request.requestId, turns: 3, workMinutes: 12))]
        }

        let result = try await Self.connection(over: service).readConversationAway(
            path: Self.path, since: "2026-12-03T00:00:00Z", until: "2026-12-03T01:00:00Z")

        #expect(result.turns == 3)
        #expect(result.workMinutes == 12)
        guard case .conversationAway(let request) = service.requests.first else {
            Issue.record("預期送出 conversation.away")
            return
        }
        #expect(request.since == "2026-12-03T00:00:00Z")
        #expect(request.until == "2026-12-03T01:00:00Z")
    }

    @Test("workflow:送 transcript.workflow_run(父紀錄路徑、run_id、known_checksum),回結構化 run")
    func workflowRunRoundTrip() async throws {
        let run = HostServiceProtocol.WorkflowRun(name: "w", isRunning: true, phases: [], logs: [])
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .transcriptWorkflowRun(let request) = message else { return [] }
            return [.transcriptWorkflowRunResult(.init(requestId: request.requestId, kind: .journal, checksum: "c1", run: run))]
        }

        let result = try await Self.connection(over: service).readWorkflowRun(
            sessionFolder: Self.folder, runID: "run_1", knownChecksum: "c0")

        #expect(result.run == run)
        guard case .transcriptWorkflowRun(let request) = service.requests.first else {
            Issue.record("預期送出 transcript.workflow_run")
            return
        }
        #expect(request.path == Self.path)
        #expect(request.runId == "run_1")
        #expect(request.knownChecksum == "c0")
    }

    @Test("主機回 transcript_not_allowed 時是 invalidReference(對話紀錄不是這條連線定位的)")
    func notAllowedMapsToInvalidReference() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationOlder(let request) = message else { return [] }
            return [.errorMessage(.init(requestId: request.requestId, code: .transcriptNotAllowed, message: "no"))]
        }

        await #expect(throws: TranscriptReadError.invalidReference) {
            _ = try await Self.connection(over: service).readOlderConversation(path: Self.path, cursor: "x", limit: 10, maxBytes: nil)
        }
    }
    @Test("readWorkflow:結構化 run 轉成 app 的 WorkflowRun,checksum 原樣記下")
    func readWorkflowReturnsRun() async throws {
        let host = HostServiceProtocol.WorkflowRun(
            name: "w", isRunning: true,
            phases: [.init(title: "Check", agents: [.init(agentId: "a1", label: "links", state: .completed, activity: "WebFetch x")])], logs: ["hi"])
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .transcriptWorkflowRun(let request) = message else { return [] }
            return [.transcriptWorkflowRunResult(.init(requestId: request.requestId, kind: .run, checksum: "c1", run: host))]
        }

        let read = try await Self.connection(over: service).readWorkflow(sessionFolder: Self.folder, runID: "run_1", knownChecksum: nil)

        guard case .run(let checksum, let run) = read else {
            Issue.record("預期 run,實際 \(read)")
            return
        }
        #expect(checksum == "c1")
        #expect(run.name == "w")
        #expect(run.logs == ["hi"])
        #expect(run.agents.first?.agentID == "a1")
        #expect(run.agents.first?.state == .completed)
        #expect(run.agents.first?.activity == "WebFetch x")
    }

    @Test("readWorkflow:已知 checksum 原樣帶給主機;主機沒回內容就是 unchanged")
    func readWorkflowUnchanged() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .transcriptWorkflowRun(let request) = message else { return [] }
            return [.transcriptWorkflowRunResult(.init(requestId: request.requestId, kind: .journal, checksum: "c1"))]
        }

        let read = try await Self.connection(over: service).readWorkflow(sessionFolder: Self.folder, runID: "run_1", knownChecksum: "c1")

        #expect(read == .unchanged)
        guard case .transcriptWorkflowRun(let request) = service.requests.first else {
            Issue.record("預期送出 transcript.workflow_run")
            return
        }
        #expect(request.knownChecksum == "c1")
    }

    @Test("readWorkflow:主機認不得時帶原文,app 原樣交出")
    func readWorkflowUnrecognizedReturnsRawText() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .transcriptWorkflowRun(let request) = message else { return [] }
            return [.transcriptWorkflowRunResult(.init(requestId: request.requestId, kind: .run, checksum: "c9", content: "{\"status\":"))]
        }

        let read = try await Self.connection(over: service).readWorkflow(sessionFolder: Self.folder, runID: "run_1", knownChecksum: nil)

        #expect(read == .unrecognized(checksum: "c9", content: "{\"status\":"))
    }

    @Test("readWorkflow:主機服務沒有聊天通道時要求更新,不送 workflow 請求")
    func readWorkflowRequiresConversationChannel() async throws {
        let service = InMemoryHostService(features: []) { _ in [] }

        await #expect(throws: (any Error).self) {
            _ = try await Self.connection(over: service).readWorkflow(sessionFolder: Self.folder, runID: "run_1", knownChecksum: nil)
        }
        #expect(service.requests.isEmpty)
    }
}
