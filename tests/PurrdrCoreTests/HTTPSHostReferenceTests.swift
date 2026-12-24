import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 不透明對話參照(#1600、purrdr.host#446)經 HTTPS 送出的樣子:`conversation` 欄位,不帶 `path`、不定位檔案。
@Suite("HTTPS 聊天通道:不透明參照")
struct HTTPSHostReferenceTests {
    static let path = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000001.jsonl"
    static let location = ConversationLocation.hostReference("opaque-ref")

    private static func connection(over service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    private static func host() -> InMemoryHostService {
        InMemoryHostService(features: ["conversation_channel"]) { message in
            switch message {
            case .conversationOpen(let request):
                [.conversationOpenResult(.init(requestId: request.requestId, streamId: request.streamId, page: .init(reset: true, messages: [])))]
            case .conversationOlder(let request):
                [.conversationOlderResult(.init(requestId: request.requestId, page: .init(reset: false, messages: [])))]
            case .transcriptLocate(let locate):
                [.transcriptLocateResult(.init(requestId: locate.requestId, path: path, size: 1))]
            case .conversationPreviews(let request):
                [.conversationPreviewsResult(.init(requestId: request.requestId, previews: request.entries.map {
                    .init(key: $0.key, change: .whole, version: "v1", text: "hi")
                }))]
            default:
                []
            }
        }
    }

    @Test("開啟與往前翻:只帶 conversation")
    func openAndOlderSendConversation() async throws {
        let service = Self.host()
        let connection = Self.connection(over: service)

        _ = try await connection.openConversation(Self.location, limit: 50, maxBytes: nil, cursor: "c")
        _ = try await connection.readOlderConversation(Self.location, cursor: "o", limit: 50, maxBytes: nil)

        var sent: [[String?]] = []
        for message in service.requests {
            if case .conversationOpen(let request) = message { sent.append([request.path, request.conversation, request.cursor]) }
            if case .conversationOlder(let request) = message { sent.append([request.path, request.conversation, request.cursor]) }
        }
        #expect(sent == [[nil, "opaque-ref", "c"], [nil, "opaque-ref", "o"]])
    }

    @Test("主機不認得參照:invalidReference,沒有東西可以重新定位")
    func unknownReferenceIsNotRelocated() async {
        let service = InMemoryHostService(features: ["conversation_channel"]) { message in
            guard case .conversationOlder(let request) = message else { return [] }
            return [.errorMessage(.init(requestId: request.requestId, code: .transcriptNotAllowed, message: "no"))]
        }

        await #expect(throws: TranscriptReadError.invalidReference) {
            _ = try await Self.connection(over: service).readOlderConversation(Self.location, cursor: "o", limit: 10, maxBytes: nil)
        }
        #expect(service.requests.count == 1)
    }

    @Test("讀對話時主機回來源無法使用:型別化錯誤,不是 herdr 的錯誤")
    func sourceUnavailableIsTyped() async {
        let service = InMemoryHostService(features: ["conversation_channel"]) { message in
            guard case .conversationOlder(let request) = message else { return [] }
            return [.errorMessage(.init(requestId: request.requestId, code: .agentSourceUnavailable, message: "not running"))]
        }

        await #expect(throws: HostServiceError.agentSourceUnavailable(message: "not running")) {
            _ = try await Self.connection(over: service).readOlderConversation(Self.location, cursor: "o", limit: 10, maxBytes: nil)
        }
    }

    @Test("預覽:一組丟錯時另一組的結果保留,丟錯的不在結果裡", arguments: [("other", "herdr"), ("herdr", "other")])
    func failedGroupKeepsTheOther(failing: String, kept: String) async throws {
        let service = InMemoryHostService(features: ["conversation_channel"]) { message in
            switch message {
            case .transcriptLocate(let locate):
                [.transcriptLocateResult(.init(requestId: locate.requestId, path: Self.path, size: 1))]
            case .conversationPreviews(let request) where request.entries.contains(where: { $0.key == failing }):
                [.errorMessage(.init(requestId: request.requestId, code: .agentSourceUnavailable, message: "no"))]
            case .conversationPreviews(let request):
                [.conversationPreviewsResult(.init(requestId: request.requestId, previews: request.entries.map {
                    .init(key: $0.key, change: .whole, version: "v1", text: "hi")
                }))]
            default:
                []
            }
        }
        let requests = [
            PreviewRequest(key: "herdr", sessionID: "00000000-0000-0000-0000-000000000001", cwd: "/Users/demo/p"),
            PreviewRequest(key: "other", target: TranscriptTarget(dialect: .claude, hostReference: "opaque-ref", key: .session("s2"))),
        ]

        let readings = try await TranscriptReader(connection: Self.connection(over: service)).previewReadings(of: requests)

        #expect(readings[kept]?.preview?.text == "hi")
        #expect(readings[failing]?.isFailed == true)
    }

    @Test("預覽:路徑與參照分兩個請求,參照不定位檔案")
    func previewsSplitByKind() async throws {
        let service = Self.host()
        let reader = TranscriptReader(connection: Self.connection(over: service))
        let requests = [
            PreviewRequest(key: "herdr", sessionID: "00000000-0000-0000-0000-000000000001", cwd: "/Users/demo/p"),
            PreviewRequest(key: "other", target: TranscriptTarget(dialect: .claude, hostReference: "opaque-ref", key: .session("s2"))),
        ]

        let readings = try await reader.previewReadings(of: requests)

        let sent = service.requests.compactMap { message -> [[String?]]? in
            if case .conversationPreviews(let request) = message { request.entries.map { [$0.key, $0.path, $0.conversation] } } else { nil }
        }
        #expect(sent == [[["herdr", Self.path, nil]], [["other", nil, "opaque-ref"]]])
        #expect(readings["herdr"]?.preview?.text == "hi")
        #expect(readings["other"]?.preview?.text == "hi")
        #expect(service.requests.filter { if case .transcriptLocate = $0 { true } else { false } }.count == 1)
    }
}
