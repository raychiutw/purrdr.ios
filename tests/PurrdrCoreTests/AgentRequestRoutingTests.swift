import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import Testing

/// 主機服務 0.19.0 新訊息(Claude hooks、Agent 請求、提問、主題)只做路由,行為由各自的票實作。
@Suite("Agent 請求新訊息的路由")
struct AgentRequestRoutingTests {
    static func server(_ name: String) throws -> HostServiceProtocol.ServerMessage {
        try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: HostServiceProtocolExampleTests.example(name))
    }

    @Test("各 result 訊息的 requestID 是它的 request_id", arguments: [
        ("server.claude-hooks-status-result.json", "r-ch-1"),
        ("server.claude-hooks-install-result.json", "r-ch-2"),
        ("server.claude-hooks-remove-result.json", "r-ch-3"),
        ("server.agent-requests-subscribe-result.json", "r-ar-1"),
        ("server.agent-requests-unsubscribe-result.json", "r-ar-2"),
        ("server.permission-answer-result.json", "r-ar-3"),
        ("server.question-answer-result.json", "r-q-1"),
        ("server.question-answer-result-answered-elsewhere.json", "r-q-3"),
        ("server.question-answer-result-leftover-input.json", "r-q-4"),
        ("server.herdr-theme-read-result.json", "r-ht-1"),
        ("server.herdr-theme-read-result-unchanged.json", "r-ht-2"),
        ("server.herdr-theme-read-result-missing.json", "r-ht-3"),
        ("server.theme-reference-status-result.json", "r-tr-1"),
        ("server.theme-reference-install-result.json", "r-tr-2"),
        ("server.theme-reference-remove-result.json", "r-tr-3"),
    ])
    func resultCarriesRequestID(example: String, expectedRequestID: String) throws {
        let message = try Self.server(example)

        #expect(message.requestID == expectedRequestID)
        #expect(message.streamID == nil)
    }

    @Test("agent_request.opened 與 closed 是串流上的推送:有串流識別碼、沒有請求識別碼")
    func pushEventsRouteByStream() throws {
        let opened = try Self.server("server.agent-request-opened.json")
        let closed = try Self.server("server.agent-request-closed.json")

        #expect(opened.streamID == "requests-1")
        #expect(opened.requestID == nil)
        #expect(closed.streamID == "requests-1")
        #expect(closed.requestID == nil)
        #expect(!opened.endsStream)
        #expect(!closed.endsStream)
    }

    @Test("提問的 agent_request.opened 依串流識別碼路由", arguments: [
        "server.agent-request-opened-question.json",
        "server.agent-request-opened-question-antigravity.json",
        "server.agent-request-opened-question-terminal-only.json",
    ])
    func questionOpenedRoutesByStream(example: String) throws {
        let opened = try Self.server(example)

        #expect(opened.streamID == "requests-2")
        #expect(opened.requestID == nil)
    }
}
