import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機的「需要你」情境(行為規格 F21):題目與選項是主機送來的結構化請求(ADR-0037),
/// 畫面上沒有選單;狀態變化走正式的主機服務協定。
@Suite("Demo 主機:回答需要你", .timeLimit(.minutes(1)))
struct DemoAnswerTests {
    private func makeConnection() -> HTTPSHostConnection {
        HTTPSHostConnection(transport: DemoHostServiceTransport(host: DemoHost(sleep: { _ in })), deviceToken: { "demo-device-token" })
    }

    static func status(_ paneID: String, on connection: HTTPSHostConnection) async throws -> AgentStatus? {
        try await connection.readSnapshot().agents.first { $0.paneID == paneID }?.status
    }

    private static func nextOpened(_ updates: inout AsyncThrowingStream<AgentRequestUpdate, any Error>.AsyncIterator) async throws -> HostServiceProtocol.AgentRequest {
        guard case .opened(let request)? = try await updates.next() else { throw HostServiceError.unexpectedResponse }
        return request
    }

    @Test("握手宣告 screen_requests(Demo 的請求是主機判讀的形狀)")
    func advertisesScreenRequests() async throws {
        #expect(try await makeConnection().hostFeatures().contains("screen_requests"))
    }

    @Test("weather-app 卡在 Bash 權限:答了請求就不再 blocked(不經任何按鍵)")
    func bashPermissionResolvesAfterAnswer() async throws {
        let connection = makeConnection()
        #expect(try await Self.status("w2:p1", on: connection) == .blocked)

        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        guard case .snapshot(let pending)? = try await updates.next() else { throw HostServiceError.unexpectedResponse }
        let request = try #require(pending.first { $0.paneId == "w2:p1" })
        _ = try await connection.answerPermission(agentRequestID: request.agentRequestId, choice: .allowOnce)

        #expect(try await Self.status("w2:p1", on: connection) == .done)
    }

    @Test("pane.read 的畫面上沒有選單:「需要你」不再由畫面讀出")
    func screenHasNoPrompt() async throws {
        let host = DemoHost()
        let screen = try await HerdrClient(channel: host).readPane(paneID: "w2:p1")

        #expect(!screen.contains("Do you want to proceed?"))
        #expect(!screen.contains("❯ 1."))
    }

    @Test("觸發語「ask terminal」:畫面來源的提問帶 terminal_only,狀態是 blocked,答不掉")
    func askTerminalIsTerminalOnly() async throws {
        let connection = makeConnection()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        _ = try await updates.next()

        _ = try await connection.sendPrompt(target: "w1:p1", text: "ask terminal", wait: nil, expecting: .none)

        let request = try await Self.nextOpened(&updates)
        #expect(request.kind == .question)
        #expect(request.source == .screen)
        #expect(request.question?.terminalOnly == true)
        #expect(UnknownInterpretation.kinds(in: [request]) == [.screenRequest])
        #expect(try await Self.status("w1:p1", on: connection) == .blocked)
    }

    @Test("觸發語「trust」:畫面來源的核准(No, exit 是拒絕、Yes 是允許),狀態仍是完成、prompt 被拒絕;答了恢復")
    func trustScenario() async throws {
        let connection = makeConnection()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        _ = try await updates.next()
        _ = try await connection.sendPrompt(target: "w1:p1", text: "trust", wait: nil, expecting: .none)

        let request = try await Self.nextOpened(&updates)
        let permission = try #require(request.permission)
        #expect(request.source == .screen)
        #expect(permission.options.map(\.semantic) == [.deny, .allow])
        #expect(permission.extraOptions(source: request.source).isEmpty, "固定的「允許一次」「拒絕」已涵蓋兩個選項")
        #expect(try await Self.status("w1:p1", on: connection) == .done)

        _ = try await connection.answerPermission(agentRequestID: request.agentRequestId, choice: .allowOnce)

        #expect(try await Self.status("w1:p1", on: connection) == .done)
    }
}
