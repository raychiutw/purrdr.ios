import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 停止改由主機判斷(`agent.stop`,#1577):app 不自己送 Esc,只依主機回報;舊主機維持原本送 Esc。
@Suite("停止:主機判斷")
struct AgentStopDeliveryTests {
    private static let paneID = "w1:pA"

    private static func host(_ report: AgentStopReport) async -> FakeHostConnection {
        let connection = FakeHostConnection()
        await connection.setAdvertisedFeatures([.agentStop])
        await connection.stub(.agentStop, report)
        return connection
    }

    private static func delivery(_ connection: FakeHostConnection) -> PromptDelivery {
        PromptDelivery(client: HerdrClient(connection: connection), sleep: RecordingSleeper { $0 == .milliseconds(500) }.sleep)
    }

    private static func keys(_ connection: FakeHostConnection) async -> [String] {
        await connection.requests.filter { $0.contains("send_keys") }
    }

    @Test(
        "停主回合:只照主機的結果回報,app 一個按鍵都不送",
        arguments: [
            (AgentStopReport(outcome: .stopped), StopOutcome.stopped(.idle)),
            (AgentStopReport(outcome: .stopped, backgroundAgents: 1, backgroundShells: 2), .stoppedWithRemaining(agents: 1, shells: 2)),
            (AgentStopReport(outcome: .stopped, backgroundShells: 1), .stoppedWithRemaining(agents: 0, shells: 1)),
            (AgentStopReport(outcome: .backgroundOnly, backgroundAgents: 2, backgroundShells: 1), .backgroundOnly(agents: 2, shells: 1)),
            (AgentStopReport(outcome: .nothingRunning, backgroundShells: 1), .nothingRunning(shells: 1)),
            (AgentStopReport(outcome: .blocked), .needsAnswer),
            (AgentStopReport(outcome: .notStopped), .stillWorking),
        ])
    func turn(report: AgentStopReport, expected: StopOutcome) async {
        let connection = await Self.host(report)

        let outcome = await Self.delivery(connection).stop(paneID: Self.paneID, session: "s1")

        #expect(outcome == expected)
        #expect(await Self.keys(connection).isEmpty)
        #expect(await connection.typedCalls == ["stopAgent w1:pA turn"])
    }

    @Test(
        "停背景子代理:沒停成照實回報,不當成已停止",
        arguments: [
            (AgentStopReport(outcome: .stopped), StopOutcome.stopped(.idle)),
            (AgentStopReport(outcome: .stopped, backgroundShells: 1), .stoppedWithRemaining(agents: 0, shells: 1)),
            (AgentStopReport(outcome: .notStopped, backgroundAgents: 2), .backgroundStillRunning(agents: 2)),
            (AgentStopReport(outcome: .unsupported), .failed),
            (AgentStopReport(outcome: .unreadable), .unreadable),
        ])
    func background(report: AgentStopReport, expected: StopOutcome) async {
        let connection = await Self.host(report)

        let outcome = await Self.delivery(connection).stop(paneID: Self.paneID, target: .background, session: nil)

        #expect(outcome == expected)
        #expect(await Self.keys(connection).isEmpty)
    }

    @Test("帶上 app 看到的 session;主機回對話已變更:什麼都沒送")
    func expectedSession() async {
        let connection = FakeHostConnection()
        await connection.setAdvertisedFeatures([.agentStop])
        await connection.setChecksSendExpectations(true)
        await connection.stub(.agentStop, failure: HostServiceError.paneChanged)

        #expect(await Self.delivery(connection).stop(paneID: Self.paneID, session: "s1") == .conversationChanged)
        let request = await connection.requests.first { $0.contains("agent.stop") }
        #expect(request?.contains(#""expected_session":"s1""#) == true)
        #expect(await Self.keys(connection).isEmpty)
    }

    @Test(
        "送出後斷線或沒有回應:不知道停了沒;主機拒絕(唯讀):送不出去",
        arguments: [(HostServiceError.connectionLost, StopOutcome.unconfirmed), (.readOnlyDevice, .failed)])
    func errors(error: HostServiceError, expected: StopOutcome) async {
        let connection = FakeHostConnection()
        await connection.setAdvertisedFeatures([.agentStop])
        await connection.stub(.agentStop, failure: error)

        #expect(await Self.delivery(connection).stop(paneID: Self.paneID, session: nil) == expected)
        #expect(await Self.keys(connection).isEmpty)
    }

    @Test("握手就失敗、請求根本沒送出:送不出去(可再試),不是無法確認")
    func requestNotSent() async {
        let connection = await Self.host(AgentStopReport(outcome: .stopped))
        await connection.stub(.agentStop, AgentStopReport(outcome: .stopped))
        let failing = FakeHostConnection()
        await failing.setAdvertisedFeatures([.agentStop])
        await failing.stub(.agentStop, failure: RequestNotSentError(HostServiceError.unreachable))

        #expect(await Self.delivery(failing).stop(paneID: Self.paneID, session: nil) == .failed)
        #expect(await Self.keys(failing).isEmpty)
    }

    @Test(
        "主回合 unreadable:退回既有的 Esc 路徑(只在 working 時送一次,離開 working 才算停)",
        arguments: [("idle", StopOutcome.stopped(.idle)), ("working", .stillWorking)])
    func unreadableTurnFallsBack(after: String, expected: StopOutcome) async throws {
        let connection = await Self.host(AgentStopReport(outcome: .unreadable))
        await connection.expect(.snapshot, wire: try SnapshotWire.status(Self.paneID, "working"))
        await connection.stub(.sendKeys)
        for _ in 0..<6 { await connection.expect(.snapshot, wire: try SnapshotWire.status(Self.paneID, after)) }

        let outcome = await Self.delivery(connection).stop(paneID: Self.paneID, session: nil)

        #expect(outcome == expected)
        #expect(await Self.keys(connection).count == 1)
    }

    @Test(
        "舊主機(沒有 agent_stop)或這個 Agent 不由主機停(unsupported):照舊送一個 Esc",
        arguments: [false, true])
    func fallsBackToEsc(unsupported: Bool) async throws {
        let connection = FakeHostConnection()
        if unsupported {
            await connection.setAdvertisedFeatures([.agentStop])
            await connection.stub(.agentStop, AgentStopReport(outcome: .unsupported))
        } else {
            await connection.setAdvertisedFeatures([])
        }
        await connection.expect(.snapshot, wire: try SnapshotWire.status(Self.paneID, "working"))
        await connection.stub(.sendKeys)
        await connection.expect(.snapshot, wire: try SnapshotWire.status(Self.paneID, "idle"))

        let outcome = await Self.delivery(connection).stop(paneID: Self.paneID, session: nil)

        #expect(outcome == .stopped(.idle))
        #expect(await Self.keys(connection).count == 1)
    }
}

private enum SnapshotWire {
    static func status(_ paneID: String, _ status: String) throws -> Data {
        var response = try #require(try JSONSerialization.jsonObject(with: Fixtures.data("session.snapshot.ndjson")) as? [String: Any])
        SnapshotEdit.agent(paneID, in: &response) { $0["agent_status"] = status }
        return try JSONSerialization.data(withJSONObject: response)
    }
}
