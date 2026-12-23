import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// `agent.stop` 的 wire(#1577、purrdr.host#429)。
@Suite("HTTPS 主機的停止")
struct HTTPSAgentStopTests {
    private static func connection(_ service: FakeHostService, token: String = "token-ok") -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { token })
    }

    private static func start(features: [String], readOnly: Set<String> = []) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: "0.29.1")
        settings.features = features
        settings.readOnlyTokens = readOnly
        settings.validTokens.formUnion(readOnly)
        settings.usageReplies = ["agent.stop": [
            #"{"type":"agent.stop.result","target":"turn","outcome":"background_only","background_agents":2,"background_shells":1}"#
        ]]
        return try await FakeHostService.start(settings)
    }

    @Test("宣告 agent_stop:帶 pane、target、expected_session;回應轉成型別化的值")
    func stops() async throws {
        let service = try await Self.start(features: ["agent_stop"])
        defer { Task { await service.stop() } }

        let report = try await Self.connection(service).stopAgent(paneID: "w1:p1", target: .background, expecting: SendExpectation(session: "s1"))

        #expect(report == AgentStopReport(outcome: .backgroundOnly, backgroundAgents: 2, backgroundShells: 1))
        let sent = try #require(service.messages(ofType: "agent.stop").first)
        #expect(sent["pane_id"] as? String == "w1:p1")
        #expect(sent["target"] as? String == "background")
        #expect(sent["expected_session"] as? String == "s1")
    }

    @Test("沒宣告 agent_stop:丟需要更新主機服務,什麼都不送")
    func notAdvertised() async throws {
        let service = try await Self.start(features: [])
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.agentStop, installedVersion: "0.29.1")) {
            _ = try await Self.connection(service).stopAgent(paneID: "w1:p1", target: .turn, expecting: .none)
        }
        #expect(service.messages(ofType: "agent.stop").isEmpty)
    }

    @Test("握手就失敗(權杖被拒):請求沒送出,型別上分得出來")
    func handshakeFailureIsNotSent() async throws {
        let service = try await Self.start(features: ["agent_stop"])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service, token: "nope")

        await #expect(throws: RequestNotSentError.self) {
            _ = try await connection.stopAgent(paneID: "w1:p1", target: .turn, expecting: .none)
        }
        #expect(await PromptDelivery(client: HerdrClient(connection: connection)).stop(paneID: "w1:p1", session: nil) == .failed)
        #expect(service.messages(ofType: "agent.stop").isEmpty)
    }

    @Test("唯讀裝置:主機擋下")
    func readOnly() async throws {
        let service = try await Self.start(features: ["agent_stop"], readOnly: ["token-ro"])
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.readOnlyDevice) {
            _ = try await Self.connection(service, token: "token-ro").stopAgent(paneID: "w1:p1", target: .turn, expecting: .none)
        }
    }
}
