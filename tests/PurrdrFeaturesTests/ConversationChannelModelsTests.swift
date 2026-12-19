import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Agent 列表預覽與離開摘要、subagent 卡改走聊天通道(#823):model 只用 conversation.* 的結果。
@MainActor
@Suite("Agent 列表與 subagent:走聊天通道")
struct ConversationChannelModelsTests {
    nonisolated static let path = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000001.jsonl"
    nonisolated static let features = ["conversation_channel"]

    private static func snapshot() async throws -> HostSnapshot {
        let seed = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        return try await HerdrClient(connection: seed.connection()).snapshot()
    }

    private static func listService(
        snapshot: HostSnapshot,
        away: @escaping @Sendable (HostServiceProtocol.ConversationAway) -> Int = { _ in 0 }
    ) -> InMemoryHostService {
        InMemoryHostService(herdrVersion: snapshot.version, features: features) { message in
            switch message {
            case .agentsList(let request):
                [.agentsListResult(.init(requestId: request.requestId, snapshot: snapshot))]
            case .transcriptLocate(let locate):
                [.transcriptLocateResult(.init(requestId: locate.requestId, path: path, size: 100))]
            case .conversationPreviews(let request):
                [.conversationPreviewsResult(.init(requestId: request.requestId, previews: request.entries.map {
                    .init(key: $0.key, change: .whole, version: "v1", text: "預覽 \($0.key)", date: "2026-12-03T01:02:03.000Z", isFromUser: false)
                }))]
            case .conversationAway(let request):
                [.conversationAwayResult(.init(requestId: request.requestId, turns: away(request), workMinutes: 7))]
            default:
                []
            }
        }
    }

    private static func previewRequests(_ service: InMemoryHostService) -> [HostServiceProtocol.ConversationPreviews] {
        service.requests.compactMap { if case .conversationPreviews(let request) = $0 { request } else { nil } }
    }

    @Test("列表預覽:用 conversation.previews 的文字;快照沒變時不再送預覽請求")
    func listPreviewsComeFromChannelAndAreNotRefetched() async throws {
        let service = Self.listService(snapshot: try await Self.snapshot())
        let connection = service.connection()
        let model = AgentListModel(client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection))

        await model.load()
        await model.load()

        #expect(model.previews["w1:p6"]?.text == "預覽 w1:p6")
        #expect(Self.previewRequests(service).count == 1, "第二次快照沒變:不重抓")
        #expect(!service.requests.contains { if case .transcriptPreviews = $0 { true } else { false } })
    }

    @Test("離開摘要:輪數由 conversation.away 取得(since 是上次開啟時間),不讀原始對話紀錄")
    func awayTurnsComeFromChannel() async throws {
        let service = Self.listService(snapshot: try await Self.snapshot(), away: { _ in 3 })
        let connection = service.connection()
        let model = AgentListModel(client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection))
        await model.load()
        let now = Date(timeIntervalSince1970: 1_764_723_723)
        let openedAt = now.addingTimeInterval(-3600)

        let turns = await model.awayTurns(paneID: "w1:p6", openedAt: openedAt, now: now)

        #expect(turns == 3)
        let aways = service.requests.compactMap { message -> HostServiceProtocol.ConversationAway? in
            if case .conversationAway(let request) = message { request } else { nil }
        }
        #expect(aways.map(\.since) == ["2025-12-03T00:02:03.000Z"])
        #expect(aways.map(\.until) == ["2025-12-03T01:02:03.000Z"])
        #expect(!service.requests.contains { if case .transcriptWindow = $0 { true } else { false } })
    }

    @Test("離開摘要:主機算出 0 輪或離開不到 15 分鐘都沒有輪數")
    func awayTurnsIsNilWithoutTurnsOrBadge() async throws {
        let service = Self.listService(snapshot: try await Self.snapshot(), away: { _ in 0 })
        let connection = service.connection()
        let model = AgentListModel(client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection))
        await model.load()
        let now = Date(timeIntervalSince1970: 1_764_723_723)

        #expect(await model.awayTurns(paneID: "w1:p6", openedAt: now.addingTimeInterval(-3600), now: now) == nil)
        let requestsBefore = service.requests.count
        #expect(await model.awayTurns(paneID: "w1:p6", openedAt: now.addingTimeInterval(-300), now: now) == nil)
        #expect(service.requests.count == requestsBefore, "不到 15 分鐘不送請求")
    }

    private nonisolated static let delegation = #"{"id":"m1","role":"assistant","isSidechain":false,"parts":[{"type":"delegation","kind":"subagent","callId":"toolu_1","title":"查資料"}]}"#
    private nonisolated static let notification = #"{"id":"m2","role":"user","isSidechain":false,"parts":[{"type":"taskNotification","callId":"toolu_1","taskId":"a1","status":"completed","summary":"完成"}]}"#

    @Test("subagent 卡:狀態由 conversation.subagent 的父紀錄訊息判斷,checksum 帶回,不送 transcript.subagent／delegation")
    func subagentStatusComesFromChannel() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationSubagent(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            if request.knownChecksum == nil {
                return [.conversationSubagentResult(.init(requestId: request.requestId, checksum: "s1", messages: [Self.delegation]))]
            }
            return [.conversationSubagentResult(.init(requestId: request.requestId, checksum: "s2", messages: [Self.delegation, Self.notification]))]
        }
        let card = try #require(
            Conversation.items(from: [Self.delegation].compactMap(JournalMessageDecoder.decode)).compactMap { item -> SubagentCard? in
                if case .subagent(let card) = item { card } else { nil }
            }.first)
        let model = SubagentModel(transcripts: TranscriptReader(connection: service.connection()), parentTranscript: Self.path, card: card)

        await model.poll()
        #expect(model.status == .running)
        #expect(model.phase == .starting, "主機還沒有 subagent 檔案")
        await model.checkEnd()

        #expect(model.status == .completed)
        let checksums = service.requests.compactMap { message -> String? in
            if case .conversationSubagent(let request) = message { request.knownChecksum ?? "-" } else { nil }
        }
        #expect(checksums == ["-", "s1"])
        #expect(!service.requests.contains { if case .transcriptSubagent = $0 { true } else { false } })
        #expect(!service.requests.contains { if case .transcriptDelegation = $0 { true } else { false } })
    }
}
