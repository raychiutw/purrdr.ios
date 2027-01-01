import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 停止改由主機判斷(#1577):停止列依主機回報顯示;只剩背景子代理時先問;沒停成照實說。
@MainActor
@Suite("對話:主機停止")
struct ConversationStopTests {
    private static func working(_ reports: AgentStopReport...) async -> (FakeHostConnection, ConversationModel) {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setAdvertisedFeatures([.agentStop])
        for report in reports { await connection.stub(.agentStop, report) }
        await model.poll()
        return (connection, model)
    }

    private static func stops(_ connection: FakeHostConnection) async -> [String] {
        await connection.typedCalls.filter { $0.hasPrefix("stopAgent") }
    }

    @Test("主回合停好了:顯示已停止,動作鈕不再是停止;帶上 app 看到的 session")
    func stopped() async {
        let (connection, model) = await Self.working(AgentStopReport(outcome: .stopped))

        await model.stop()

        #expect(model.stopPhase == .stopped)
        #expect(!model.canStop)
        #expect(await connection.requests.contains { $0.contains(ConversationSendExpectationTests.session) && $0.contains("agent.stop") })
    }

    @Test("停好了但還有背景子代理或指令:說明還有什麼在跑,不顯示成全部停了")
    func stoppedWithRemaining() async {
        let (_, model) = await Self.working(AgentStopReport(outcome: .stopped, backgroundAgents: 1, backgroundShells: 2))

        await model.stop()

        #expect(model.stopPhase == .stoppedWithRemaining(agents: 1, shells: 2))
        #expect(model.backgroundStopRequest == nil, "主回合停掉時不主動跳確認")

        model.requestBackgroundStop()
        #expect(model.backgroundStopRequest == BackgroundStopRequest(agents: 1, shells: 2))
    }

    @Test("只剩背景子代理:先問,什麼都還沒停;取消就不停")
    func backgroundOnlyAsksFirst() async {
        let (connection, model) = await Self.working(AgentStopReport(outcome: .backgroundOnly, backgroundAgents: 2, backgroundShells: 1))

        await model.stop()

        #expect(model.backgroundStopRequest == BackgroundStopRequest(agents: 2, shells: 1))
        #expect(model.stopPhase == nil)
        #expect(await Self.stops(connection) == ["stopAgent w1:p6 turn"])

        model.cancelBackgroundStop()
        #expect(model.backgroundStopRequest == nil)
        #expect(model.acceptBackgroundStop() == nil)
        #expect(await Self.stops(connection).count == 1)
    }

    @Test("確認後停背景子代理;沒停成照實說,再試一次停好")
    func backgroundConfirmedThenRetried() async {
        let (connection, model) = await Self.working(
            AgentStopReport(outcome: .backgroundOnly, backgroundAgents: 2),
            AgentStopReport(outcome: .notStopped, backgroundAgents: 2),
            AgentStopReport(outcome: .stopped))
        await model.stop()

        let task = model.acceptBackgroundStop()
        #expect(model.backgroundStopRequest == nil, "按下去就收掉確認,不等 Task")
        await task?.value

        #expect(model.stopPhase == .backgroundStillRunning(agents: 2))

        await model.retryBackgroundStop()

        #expect(model.stopPhase == .stopped)
        #expect(await Self.stops(connection) == ["stopAgent w1:p6 turn", "stopAgent w1:p6 background", "stopAgent w1:p6 background"])
    }

    @Test("確認還開著時 Agent 已經不在工作:收掉,不送")
    func promptClearsWhenNoLongerWorking() async {
        let (connection, model) = await Self.working(AgentStopReport(outcome: .backgroundOnly, backgroundAgents: 2))
        await model.stop()

        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()

        #expect(model.backgroundStopRequest == nil)
        #expect(model.acceptBackgroundStop() == nil)
    }

    @Test("停全部送出後連線中斷:記下原因;之後的停止結果不沿用")
    func backgroundConnectionLost() async {
        let (connection, model) = await Self.working(AgentStopReport(outcome: .backgroundOnly, backgroundAgents: 1))
        await model.stop()
        await connection.stub(.agentStop, failure: HostServiceError.connectionLost)

        await model.acceptBackgroundStop()?.value

        #expect(model.stopPhase == .unconfirmed)
        #expect(model.stopLostConnection)

        await connection.stub(.agentStop, AgentStopReport(outcome: .stopped))
        await model.stop()
        #expect(!model.stopLostConnection)
    }

    @Test("背景子代理讀不出畫面:說明沒有停任何東西,不顯示已停止、不送 Esc")
    func unreadableBackground() async {
        let (connection, model) = await Self.working(
            AgentStopReport(outcome: .backgroundOnly, backgroundAgents: 1), AgentStopReport(outcome: .unreadable))
        await model.stop()

        await model.acceptBackgroundStop()?.value

        #expect(model.stopPhase == .unreadable)
        #expect(await connection.requests.allSatisfy { !$0.contains("send_keys") })
    }

    @Test("只停了背景子代理:聊天狀態只照主機與 herdr 回報,不自己改成閒置")
    func backgroundStoppedKeepsHostStatus() async {
        let (_, model) = await Self.working(
            AgentStopReport(outcome: .backgroundOnly, backgroundAgents: 1), AgentStopReport(outcome: .stopped))
        await model.stop()

        await model.acceptBackgroundStop()?.value

        #expect(model.stopPhase == .stopped)
        #expect(model.agentStatus == .working, "停背景子代理回 stopped 只代表子代理停了")
    }

    @Test("停止中連點:只送一次")
    func doubleTapSendsOnce() async throws {
        let (connection, model) = await Self.working(AgentStopReport(outcome: .stopped), AgentStopReport(outcome: .stopped))
        await connection.hold("agent.stop")
        let first = Task { await model.stop() }
        try await waitUntil { await connection.heldCount == 1 }

        await model.stop()
        await connection.releaseHeld()
        await first.value

        #expect(await Self.stops(connection).count == 1)
    }

    @Test("沒有可停的、但背景指令還在:說明留著,下一次讀到閒置也不消失")
    func nothingRunningWithShells() async {
        let (connection, model) = await Self.working(AgentStopReport(outcome: .nothingRunning, backgroundShells: 1))
        await model.stop()

        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()

        #expect(model.stopPhase == .nothingRunning(shells: 1))
        model.dismissStopResult()
        #expect(model.stopPhase == nil)
    }

    @Test("還在跑的說明:之後看到它工作又結束就收掉")
    func remainingClearsAfterNextRun() async {
        let (connection, model) = await Self.working(AgentStopReport(outcome: .stopped, backgroundAgents: 1))
        await model.stop()
        for status in ["working", "idle"] {
            await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot(status))
            await model.poll()
        }

        #expect(model.stopPhase == nil)
    }

    @Test("對話已換成別的:什麼都沒送,提示對話已變更")
    func conversationChanged() async {
        let (connection, model) = await ConversationSendExpectationTests.opened(status: "working")
        await connection.setAdvertisedFeatures([.agentStop])
        await connection.stub(.agentStop, failure: HostServiceError.paneChanged)
        await model.poll()

        await model.stop()

        #expect(model.notice == .superseded)
        #expect(model.stopPhase == nil)
    }
}
