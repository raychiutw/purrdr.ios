import Foundation
@testable import PurrdrCore
@testable import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 一次性主機指令一律有期限(#91、spec #86):主機上的指令卡住(不結束、也不輸出)時，期限到就關閉通道並丟
/// `HostCommandError.deadlineExceeded`;外層取消立刻返回並關閉通道。卡住以假主機「回應後保持開著」模擬。
@Suite("主機指令期限")
struct HostCommandDeadlineTests {
    /// 一種一次性主機指令：卡住的指令字串、預期的期限，以及經正式程式路徑送出它的動作。
    struct StuckCommand: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let command: String
        let deadline: Duration
        let run: @Sendable (any HostChannel, @escaping Sleep) async throws -> Void
    }

    static let sessionID = "00000000-0000-0000-0000-000000000001"
    static let cwd = "/Users/demo/Projects/garden-journal"
    static let transcriptPath = "/Users/demo/.claude/projects/-Users-demo-Projects-garden-journal/\(sessionID).jsonl"

    static let stuckCommands: [StuckCommand] = [
        StuckCommand(
            testDescription: "主機檔案讀取",
            command: HostFileScript.command(HostFileScript.read, arguments: [".purrdr/theme/README.md"]),
            deadline: .seconds(20)
        ) { host, sleep in
            _ = try await HostFiles(channel: host, sleep: sleep).read([HostPath(".purrdr/theme/README.md")])
        },
        StuckCommand(
            testDescription: "推播外掛：檢查是否已安裝",
            command: HerdrCommand.pluginList(id: SSHPushPluginInstaller.pluginID, herdr: HerdrInstallation()),
            deadline: .seconds(20)
        ) { host, sleep in
            let push = SSHPushPluginInstaller(channel: host, herdr: HerdrInstallation(), deviceID: PushDeviceID(rawValue: "0123456789abcdef")!, pluginSource: "owner/repo", sleep: sleep)
            _ = try await push.pluginInstalled()
        },
        StuckCommand(
            testDescription: "偵測主機作業系統(探測，期限較短)",
            command: HerdrCommand.operatingSystem,
            deadline: .seconds(10)
        ) { host, sleep in
            _ = try await HostOperatingSystem.detect(on: host, sleep: sleep)
        },
    ]

    static func previewRequests(_ count: Int) -> [PreviewRequest] {
        (0..<count).map { PreviewRequest(key: "chat\($0)", sessionID: sessionID, cwd: cwd) }
    }

    /// 主機腳本的自我時限(#92)到了以 exit 124 結束：同樣是逾時，不是一般失敗或缺席。
    @Test("主機腳本自己逾時(exit 124):當成逾時", arguments: stuckCommands)
    func hostScriptTimeLimitIsDeadline(_ stuck: StuckCommand) async throws {
        let host = FakeHost()
        await host.expect(stuck.command, reply: FakeReply(exitCode: 124))
        let sleeper = RecordingSleeper()

        await #expect(throws: HostCommandError.deadlineExceeded) { try await stuck.run(host, sleeper.sleep) }
    }

    @Test("指令卡住：期限到時丟逾時錯誤並關閉通道", arguments: stuckCommands)
    func stuckCommandTimesOut(_ stuck: StuckCommand) async throws {
        let host = FakeHost()
        await host.expect(stuck.command, reply: FakeReply(keepsOpen: true))
        let sleeper = RecordingSleeper { $0 == stuck.deadline }

        let outcome = await boundedOutcome { try await stuck.run(host, sleeper.sleep) }

        guard let outcome else {
            Issue.record("指令卡住後沒有在期限到時返回(期限 \(stuck.deadline);要求過的等待：\(await sleeper.requested))")
            return
        }
        #expect(throws: HostCommandError.deadlineExceeded) { try outcome.get() }
        #expect(await host.waitUntilClosed(execution: 0))
        #expect(await sleeper.requested.contains(stuck.deadline))
    }

    @Test("外層取消：卡住等輸出的指令立刻返回並關閉通道")
    func cancellationReturnsWhileWaitingForOutput() async throws {
        let host = FakeHost()
        let stuck = Self.stuckCommands[0]
        await host.expect(stuck.command, reply: FakeReply(keepsOpen: true))
        let sleeper = RecordingSleeper()
        let task = Task { try await stuck.run(host, sleeper.sleep) }
        #expect(await host.waitForExecutions(1) == 1)

        task.cancel()

        let finished = await boundedOutcome { try await task.value }
        #expect(finished != nil, "取消後沒有立刻返回")
        #expect(await host.waitUntilClosed(execution: 0))
    }

    /// 開通道這一步不理會取消時(例如 NIO 的 future、Windows 送 stdin 腳本)，外層取消也要立刻返回;
    /// 通道晚到時一到就關閉。
    @Test("外層取消：開通道卡住也立刻返回，晚到的通道一到就關閉")
    func cancellationReturnsWhileOpeningChannel() async throws {
        let host = FakeHost()
        let stuck = Self.stuckCommands[0]
        await host.expect(stuck.command, reply: FakeReply(keepsOpen: true))
        let channel = GatedChannel(base: host)
        let sleeper = RecordingSleeper()
        let task = Task { try await stuck.run(channel, sleeper.sleep) }
        #expect(await channel.waitUntilWaiting())

        task.cancel()

        let finished = await boundedOutcome { try await task.value }
        await channel.open()
        #expect(finished != nil, "開通道卡住時，取消後沒有立刻返回")
        #expect(await host.waitUntilClosed(execution: 0))
    }

    /// 掛起期間死掉的連線，開通道本身就可能卡住：喚醒探測的 3 秒包含開通道。
    @Test("喚醒探測：開通道卡住時 3 秒到就回報失敗並丟棄連線")
    func wakeProbeGivesUpWhileOpeningChannel() async throws {
        let host = FakeHost()
        await host.expect(WakeProbe.command, reply: FakeReply(keepsOpen: true))
        let channel = GatedChannel(base: host)
        let sleeper = RecordingSleeper { $0 == WakeProbe.timeout }

        let outcome = await boundedOutcome { await WakeProbe(channel: channel, sleep: sleeper.sleep).run() }
        await channel.open()

        guard let outcome else {
            Issue.record("開通道卡住時，喚醒探測沒有在 3 秒期限到時返回")
            return
        }
        #expect(try outcome.get() == false)
        #expect(await host.disconnectCount == 1)
        #expect(await host.waitUntilClosed(execution: 0))
    }
}
