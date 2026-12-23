import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// herdr 變成可用後同一條連線直接可用(purrdr.host ADR-0040):不重撥,先前被拒的訂閱要重送(#1580)。
@MainActor
@Suite("herdr 好了:同一條連線重送訂閱")
struct HerdrReadyResubscribeTests {
    private final class Ready: Sendable {
        let value = Mutex(false)
    }

    private static func service(ready: Ready) -> InMemoryHostService {
        let service = InMemoryHostService(features: ["herdr_setup", "conversation_channel"]) { message in
            let isReady = ready.value.withLock { $0 }
            switch message {
            case .agentsList(let request):
                return [.agentsListResult(.init(requestId: request.requestId, snapshot: snapshot))]
            case .eventsSubscribe(let request):
                guard isReady else { return [refusal(request.requestId)] }
                return [.eventsSubscribeResult(.init(requestId: request.requestId, streamId: request.streamId))]
            case .transcriptLocate(let request):
                return [.transcriptLocateResult(.init(requestId: request.requestId, path: "/Users/demo/.claude/projects/p/\(sessionID).jsonl", size: 10))]
            case .conversationOpen(let request):
                guard isReady else { return [refusal(request.requestId)] }
                return [.conversationOpenResult(.init(
                    requestId: request.requestId, streamId: request.streamId,
                    page: .init(reset: true, messages: [], cursor: "c1", olderCursor: nil)))]
            default:
                return InMemoryHostService.rejectsUnhandled(message)
            }
        }
        service.setHerdrState(.notRunning)
        return service
    }

    private nonisolated static func refusal(_ requestID: String) -> HostServiceProtocol.ServerMessage {
        .errorMessage(.init(requestId: requestID, code: .herdrUnavailable, message: "no herdr", herdrState: .notRunning))
    }

    private nonisolated static let sessionID = "00000000-0000-0000-0000-000000000001"
    private nonisolated static let snapshot = HostSnapshot(
        version: "0.9.5", workspaces: [], agents: [Agent(paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: sessionID))])

    @Test("被拒過的事件訂閱在 retryNow 後於同一條連線重送")
    func eventSubscriptionIsResent() async throws {
        let ready = Ready()
        let service = Self.service(ready: ready)
        // 退避永遠不到時間,只有 retryNow 能叫醒。
        let updates = HostUpdates(client: HerdrClient(connection: service.connection()), sleep: { _ in try await suspendUntilCancelled() })
        let running = Task { await updates.run() }
        defer { running.cancel() }
        try #require(await pollUntil { updates.phase == .herdrNotReady(.notRunning) })
        #expect(service.requests(of: "events.subscribe").count == 1)

        ready.value.withLock { $0 = true }
        updates.retryNow()

        try #require(await pollUntil { service.requests(of: "events.subscribe").count == 2 })
        #expect(service.openCount == 1)
    }

    @Test("被拒過的聊天訂閱在下一次輪詢於同一條連線重送")
    func conversationOpenIsResent() async throws {
        let ready = Ready()
        let service = Self.service(ready: ready)
        let connection = service.connection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection),
            paneID: "w1:p1", knownSessionID: Self.sessionID, cache: InMemoryConversationCache(), sleep: RecordingSleeper().sleep)
        await model.poll()
        #expect(service.requests(of: "conversation.open").count == 1)

        ready.value.withLock { $0 = true }
        await model.poll()

        #expect(service.requests(of: "conversation.open").count == 2)
        #expect(service.openCount == 1)
    }
}
