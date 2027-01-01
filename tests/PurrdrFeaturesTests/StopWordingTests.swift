@testable import PurrdrAgentFeatures
@testable import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 停止背景子 Agent 的說明,用詞和桌面版一致(#1744)。手機上指自己寫「這台裝置」,主機名稱照實帶入。
@Suite("停止背景子 Agent 的用詞")
struct StopWordingTests {
    @Test(
        "停止結果的標題",
        arguments: [
            // 主機只收下了停止要求、還不確定會不會停:不能寫「正在停止」(審查 #1744,改回原本的字)。
            (StopPhase.requested, "Stop requested"),
            (.stopping, "Stopping…"),
            (.unconfirmed, "Couldn’t confirm it stopped"),
            (.stoppedWithRemaining(agents: 2, shells: 0), "Stopped, but background agents are still running"),
            (.backgroundStillRunning(agents: 2), "Background agents didn’t stop"),
        ])
    func title(_ phase: StopPhase, _ expected: String) {
        #expect(phase.title(agent: "Claude Code") == expected)
    }

    @Test(
        "停止結果的說明",
        arguments: [
            (StopPhase.backgroundStillRunning(agents: 2), "Stop was sent, but still running: 2."),
            (
                .nothingRunning(shells: 1),
                "1 background command is still running. Purrdr can’t stop it. Stop it on Studio Mac."),
        ])
    func detail(_ phase: StopPhase, _ expected: String) {
        #expect(phase.detail(herdrPane: true, host: "Studio Mac") == expected)
    }

    @Test(
        "只停一個:停不成的結果",
        arguments: [
            (SubagentStopOutcome.ambiguous, "Couldn’t tell which background agent is “Check formats”. Nothing was stopped."),
            (.unconfirmed, "Couldn’t confirm whether “Check formats” stopped. Check the list or your host."),
            (.readOnly, "This device can only watch Studio Mac, so it can’t stop work. Nothing was stopped."),
            (.unsupported, "This agent can’t stop just one background agent. Nothing was stopped."),
            (
                .hostServiceOutdated,
                "Update the host service on your host to stop just one background agent. Nothing was stopped."),
        ])
    func oneStop(_ outcome: SubagentStopOutcome, _ expected: String) {
        let stop = SubagentStop(
            request: .init(agentID: "a1", name: "Check formats", session: nil), result: .init(outcome: outcome))
        #expect(stop.title(agent: "Claude Code", host: "Studio Mac") == expected)
    }

    @Test(
        "只停一個:停不掉的背景指令",
        arguments: [
            (LeftCommands.count(2), "Background commands still running: 2. Purrdr can’t stop them. Stop them on Studio Mac."),
            (.count(1), "1 background command is still running. Purrdr can’t stop it. Stop it on Studio Mac."),
            (
                .unknown,
                "Background commands it started may still be running. Purrdr can’t stop them. Stop them on Studio Mac."),
        ])
    func leftCommands(_ commands: LeftCommands, _ expected: String) {
        let stop = SubagentStop(
            request: .init(agentID: "a1", name: "Check formats", session: nil),
            result: .init(outcome: .stopped, leftovers: .init(commands: commands)))
        #expect(stop.notes(host: "Studio Mac") == [expected])
    }

    @Test(
        "現在不能停的原因",
        arguments: [
            (SubagentStopLock.readOnly, "This device can only watch Studio Mac, so it can’t stop work."),
            (.offline, "Reconnect to stop a background agent."),
            (.needsAnswer, "Answer the agent’s question before stopping a background agent."),
            (.stoppingAll, "Wait until Stop finishes before stopping one background agent."),
        ])
    func lock(_ lock: SubagentStopLock, _ expected: String) {
        #expect(lock.reason(host: "Studio Mac") == expected)
    }

    @Test("沒有主機名稱:用完整的另一句,不出現空格或缺字")
    func withoutHostName() {
        #expect(
            StopPhase.shellsKeepRunning(1, host: nil)
                == "1 background command is still running. Purrdr can’t stop it. Stop it on your host.")
        #expect(
            StopPhase.shellsKeepRunning(2, host: nil)
                == "Background commands still running: 2. Purrdr can’t stop them. Stop them on your host.")
        #expect(SubagentStopLock.readOnly.reason(host: nil) == "This device can only watch the host, so it can’t stop work.")
        let stop = SubagentStop(
            request: .init(agentID: "a1", name: "Check formats", session: nil),
            result: .init(outcome: .readOnly, leftovers: .init(commands: .unknown)))
        #expect(
            stop.title(agent: "Claude Code", host: nil)
                == "This device can only watch the host, so it can’t stop work. Nothing was stopped.")
        #expect(
            stop.notes(host: nil) == [
                "Background commands it started may still be running. Purrdr can’t stop them. Stop them on your host."
            ])
    }

    @Test("無法確認停全部:連線中斷時說明是連線中斷,其他原因維持原本的字")
    func unconfirmedDetail() {
        #expect(
            StopPhase.unconfirmed.detail(herdrPane: true, host: "Studio Mac", connectionLost: true)
                == "The connection dropped before the host answered. The real status shows after it reconnects.")
        #expect(
            StopPhase.unconfirmed.detail(herdrPane: true, host: "Studio Mac")
                == "Stop was sent, but the agent’s status couldn’t be read.")
    }
}
