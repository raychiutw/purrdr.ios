import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 列表預覽、subagent、離開摘要改走 conversation.*(#823):主機算好,app 只解碼、不讀原始對話紀錄。
@Suite("聊天通道:預覽、subagent、離開摘要", .timeLimit(.minutes(1)))
struct ConversationPreviewReadingTests {
    static let folder = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000001"
    static let path = folder + ".jsonl"
    static let features = ["conversation_channel"]

    private static func connection(over service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    private static func request(key: String = "w1:p1", knownVersion: PreviewVersion? = nil) -> PreviewRequest {
        var request = PreviewRequest(key: key, sessionID: "00000000-0000-0000-0000-000000000001", cwd: "/Users/demo/p")
        request.knownVersion = knownVersion
        return request
    }

    /// 定位回固定路徑、預覽回 `previews`(依請求)。
    private static func host(
        previews: @escaping @Sendable (HostServiceProtocol.ConversationPreviews) -> [HostServiceProtocol.ConversationPreview]
    ) -> InMemoryHostService {
        InMemoryHostService(features: features) { message in
            switch message {
            case .transcriptLocate(let locate):
                [.transcriptLocateResult(.init(requestId: locate.requestId, path: path, size: 100))]
            case .conversationPreviews(let request):
                [.conversationPreviewsResult(.init(requestId: request.requestId, previews: previews(request)))]
            default:
                []
            }
        }
    }

    private static func previewRequests(_ service: InMemoryHostService) -> [HostServiceProtocol.ConversationPreviews] {
        service.requests.compactMap { if case .conversationPreviews(let request) = $0 { request } else { nil } }
    }

    @Test("預覽:送 conversation.previews(不送 transcript.previews),主機算好的文字、時間、進度原樣成為預覽")
    func previewsComeFromConversationChannel() async throws {
        let progress = HostServiceProtocol.ConversationProgress(
            context: .init(tokens: 50_000, limit: 200_000), todos: [.init(text: "寫測試", status: "in_progress"), .init(text: "收尾", status: "pending")])
        let service = Self.host { request in
            request.entries.map {
                .init(key: $0.key, change: .whole, version: "v1", text: "標籤整理好了", date: "2025-12-03T01:02:03.000Z", isFromUser: false, progress: progress)
            }
        }
        let reader = TranscriptReader(connection: Self.connection(over: service))

        let readings = try await reader.previewReadings(of: [Self.request()])

        let reading = try #require(readings["w1:p1"])
        #expect(reading.version == PreviewVersion("v1"))
        let preview = try #require(reading.preview)
        #expect(preview.text == "標籤整理好了")
        #expect(preview.isFromUser == false)
        #expect(preview.date == Date(timeIntervalSince1970: 1_764_723_723))
        #expect(preview.progress?.contextPercent == 25)
        #expect(preview.progress?.todos == [.init(text: "寫測試", status: .inProgress), .init(text: "收尾", status: .pending)])
        #expect(!service.requests.contains { if case .transcriptPreviews = $0 { true } else { false } })
    }

    @Test("預覽:帶已知版本,沒變時只回 unchanged(沒有預覽),路徑不重新定位")
    func unchangedPreviewKeepsVersionAndSkipsLocate() async throws {
        let service = Self.host { request in
            request.entries.map {
                let isKnown = $0.knownVersion == "v1"
                return .init(key: $0.key, change: isKnown ? .unchanged : .whole, version: "v1", text: isKnown ? nil : "你好")
            }
        }
        let reader = TranscriptReader(connection: Self.connection(over: service))

        _ = try await reader.previewReadings(of: [Self.request()])
        let second = try await reader.previewReadings(of: [Self.request(knownVersion: PreviewVersion("v1"))])

        let reading = try #require(second["w1:p1"])
        #expect(reading.preview == nil)
        #expect(reading.version == PreviewVersion("v1"))
        #expect(Self.previewRequests(service).last?.entries.first?.knownVersion == "v1")
        let locates = service.requests.filter { if case .transcriptLocate = $0 { true } else { false } }
        #expect(locates.count == 1)
    }

    @Test("預覽:主機沒有回的對話算讀過但沒有預覽(同舊行為)")
    func missingConversationIsReadWithoutPreview() async throws {
        let service = Self.host { _ in [] }
        let reader = TranscriptReader(connection: Self.connection(over: service))

        let readings = try await reader.previewReadings(of: [Self.request()])

        let reading = try #require(readings["w1:p1"])
        #expect(reading.preview == nil)
    }

    @Test("預覽:包在 ChatRoutedHostConnection 裡也找得到聊天通道(走 chat)")
    func chatRoutedConnectionResolvesChatChannel() async throws {
        let chatService = Self.host { request in request.entries.map { .init(key: $0.key, change: .whole, version: "v1", text: "從 chat 來") } }
        let baseService = InMemoryHostService(features: []) { _ in [] }
        let routed = ChatRoutedHostConnection(base: Self.connection(over: baseService), chat: Self.connection(over: chatService))
        let reader = TranscriptReader(connection: routed)

        let readings = try await reader.previewReadings(of: [Self.request()])

        #expect(readings["w1:p1"]?.preview?.text == "從 chat 來")
        #expect(!Self.previewRequests(chatService).isEmpty)
    }

    @Test("subagent:回路徑與父紀錄的委派訊息(任務通知讓卡片變完成),checksum 相同時沒有訊息")
    func subagentReadReturnsPathAndDecodedMessages() async throws {
        let subagentPath = Self.folder + "/subagents/agent-1.jsonl"
        let delegation = #"{"id":"m1","role":"assistant","date":"2026-12-03T01:00:00.000Z","isSidechain":false,"parts":[{"type":"delegation","kind":"subagent","callId":"toolu_1","title":"查資料","isBackground":true}]}"#
        let notification = #"{"id":"m2","role":"user","isSidechain":false,"parts":[{"type":"taskNotification","callId":"toolu_1","taskId":"a1","status":"completed","summary":"完成","result":"結果"}]}"#
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationSubagent(let request) = message else { return [] }
            return [.conversationSubagentResult(.init(
                requestId: request.requestId, subagentPath: subagentPath, checksum: "s1",
                messages: request.knownChecksum == "s1" ? nil : [delegation, notification]))]
        }
        let reader = TranscriptReader(connection: Self.connection(over: service))

        let first = try #require(try await reader.subagent(parentTranscript: Self.path, callID: "toolu_1", agentID: nil, knownChecksum: nil))
        let second = try #require(try await reader.subagent(parentTranscript: Self.path, callID: "toolu_1", agentID: nil, knownChecksum: "s1"))

        #expect(first.path == subagentPath)
        #expect(first.checksum == "s1")
        let items = Conversation.items(from: try #require(first.messages))
        let cards = items.compactMap { item -> SubagentCard? in if case .subagent(let card) = item { card } else { nil } }
        #expect(cards.map(\.status) == [.completed])
        #expect(cards.first?.callID == "toolu_1")
        #expect(second.messages == nil)
    }

    @Test("subagent:主機還沒有 subagent 檔案時路徑是 nil")
    func subagentPathIsNilBeforeItStarts() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationSubagent(let request) = message else { return [] }
            return [.conversationSubagentResult(.init(requestId: request.requestId, checksum: "s0", messages: []))]
        }
        let reader = TranscriptReader(connection: Self.connection(over: service))

        let read = try #require(try await reader.subagent(parentTranscript: Self.path, callID: "toolu_1", agentID: "a1", knownChecksum: nil))

        #expect(read.path == nil)
    }

    @Test("subagent:不安全的呼叫 id 不送訊息")
    func unsafeCallIDIsRejected() async throws {
        let service = InMemoryHostService(features: Self.features) { _ in [] }
        let reader = TranscriptReader(connection: Self.connection(over: service))

        await #expect(throws: TranscriptReadError.invalidReference) {
            _ = try await reader.subagent(parentTranscript: Self.path, callID: "a b;rm", agentID: nil, knownChecksum: nil)
        }
        #expect(service.requests.isEmpty)
    }

    @Test("離開摘要:since 與 until 以 UTC 毫秒 RFC 3339 送出,回主機算好的輪數與工作分鐘")
    func awayDigestSendsTimestampsAndReturnsHostNumbers() async throws {
        let service = InMemoryHostService(features: Self.features) { message in
            guard case .conversationAway(let request) = message else { return [] }
            return [.conversationAwayResult(.init(requestId: request.requestId, turns: 3, workMinutes: 12))]
        }
        let reader = TranscriptReader(connection: Self.connection(over: service))
        let since = Date(timeIntervalSince1970: 1_764_723_723)

        let digest = try #require(try await reader.awayDigest(path: Self.path, since: since, until: since.addingTimeInterval(3600)))

        #expect(digest == AwayDigest(turns: 3, workMinutes: 12))
        guard case .conversationAway(let request) = service.requests.first else {
            Issue.record("預期送出 conversation.away")
            return
        }
        #expect(request.since == "2025-12-03T01:02:03.000Z")
        #expect(request.until == "2025-12-03T02:02:03.000Z")
    }

    @Test("沒有聊天通道的連線:預覽、subagent、離開摘要都要求更新主機服務,不退回舊讀法")
    func connectionWithoutChannelRequiresHostServiceUpdate() async throws {
        let reader = TranscriptReader(connection: FailingHostConnection(error: TranscriptReadError.absent))

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.conversationChannel, installedVersion: nil)) {
            _ = try await reader.previewReadings(of: [Self.request()])
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.conversationChannel, installedVersion: nil)) {
            _ = try await reader.subagent(parentTranscript: Self.path, callID: "toolu_1", agentID: nil, knownChecksum: nil)
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.conversationChannel, installedVersion: nil)) {
            _ = try await reader.awayDigest(path: Self.path, since: Date(), until: Date())
        }
    }

    @Test("共用案例:預覽 7 案的 text、date、is_from_user 成為預覽;離開摘要 4 案的輪數與分鐘成為 AwayDigest")
    func sharedCasesMapToAppValues() throws {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/conversation-state-cases.json")
        let cases = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let previewCases = try #require(cases["preview"] as? [[String: Any]])
        #expect(previewCases.count == 7)
        for previewCase in previewCases {
            let expected = previewCase["expected"] as? [String: Any] ?? [:]
            let wire: [String: Any] = ["key": "k", "change": "whole", "version": "v"].merging(expected) { _, new in new }
            let data = try JSONSerialization.data(withJSONObject: wire)
            let decoded = try JSONDecoder().decode(HostServiceProtocol.ConversationPreview.self, from: data)
            let reading = decoded.reading
            let name = previewCase["name"] as? String ?? ""
            if let text = expected["text"] as? String {
                #expect(reading.preview?.text == text, "\(name)")
                #expect(reading.preview?.isFromUser == (expected["is_from_user"] as? Bool ?? false), "\(name)")
                #expect((reading.preview?.date != nil) == (expected["date"] is String), "\(name)")
            } else {
                #expect(reading.preview == nil, "\(name)")
            }
        }
        let awayCases = try #require(cases["away"] as? [[String: Any]])
        #expect(awayCases.count == 4)
        for awayCase in awayCases {
            let result = HostServiceProtocol.ConversationAwayResult(
                requestId: "r", turns: awayCase["turns"] as? Int ?? -1, workMinutes: awayCase["work_minutes"] as? Int ?? -1)
            #expect(result.digest == AwayDigest(turns: awayCase["turns"] as? Int ?? -1, workMinutes: awayCase["work_minutes"] as? Int ?? -1))
        }
    }
}
