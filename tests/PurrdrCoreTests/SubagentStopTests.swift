import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 只停一個背景子 Agent(#1722):結果對應、`agent.background`／`agent.stop` 的 wire、Demo 主機的完整演出。
@Suite("只停一個背景子 Agent")
struct SubagentStopTests {
    @Test(
        "主機回報對應到結果;永遠不退回送按鍵",
        arguments: [
            (AgentStopReport.Outcome.stopped, SubagentStopOutcome.stopped),
            (.alreadyEnded, .alreadyEnded),
            (.nothingRunning, .alreadyEnded),
            (.ambiguous, .ambiguous),
            (.inputNotEmpty, .inputNotEmpty),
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

        #expect(await delivery.stopSubagent(paneID: "w1:p1", agentID: "a", session: "s1") == SubagentStopResult(outcome: expected))
        #expect(await connection.typedCalls == ["stopAgent w1:p1 subagent:a"])
    }

    @Test(
        "錯誤:沒送出、唯讀、對話已換、主機太舊、送出後沒回覆",
        arguments: [
            (HostServiceError.paneChanged, SubagentStopOutcome.conversationChanged),
            (.readOnlyDevice, .readOnly),
            (.hostServiceUpdateRequired(.agentStopOne, installedVersion: nil), .hostServiceOutdated),
            (.unsupported("agent.stop"), .hostServiceOutdated),
            (.connectionLost, .unconfirmed),
        ])
    func failures(error: HostServiceError, expected: SubagentStopOutcome) async {
        let connection = FakeHostConnection()
        await connection.stub(.agentStop, failure: error)
        let delivery = PromptDelivery(client: HerdrClient(connection: connection), sleep: { _ in })

        #expect(await delivery.stopSubagent(paneID: "w1:p1", agentID: "a", session: nil).outcome == expected)
    }

    @Test("傳輸期限到或回應讀不懂:可能已經送到,結果不明,不說沒送出", arguments: [HerdrError.deadlineExceeded, .malformedResponse])
    func noReply(_ error: HerdrError) async {
        let connection = FakeHostConnection()
        await connection.stub(.agentStop, failure: error)
        let delivery = PromptDelivery(client: HerdrClient(connection: connection), sleep: { _ in })

        #expect(await delivery.stopSubagent(paneID: "w1:p1", agentID: "a", session: nil).outcome == .unconfirmed)
    }

    @Test("只停一個的期限只在傳輸這一層,比主機最長要花的時間長;到了主機還沒回是結果不明,只送一次")
    func stopOneDeadline() async throws {
        let service = InMemoryHostService(features: ["agent_stop", "agent_stop_one"], handler: InMemoryHostService.rejectsUnhandled)
        service.hold("agent.stop")
        let sleeper = RecordingSleeper { $0 == .seconds(150) }
        let connection = HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, sleep: sleeper.sleep)
        let delivery = PromptDelivery(client: HerdrClient(connection: connection), sleep: sleeper.sleep)

        let stopping = Task { await delivery.stopSubagent(paneID: "w1:p1", agentID: "a", session: nil) }
        try await waitUntil { await sleeper.requested.contains(.seconds(150)) }

        #expect(await stopping.value.outcome == .unconfirmed)
        #expect(service.requests.filter { if case .agentStop = $0 { true } else { false } }.count <= 1)
    }

    @Test(
        "停掉的那一個留下的背景指令與沒切回原本對話,照主機回報帶出來",
        arguments: [
            (#""leaves_shells":true,"background_shells":2"#, LeftCommands.count(2), false),
            (#""leaves_shells":true,"background_shells":0"#, nil, false),
            (#""leaves_shells":true"#, .unknown, false),
            (#""background_shells":3"#, nil, false),
            (#""is_left_on_agent":true"#, nil, true),
        ])
    func leftovers(fields: String, commands: LeftCommands?, isLeftOnAgent: Bool) throws {
        let wire = try JSONDecoder().decode(
            HostServiceProtocol.AgentStopResult.self,
            from: Data(#"{"type":"agent.stop.result","request_id":"1","target":"agent","outcome":"stopped",\#(fields)}"#.utf8))

        let report = AgentStopReport(wire)

        #expect(report.leftovers.commands == commands)
        #expect(report.leftovers.isLeftOnAgent == isLeftOnAgent)
    }

    @Test("清單列的識別:有 agent_id 用它;沒有的同名列彼此不衝突,前面少一列時其他列不變")
    func rowIdentity() {
        let agents: [BackgroundAgentList.Agent] = [
            .init(agentID: "a", name: "Review"), .init(name: "Review"), .init(agentID: "b", name: "Review"), .init(name: "Review"),
        ]
        let ids = BackgroundAgentList.rows(of: agents).map(\.id)

        #expect(Set(ids).count == 4)
        #expect(BackgroundAgentList.rows(of: Array(agents.dropFirst())).map(\.id) == Array(ids.dropFirst()))
    }

    // MARK: - wire

    private static func start(features: [String], replies: [String: String] = [:], readOnly: Set<String> = []) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: "0.29.1")
        settings.features = features
        settings.readOnlyTokens = readOnly
        settings.validTokens.formUnion(readOnly)
        settings.usageReplies = replies.mapValues { [$0] }
        return try await FakeHostService.start(settings)
    }

    private static func connection(_ service: FakeHostService, token: String = "token-ok") -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { token })
    }

    private static let listReply =
        #"{"type":"agent.background.result","can_stop_one":true,"agents":[{"agent_id":"a1","name":"Review tests","kind":"general-purpose"},{"name":"Check links"}]}"#

    @Test("agent.background:帶 pane;清單照主機給的,沒有 agent_id 的列不能單獨停")
    func listsBackgroundAgents() async throws {
        let service = try await Self.start(features: ["agent_stop", "agent_stop_one"], replies: ["agent.background": Self.listReply])
        defer { Task { await service.stop() } }

        let list = try await Self.connection(service).backgroundAgents(paneID: "w1:p1")

        #expect(list == BackgroundAgentList(canStopOne: true, agents: [
            .init(agentID: "a1", name: "Review tests", kind: "general-purpose"), .init(name: "Check links"),
        ]))
        #expect(service.messages(ofType: "agent.background").first?["pane_id"] as? String == "w1:p1")
    }

    @Test("唯讀裝置看得到清單,停不了")
    func readOnlyListsButCannotStop() async throws {
        let service = try await Self.start(
            features: ["agent_stop", "agent_stop_one"], replies: ["agent.background": Self.listReply], readOnly: ["token-ro"])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service, token: "token-ro")

        #expect(try await connection.backgroundAgents(paneID: "w1:p1").agents.count == 2)
        await #expect(throws: HostServiceError.readOnlyDevice) {
            _ = try await connection.stopAgent(paneID: "w1:p1", target: .subagent(id: "a1"), expecting: .none)
        }
    }

    @Test("讀不到對話紀錄:丟錯,不回空清單")
    func transcriptErrorThrows() async throws {
        let service = try await Self.start(
            features: ["agent_stop", "agent_stop_one"],
            replies: ["agent.background": #"{"type":"error","code":"transcript_unreadable","message":"x"}"#])
        defer { Task { await service.stop() } }

        await #expect(throws: TranscriptReadError.unreadable) {
            _ = try await Self.connection(service).backgroundAgents(paneID: "w1:p1")
        }
    }

    @Test("只停一個:target agent 帶 agent_id 與 expected_session")
    func stopsOneOnTheWire() async throws {
        let service = try await Self.start(
            features: ["agent_stop", "agent_stop_one"],
            replies: ["agent.stop": #"{"type":"agent.stop.result","target":"agent","outcome":"input_not_empty"}"#])
        defer { Task { await service.stop() } }

        let report = try await Self.connection(service).stopAgent(
            paneID: "w1:p1", target: .subagent(id: "a1"), expecting: SendExpectation(session: "s1"))

        #expect(report.outcome == .inputNotEmpty)
        let sent = try #require(service.messages(ofType: "agent.stop").first)
        #expect(sent["target"] as? String == "agent")
        #expect(sent["agent_id"] as? String == "a1")
        #expect(sent["expected_session"] as? String == "s1")
    }

    @Test("沒宣告 agent_stop_one:清單與停一個都不送任何訊息")
    func notAdvertised() async throws {
        let service = try await Self.start(features: ["agent_stop"])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.agentStopOne, installedVersion: "0.29.1")) {
            _ = try await connection.backgroundAgents(paneID: "w1:p1")
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.agentStopOne, installedVersion: "0.29.1")) {
            _ = try await connection.stopAgent(paneID: "w1:p1", target: .subagent(id: "a"), expecting: .none)
        }
        #expect(service.messages(ofType: "agent.stop").isEmpty)
        #expect(service.messages(ofType: "agent.background").isEmpty)
    }

    // MARK: - Demo 主機

    private static func demo(_ scenario: DemoHost.Scenario = .backgroundAgents) -> HTTPSHostConnection {
        let host = DemoHost(scenario: scenario, sleep: { _ in })
        return HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })
    }

    private static func ids(_ connection: HTTPSHostConnection) async throws -> [String] {
        try await connection.backgroundAgents(paneID: "w1:p1").agents.compactMap(\.agentID)
    }

    @Test("Demo 主機:只停指定的那一個,另一個照跑;第一次沒確認停下;已經停掉的回已經不在")
    func demoStopsOne() async throws {
        let connection = Self.demo()
        let before = try await Self.ids(connection)
        #expect(before.count == 2)
        let first = try #require(before.first), second = try #require(before.last)

        func stop(_ id: String) async throws -> AgentStopReport.Outcome {
            try await connection.stopAgent(paneID: "w1:p1", target: .subagent(id: id), expecting: .none).outcome
        }
        #expect(try await stop(first) == .stopped)
        #expect(try await Self.ids(connection) == [second])
        #expect(try await stop(first) == .alreadyEnded)
        // 停止全部只算還在跑的。
        #expect(try await connection.stopAgent(paneID: "w1:p1", target: .turn, expecting: .none).backgroundAgents == 1)
        #expect(try await stop(second) == .notStopped)
        #expect(try await Self.ids(connection) == [second])
        #expect(try await stop(second) == .stopped)
        #expect(try await Self.ids(connection).isEmpty)
    }
}
