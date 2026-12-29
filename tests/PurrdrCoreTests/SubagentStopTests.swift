import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 只停一個背景子 Agent(#1722):結果對應、正式 HTTPS 連線沒有識別碼、Demo 主機的完整演出。
@Suite("只停一個背景子 Agent")
struct SubagentStopTests {
    @Test(
        "主機回報對應到結果;永遠不退回送按鍵",
        arguments: [
            (AgentStopReport.Outcome.stopped, SubagentStopOutcome.stopped),
            (.alreadyEnded, .alreadyEnded),
            (.nothingRunning, .alreadyEnded),
            (.targetChanged, .targetChanged),
            (.unsupported, .unsupported),
            (.notStopped, .unconfirmed),
            (.accepted, .unconfirmed),
            (.backgroundOnly, .unconfirmed),
            (.blocked, .needsAnswer),
            (.unreadable, .unreadable),
        ])
    func outcomes(report: AgentStopReport.Outcome, expected: SubagentStopOutcome) async {
        let connection = FakeHostConnection()
        await connection.stub(.agentStop, AgentStopReport(outcome: report))
        let delivery = PromptDelivery(client: HerdrClient(connection: connection), sleep: { _ in })

        #expect(await delivery.stopSubagent(paneID: "w1:p1", stopID: "a", session: "s1") == expected)
        #expect(await connection.typedCalls == ["stopAgent w1:p1 subagent:a"])
    }

    @Test(
        "錯誤:沒送出、唯讀、對話已換、主機太舊、送出後沒回覆",
        arguments: [
            (HostServiceError.paneChanged, SubagentStopOutcome.conversationChanged),
            (.readOnlyDevice, .readOnly),
            (.hostServiceUpdateRequired(.agentStop, installedVersion: nil), .hostServiceOutdated),
            (.unsupported("agent.stop"), .hostServiceOutdated),
            (.connectionLost, .unconfirmed),
        ])
    func failures(error: HostServiceError, expected: SubagentStopOutcome) async {
        let connection = FakeHostConnection()
        await connection.stub(.agentStop, failure: error)
        let delivery = PromptDelivery(client: HerdrClient(connection: connection), sleep: { _ in })

        #expect(await delivery.stopSubagent(paneID: "w1:p1", stopID: "a", session: nil) == expected)
        #expect(await connection.typedCalls.count == 1, "不自動再送")
    }

    @Test("正式 HTTPS 連線:清單沒有識別碼,指定一個停止會拒絕且什麼都不送")
    func productionConnectionHasNoStopID() async throws {
        let wire = try JSONDecoder().decode(
            HostServiceProtocol.PaneScreenStateResult.self,
            from: Data(#"{"type":"pane.screen_state.result","request_id":"1","agent":"claude","agents_pane":{"state":"found","rows":[{"state":"running","kind":"fork","task":"t","elapsed_seconds":1}]}}"#.utf8))
        #expect(ReportedScreenState(wire).agentsPane?.value?.rows.map(\.stopID) == [nil])

        var settings = FakeHostService.Settings(hostServiceVersion: "0.29.1")
        settings.features = ["agent_stop"]
        let service = try await FakeHostService.start(settings)
        defer { Task { await service.stop() } }
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.agentStop, installedVersion: "0.29.1")) {
            _ = try await connection.stopAgent(paneID: "w1:p1", target: .subagent(id: "a"), expecting: .none)
        }
        #expect(service.messages(ofType: "agent.stop").isEmpty)
    }

    @Test("Demo 主機:預設情境送出「ask subagents」就有兩個可單獨停的背景子 Agent")
    func demoPromptStartsSubagents() async throws {
        let host = DemoHost(sleep: { _ in })
        let connection = HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })

        _ = try await connection.sendPrompt(target: "w1:p1", text: "ask subagents", wait: nil, expecting: .none)

        let rows = try await Self.rows(connection)
        #expect(rows.compactMap(\.stopID).count == 2)
        let first = try #require(rows.first?.stopID)
        #expect(try await connection.stopAgent(paneID: "w1:p1", target: .subagent(id: first), expecting: .none).outcome == .stopped)
        #expect(try await Self.rows(connection).count == 1)
    }

    private static func demo() -> (DemoHost, HTTPSHostConnection) {
        let host = DemoHost(scenario: .backgroundAgents, sleep: { _ in })
        return (host, HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" }))
    }

    private static func rows(_ connection: HTTPSHostConnection) async throws -> [ReportedAgentsPane.Row] {
        try await connection.paneScreenState(paneID: "w1:p1", want: [.agentsPane]).agentsPane?.value?.rows ?? []
    }

    @Test("Demo 主機:只停指定的那一個,另一個照跑;第一次沒確認停下;已經停掉的回已經不在")
    func demoStopsOne() async throws {
        let (_, connection) = Self.demo()
        let before = try await Self.rows(connection)
        #expect(before.count == 2)
        let first = try #require(before.first?.stopID), second = try #require(before.last?.stopID)

        func stop(_ id: String) async throws -> AgentStopReport.Outcome {
            try await connection.stopAgent(paneID: "w1:p1", target: .subagent(id: id), expecting: .none).outcome
        }
        #expect(try await stop(first) == .stopped)
        #expect(try await Self.rows(connection).map(\.stopID) == [second])
        #expect(try await stop(first) == .alreadyEnded)
        // 停止全部只算還在跑的。
        #expect(try await connection.stopAgent(paneID: "w1:p1", target: .turn, expecting: .none).backgroundAgents == 1)
        #expect(try await stop(second) == .notStopped)
        #expect(try await Self.rows(connection).map(\.stopID) == [second])
        #expect(try await stop(second) == .stopped)
        #expect(try await Self.rows(connection).isEmpty)
    }
}
