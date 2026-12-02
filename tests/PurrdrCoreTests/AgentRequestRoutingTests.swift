import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import Testing

/// Claude hooks 與 Agent 請求新訊息只做路由(#754 之前不實作行為)。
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
}
