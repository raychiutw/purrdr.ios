import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 只停一個背景子 Agent(#1722):清單與 agent_id 由主機的 `agent.background` 給,確認後才送;清單變了不停到別的;結果只照主機回報。
@MainActor
@Suite("對話:只停一個背景子 Agent")
struct ConversationSubagentStopTests {
    private typealias Item = (name: String, id: String?)

    private static let two: [Item] = [("Review tests", "a"), ("Check quoting", "b")]
    private static let features: Set<HostServiceFeature> = [.agentStop, .agentStopOne, .paneScreenState, .paneScreenAgentsStatus]

    private static func list(_ items: [Item], canStopOne: Bool = true) -> BackgroundAgentList {
        BackgroundAgentList(canStopOne: canStopOne, agents: items.map { .init(agentID: $0.id, name: $0.name, kind: "general-purpose") })
    }

    /// 開著背景子 Agent 清單的工作中聊天;`lists` 是主機依序回的清單。
    private static func working(
        _ lists: [BackgroundAgentList] = [list(two), list(two)], reports: AgentStopReport...
    ) async -> (FakeHostConnection, ConversationModel) {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setAdvertisedFeatures(features)
        for list in lists { await connection.stub(.agentBackground, list) }
        for report in reports { await connection.stub(.agentStop, report) }
        await model.poll()
        await model.openBackgroundAgents()
        return (connection, model)
    }

    private static func stops(_ connection: FakeHostConnection) async -> [String] {
        await connection.typedCalls.filter { $0.hasPrefix("stopAgent") }
    }

    private static func listReads(_ connection: FakeHostConnection) async -> Int {
        await connection.typedCalls.filter { $0.hasPrefix("backgroundAgents") }.count
    }

    private static func agent(_ model: ConversationModel, _ index: Int) throws -> BackgroundAgentList.Agent {
        try #require(model.stoppableAgents?[index])
    }

    @Test("打開清單才讀;清單以主機的 agent.background 為準")
    func readsOnOpenOnly() async throws {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setAdvertisedFeatures(Self.features)
        await connection.stub(.agentBackground, Self.list(Self.two))
        await model.poll()
        #expect(await Self.listReads(connection) == 0)

        await model.openBackgroundAgents()

        #expect(model.stoppableAgents?.map(\.name) == ["Review tests", "Check quoting"])
        #expect(await Self.listReads(connection) == 1)
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()
        #expect(await Self.listReads(connection) == 1, "閒置輪詢不重讀")
    }

    @Test("主機說不能只停一個:沒有可停的清單,也不當成沒有背景 Agent")
    func cannotStopOne() async throws {
        let (connection, model) = await Self.working([Self.list([], canStopOne: false)])

        #expect(model.stoppableAgents == nil)
        #expect(model.backgroundReading == .loaded(Self.list([], canStopOne: false)))
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("沒有畫面清單的 Codex:主機有能力就給入口,打開才問;主機沒有能力就沒有入口", arguments: [true, false])
    func codexEntry(advertised: Bool) async throws {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setAdvertisedFeatures(advertised ? Self.features : [.agentStop])
        await connection.expect(.snapshot, wire: Fixtures.modifiedLine("session.snapshot.ndjson") {
            SnapshotEdit.agent(ConversationSendExpectationTests.paneID, in: &$0) {
                $0["agent"] = "codex"
                $0["agent_session"] = ["source": "herdr:codex", "agent": "codex", "kind": "id", "value": Self.otherSession]
            }
        })
        // 第一輪是 `opened` 放的 Claude 快照,第二輪換成 Codex。
        await model.poll()
        await model.poll()

        #expect(model.agentKind == "codex")
        #expect(model.offersBackgroundAgentList == advertised)
        #expect(await Self.listReads(connection) == 0)
    }

    @Test("能力這一輪讀不到(重連途中)不當成不支援:入口留著")
    func unknownCapabilityKeepsTheEntry() async throws {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setAdvertisedFeatures(Self.features)
        let codex = Fixtures.modifiedLine("session.snapshot.ndjson") {
            SnapshotEdit.agent(ConversationSendExpectationTests.paneID, in: &$0) {
                $0["agent"] = "codex"
                $0["agent_session"] = ["source": "herdr:codex", "agent": "codex", "kind": "id", "value": Self.otherSession]
            }
        }
        await connection.expect(.snapshot, wire: codex)
        await model.poll()
        await model.poll()
        #expect(model.offersBackgroundAgentList)

        await connection.setAdvertisedFeatures(nil)
        await connection.expect(.snapshot, wire: codex)
        await model.poll()
        #expect(!model.isOffline)

        #expect(model.offersBackgroundAgentList)
    }

    @Test("主機太舊:不讀清單,只有停止全部")
    func oldHost() async throws {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setAdvertisedFeatures([.agentStop, .paneScreenState, .paneScreenAgentsStatus])
        await model.poll()

        await model.openBackgroundAgents()

        #expect(model.backgroundReading == nil)
        #expect(await Self.listReads(connection) == 0)
    }

    @Test("讀不到清單:照實說讀不到,不顯示成空的")
    func unreadableList() async throws {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setAdvertisedFeatures(Self.features)
        await connection.stub(.agentBackground, failure: TranscriptReadError.unreadable)
        await model.poll()

        await model.openBackgroundAgents()

        #expect(model.backgroundReading == .unreadable)
        #expect(model.stoppableAgents == nil)
    }

    @Test("先確認、寫出是哪一個;確認後只停那一個,帶上 app 看到的 session,停完重讀清單")
    func confirmsThenStopsThatOne() async throws {
        let (connection, model) = await Self.working(
            [Self.list(Self.two), Self.list([try Self.two.element(at: 0)])], reports: AgentStopReport(outcome: .stopped))

        model.requestSubagentStop(try Self.agent(model, 1))

        #expect(model.subagentStopRequest?.name == "Check quoting")
        #expect(await Self.stops(connection).isEmpty)

        let task = model.acceptSubagentStop()
        #expect(model.subagentStopRequest == nil, "按下去就收掉確認,不等 Task")
        #expect(model.subagentStop?.outcome == nil, "停止中")
        await task?.value

        #expect(model.subagentStop?.outcome == .stopped)
        #expect(model.subagentStop?.request.name == "Check quoting")
        #expect(await Self.stops(connection) == ["stopAgent w1:p6 subagent:b"])
        #expect(await connection.requests.contains { $0.contains(ConversationSendExpectationTests.session) && $0.contains("agent.stop") })
        #expect(model.stoppableAgents?.map(\.name) == ["Review tests"])
    }

    @Test("停掉的那一個留下背景指令、沒切回原本的對話:帶到結果上")
    func leftovers() async throws {
        let (_, model) = await Self.working(
            reports: AgentStopReport(outcome: .stopped, leftovers: .init(commands: .count(1), isLeftOnAgent: true)))
        model.requestSubagentStop(try Self.agent(model, 0))

        await model.acceptSubagentStop()?.value

        #expect(model.subagentStop?.result?.leftovers.commands == .count(1))
        #expect(model.subagentStop?.result?.leftovers.isLeftOnAgent == true)
    }

    @Test("沒有識別碼的項目:不能單獨停")
    func rowWithoutIDCannotStop() async throws {
        let (connection, model) = await Self.working([Self.list([("Review tests", nil)])])

        model.requestSubagentStop(try Self.agent(model, 0))

        #expect(model.subagentStopRequest == nil)
        #expect(model.acceptSubagentStop() == nil)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("取消就不停")
    func cancel() async throws {
        let (connection, model) = await Self.working()
        model.requestSubagentStop(try Self.agent(model, 0))

        model.cancelSubagentStop()

        #expect(model.acceptSubagentStop() == nil)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("確認期間清單重讀、那一個不在了:說明,不停別的")
    func targetGoneWhileConfirming() async throws {
        let (connection, model) = await Self.working([Self.list(Self.two), Self.list([("Check quoting", "b")])])
        model.requestSubagentStop(try Self.agent(model, 0))

        await model.openBackgroundAgents()
        await model.acceptSubagentStop()?.value

        #expect(model.subagentStop?.outcome == .alreadyEnded)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("確認期間清單讀不到了:照實說讀不到,不說已經結束")
    func listUnreadableWhileConfirming() async throws {
        let (connection, model) = await Self.working([Self.list(Self.two)])
        model.requestSubagentStop(try Self.agent(model, 0))

        await connection.stub(.agentBackground, failure: TranscriptReadError.unreadable)
        await model.openBackgroundAgents()
        await model.acceptSubagentStop()?.value

        #expect(model.subagentStop?.outcome == .listUnavailable)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("結果不明照實說,不自動再送;清單重讀一次")
    func unconfirmedIsNotResent() async throws {
        let (connection, model) = await Self.working(reports: AgentStopReport(outcome: .notStopped), AgentStopReport(outcome: .stopped))
        model.requestSubagentStop(try Self.agent(model, 0))

        await model.acceptSubagentStop()?.value
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("working"))
        await model.poll()

        #expect(model.subagentStop?.outcome == .unconfirmed)
        #expect(await Self.stops(connection).count == 1)
        #expect(await Self.listReads(connection) == 2)
        model.dismissSubagentStop()
        #expect(model.subagentStop == nil)
    }

    @Test("停止中連點與改點別的:只送一次")
    func doubleTapSendsOnce() async throws {
        let (connection, model) = await Self.working(reports: AgentStopReport(outcome: .stopped), AgentStopReport(outcome: .stopped))
        await connection.hold("agent.stop")
        model.requestSubagentStop(try Self.agent(model, 0))
        let task = model.acceptSubagentStop()
        try await waitUntil { await connection.heldCount == 1 }

        #expect(model.acceptSubagentStop() == nil)
        model.requestSubagentStop(try Self.agent(model, 1))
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
        model.requestSubagentStop(try Self.agent(model, 0))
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
        model.requestSubagentStop(try Self.agent(model, 0))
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

    private static func switchSession(_ connection: FakeHostConnection, _ model: ConversationModel, status: String = "working") async {
        await connection.expect(.snapshot, wire: Fixtures.modifiedLine("session.snapshot.ndjson") {
            SnapshotEdit.agent(ConversationSendExpectationTests.paneID, in: &$0) {
                $0["agent_status"] = status
                $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": otherSession]
            }
        })
        await model.poll()
    }

    @Test("確認期間換了 session:不送,說明對話已換,清單重讀新對話的")
    func sessionChangedWhileConfirming() async throws {
        let (connection, model) = await Self.working([Self.list(Self.two), Self.list([("Write docs", "c")])])
        model.requestSubagentStop(try Self.agent(model, 0))

        await Self.switchSession(connection, model)
        await model.acceptSubagentStop()?.value

        #expect(model.subagentStop?.outcome == .conversationChanged)
        #expect(await Self.stops(connection).isEmpty)
        #expect(model.stoppableAgents?.map(\.name) == ["Write docs"])
    }

    @Test("換 session 的說明留到使用者收掉,之後的輪詢不清掉")
    func changedNoticeStays() async throws {
        let (connection, model) = await Self.working()
        model.requestSubagentStop(try Self.agent(model, 0))

        for _ in ["換 session 的那一輪", "下一輪"] { await Self.switchSession(connection, model, status: "idle") }

        #expect(model.subagentStop?.outcome == .conversationChanged)
    }

    @Test("清單關著時換 session:丟掉舊清單,不讀")
    func sessionChangeDropsTheList() async throws {
        let (connection, model) = await Self.working()
        model.closeBackgroundAgents()

        await Self.switchSession(connection, model)

        #expect(model.backgroundReading == nil)
        #expect(await Self.listReads(connection) == 1)
    }

    @Test("晚到的舊回應丟掉:讀取期間換了 session")
    func lateReplyIsDropped() async throws {
        let (connection, model) = await Self.working([Self.list(Self.two), Self.list([("Stale", "s")]), Self.list([("Write docs", "c")])])
        model.closeBackgroundAgents()
        await connection.hold("agent.background")
        let slow = Task { await model.openBackgroundAgents() }
        try await waitUntil { await connection.heldCount == 1 }
        model.closeBackgroundAgents()

        await Self.switchSession(connection, model)
        await connection.releaseHeld()
        await slow.value

        #expect(model.backgroundReading == nil)
    }

    @Test("唯讀裝置:看得到清單,不能停")
    func readOnlyCannotStop() async throws {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setReadOnlyDevice(true)
        await connection.setAdvertisedFeatures(Self.features)
        await connection.stub(.agentBackground, Self.list(Self.two))
        await model.poll()
        await model.openBackgroundAgents()

        #expect(model.isReadOnly)
        #expect(model.stoppableAgents?.count == 2)
        #expect(model.subagentStopLock == .readOnly)
        model.requestSubagentStop(try Self.agent(model, 0))
        #expect(model.subagentStopRequest == nil)
        #expect(await Self.stops(connection).isEmpty)
    }

    @Test("Agent 在等你回覆:不能停")
    func blockedCannotStop() async throws {
        let (connection, model) = await Self.working()
        model.requestSubagentStop(try Self.agent(model, 0))

        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("blocked"))
        await model.poll()

        #expect(model.subagentStopLock == .needsAnswer)
        #expect(model.acceptSubagentStop() == nil)
        #expect(await Self.stops(connection).isEmpty)
    }
}
