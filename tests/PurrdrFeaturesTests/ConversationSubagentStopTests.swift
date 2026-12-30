import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 只停一個背景子 Agent(#1722):停止識別碼由連線給,確認後才送;清單變了不停到別的;結果只照主機回報。
@MainActor
@Suite("對話:只停一個背景子 Agent")
struct ConversationSubagentStopTests {
    static func pane(_ rows: [(task: String, stopID: String?)]) -> ReportedScreenState {
        .claude(agentsPane: ReportedAgentsPane(rows: rows.enumerated().map { index, row in
            ReportedAgentsPane.Row(
                id: index, state: .running, kind: "general-purpose", task: row.task, elapsedSeconds: 10, tokens: nil, stopID: row.stopID)
        }))
    }

    private static let two: [(task: String, stopID: String?)] = [("Review tests", "a"), ("Check quoting", "b")]

    private static func working(
        _ rows: [(task: String, stopID: String?)] = two, reports: AgentStopReport...,
        sleeper: RecordingSleeper = RecordingSleeper()
    ) async -> (FakeHostConnection, ConversationModel) {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working", sleep: sleeper.sleep)
        await connection.setAdvertisedFeatures([.agentStop, .paneScreenState, .paneScreenAgentsStatus])
        await connection.setScreenState(pane(rows))
        for report in reports { await connection.stub(.agentStop, report) }
        await model.poll()
        return (connection, model)
    }

    private static func stops(_ connection: FakeHostConnection) async -> [String] {
        await connection.typedCalls.filter { $0.hasPrefix("stopAgent") }
    }

    /// 清單換成 `rows` 後再讀一次(工作中約每 6 秒才讀畫面,這裡以手動重新整理代替等待)。
    private static func replace(_ rows: [(task: String, stopID: String?)], _ connection: FakeHostConnection, _ model: ConversationModel) async {
        await connection.setScreenState(pane(rows))
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()
    }

    private static func row(_ model: ConversationModel, _ index: Int) throws -> ReportedAgentsPane.Row {
        try #require(model.agentsPane?.rows[index])
    }

    @Test("先確認、寫出是哪一個;確認後只停那一個,帶上 app 看到的 session")
    func confirmsThenStopsThatOne() async throws {
        let (connection, model) = await Self.working(reports: AgentStopReport(outcome: .stopped))

        model.requestSubagentStop(try Self.row(model, 1))

        #expect(model.subagentStopRequest?.task == "Check quoting")
        #expect(await Self.stops(connection).isEmpty)

        let task = model.acceptSubagentStop()
        #expect(model.subagentStopRequest == nil, "按下去就收掉確認,不等 Task")
        #expect(model.subagentStop?.outcome == nil, "停止中")
        await task?.value

        #expect(model.subagentStop?.outcome == .stopped)
        #expect(model.subagentStop?.request.task == "Check quoting")
        #expect(await Self.stops(connection) == ["stopAgent w1:p6 subagent:b"])
        #expect(await connection.requests.contains { $0.contains(ConversationSendExpectationTests.session) && $0.contains("agent.stop") })
        #expect(model.agentsPane?.rows.count == 2, "清單只照主機回報,不自己拿掉")
    }

    @Test("沒有識別碼的項目:不能單獨停")
    func rowWithoutIDCannotStop() async throws {
        let (connection, model) = await Self.working([("Review tests", nil)])

        model.requestSubagentStop(try Self.row(model, 0))

        #expect(model.subagentStopRequest == nil)
        #expect(model.acceptSubagentStop() == nil)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("取消就不停")
    func cancel() async throws {
        let (connection, model) = await Self.working()
        model.requestSubagentStop(try Self.row(model, 0))

        model.cancelSubagentStop()

        #expect(model.acceptSubagentStop() == nil)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("確認期間清單變了:那一個不在了就說明,不停別的")
    func targetGoneWhileConfirming() async throws {
        let (connection, model) = await Self.working()
        model.requestSubagentStop(try Self.row(model, 0))

        await Self.replace([("Check quoting", "b")], connection, model)
        await model.acceptSubagentStop()?.value

        #expect(model.subagentStop?.outcome == .alreadyEnded)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("確認期間清單讀不懂了:照實說讀不到,不說已經結束")
    func listUnreadableWhileConfirming() async throws {
        let (connection, model) = await Self.working()
        model.requestSubagentStop(try Self.row(model, 0))

        await connection.setScreenState(ReportedScreenState(agent: "claude", agentsPane: .unknown))
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()
        await model.acceptSubagentStop()?.value

        #expect(model.subagentStop?.outcome == .unreadable)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("確認期間同一個識別碼指到別的:什麼都不送")
    func targetChangedWhileConfirming() async throws {
        let (connection, model) = await Self.working()
        model.requestSubagentStop(try Self.row(model, 0))

        await Self.replace([("Write docs", "a")], connection, model)
        await model.acceptSubagentStop()?.value

        #expect(model.subagentStop?.outcome == .targetChanged)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("結果不明照實說,不自動再送")
    func unconfirmedIsNotResent() async throws {
        let (connection, model) = await Self.working(reports: AgentStopReport(outcome: .notStopped), AgentStopReport(outcome: .stopped))
        model.requestSubagentStop(try Self.row(model, 0))

        await model.acceptSubagentStop()?.value
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("working"))
        await model.poll()

        #expect(model.subagentStop?.outcome == .unconfirmed)
        #expect(await Self.stops(connection).count == 1)
        model.dismissSubagentStop()
        #expect(model.subagentStop == nil)
    }

    @Test("停止中連點與改點別的:只送一次,停止全部也不重疊")
    func doubleTapSendsOnce() async throws {
        let (connection, model) = await Self.working(reports: AgentStopReport(outcome: .stopped), AgentStopReport(outcome: .stopped))
        await connection.hold("agent.stop")
        model.requestSubagentStop(try Self.row(model, 0))
        let task = model.acceptSubagentStop()
        try await waitUntil { await connection.heldCount == 1 }

        #expect(model.acceptSubagentStop() == nil)
        model.requestSubagentStop(try Self.row(model, 1))
        #expect(model.subagentStopRequest == nil)
        model.dismissSubagentStop()
        #expect(model.subagentStop != nil, "停止中不能收掉")

        await connection.releaseHeld()
        await task?.value
        #expect(await Self.stops(connection).count == 1)
    }

    @Test("停一個進行中(含等主機回覆):停止全部與強制結束都不能送,輸入列仍是停用的停止鈕")
    func stopAllBlockedWhileStoppingOne() async throws {
        let (connection, model) = await Self.working(reports: AgentStopReport(outcome: .stopped), AgentStopReport(outcome: .stopped))
        await connection.hold("agent.stop")
        model.requestSubagentStop(try Self.row(model, 0))
        let task = model.acceptSubagentStop()
        try await waitUntil { await connection.heldCount == 1 }

        #expect(!model.canStop)
        #expect(!model.canForceQuit)
        #expect(model.composerActionMode == .stop, "停止鈕留在原位、停用")
        await model.stop()
        #expect(await Self.stops(connection).count == 1)

        await connection.releaseHeld()
        await task?.value
        #expect(model.canStop)
    }

    @Test("停止全部進行中:清單停用並說明,也不能確認停一個")
    func stopOneBlockedWhileStoppingAll() async throws {
        let (connection, model) = await Self.working(reports: AgentStopReport(outcome: .stopped), AgentStopReport(outcome: .stopped))
        model.requestSubagentStop(try Self.row(model, 0))
        await connection.hold("agent.stop")
        let stopping = Task { await model.stop() }
        try await waitUntil { await connection.heldCount == 1 }

        #expect(model.subagentStopLock == .stoppingAll)
        #expect(!model.canStopSubagent)
        #expect(model.acceptSubagentStop() == nil)
        #expect(await Self.stops(connection) == ["stopAgent w1:p6 turn"])

        await connection.releaseHeld()
        await stopping.value
        #expect(model.subagentStopLock == nil)
    }

    private static let otherSession = "00000000-0000-0000-0000-0000000000cc"

    /// 換了 session 之後讀一次;`pane` 是新對話的窗格。
    private static func switchSession(
        _ pane: [(task: String, stopID: String?)], _ connection: FakeHostConnection, _ model: ConversationModel
    ) async {
        await connection.setScreenState(Self.pane(pane))
        await connection.expect(.snapshot, wire: Fixtures.modifiedLine("session.snapshot.ndjson") {
            SnapshotEdit.agent(ConversationSendExpectationTests.paneID, in: &$0) {
                $0["agent_status"] = "working"
                $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": otherSession]
            }
        })
        await model.poll()
    }

    @Test("確認期間換了 session:不送,說明對象已變")
    func sessionChangedWhileConfirming() async throws {
        let (connection, model) = await Self.working()
        model.requestSubagentStop(try Self.row(model, 0))

        await Self.switchSession(Self.two, connection, model)
        await model.acceptSubagentStop()?.value

        #expect(model.subagentStop?.outcome == .targetChanged)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("確認期間換了閒置的 session:說明留著,之後的輪詢不清掉")
    func targetChangedNoticeStaysOnIdleSession() async throws {
        let (connection, model) = await Self.working()
        // Agent 先閒置下來,清單還在;之後才換 session。
        await Self.replace(Self.two, connection, model)
        model.requestSubagentStop(try Self.row(model, 0))

        for _ in ["換 session 的那一輪", "下一輪"] {
            await connection.expect(.snapshot, wire: Fixtures.modifiedLine("session.snapshot.ndjson") {
                SnapshotEdit.agent(ConversationSendExpectationTests.paneID, in: &$0) {
                    $0["agent_status"] = "idle"
                    $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": Self.otherSession]
                }
            })
            await model.poll()
        }

        #expect(model.subagentStop?.outcome == .targetChanged)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("換 session 就丟掉舊清單與停止識別碼")
    func sessionChangeDropsTheList() async throws {
        let (connection, model) = await Self.working()

        // 工作中約每 6 秒才讀一次畫面,這一輪不讀窗格:舊清單只能靠換 session 丟掉。
        await Self.switchSession(Self.two, connection, model)

        #expect(model.agentsPane == nil)
    }

    @Test("停止期限到了主機還沒回:結果不明,只送過一次")
    func timeoutIsUnconfirmed() async throws {
        let sleeper = RecordingSleeper { $0 == ConversationModel.stopTimeout }
        let (connection, model) = await Self.working(sleeper: sleeper)
        await connection.stallAgentStop()
        model.requestSubagentStop(try Self.row(model, 0))

        model.acceptSubagentStop()
        try await waitUntil { model.subagentStop?.outcome != nil }

        #expect(model.subagentStop?.outcome == .unconfirmed)
        #expect(await sleeper.requested.contains(ConversationModel.stopTimeout))
        #expect(await Self.stops(connection).count == 1)
    }

    @Test("唯讀裝置:看得到清單,不能停")
    func readOnlyCannotStop() async throws {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setReadOnlyDevice(true)
        await connection.setAdvertisedFeatures([.agentStop, .paneScreenState, .paneScreenAgentsStatus])
        await connection.setScreenState(Self.pane(Self.two))
        await model.poll()

        #expect(model.isReadOnly)
        #expect(model.agentsPane?.rows.count == 2)
        #expect(model.subagentStopLock == .readOnly)
        model.requestSubagentStop(try Self.row(model, 0))
        #expect(model.subagentStopRequest == nil)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("Agent 在等你回覆:不能停")
    func blockedCannotStop() async throws {
        let (connection, model) = await Self.working()
        let row = try Self.row(model, 0)
        model.requestSubagentStop(row)

        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("blocked"))
        await model.poll()

        #expect(model.subagentStopLock == .needsAnswer)
        #expect(model.acceptSubagentStop() == nil)
        #expect(await Self.stops(connection).isEmpty)
    }
}
