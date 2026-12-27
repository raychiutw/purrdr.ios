import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Pane 終端機只在畫面顯示時持有 Pane 的尺寸(#357,Heeler 做法):
/// 顯示時 Pane 改成手機的欄列數,離開(返回、切 tab、進背景、鎖定)立刻放開控制讓電腦的版面還原,回到畫面重新套用。
@MainActor
@Suite("Pane 終端機:離開還原、回來重新套用")
struct PaneTerminalLeaveAndResumeTests {
    typealias Base = PaneTerminalModelTests

    @Test("回到畫面:離開時放開控制,回來以同一組手機格數重新接上(不帶 --takeover)")
    func resumeReappliesPhoneSize() async throws {
        let host = FakeHost()
        await host.expect(Base.control(columns: 40, rows: 12), reply: FakeReply(keepsOpen: true))
        await host.expect(Base.control(columns: 40, rows: 12), reply: FakeReply(keepsOpen: true))
        let model = Base.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Base.timeout)

        model.hangUp()
        #expect(try await host.waitForStdin(ofExecution: 0, timeout: Base.timeout) { $0.stdinText.contains("terminal.release") })
        #expect(model.status == .disconnected)

        model.resume()
        #expect(try await host.waitForExecutions(2, timeout: Base.timeout) == 2)
        #expect(await host.unmetExpectations.isEmpty)
        #expect(model.status == .connecting)
    }

    @Test("自己放開、還沒接回的空檔:不顯示「連線中斷」橫幅與重新連線(回前景到 resume 之間不閃出來)")
    func suspendedShowsNoReconnectUntilResumed() async throws {
        let host = FakeHost()
        await host.expect(Base.control(columns: 40, rows: 12), reply: FakeReply(keepsOpen: true))
        let model = Base.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Base.timeout)

        model.hangUp()

        #expect(model.canReconnect == false)
        #expect(model.bannerText == nil)
    }

    @Test("不是自己放開的就不自動接回:連線中斷要使用者按「重新連線」")
    func resumeDoesNotRevive() async throws {
        let host = FakeHost()
        await host.expect(Base.control(), reply: FakeReply(keepsOpen: true))
        // 若 resume 誤把中斷的連線接回，會吃掉這個預期。
        await host.expect(Base.control(), reply: FakeReply(keepsOpen: true))
        let model = Base.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Base.timeout)
        await Base.replay("12-sigkill-then-reattach.stdout.ndjson", on: host)
        try await waitUntil { model.status == .disconnected }

        model.resume()
        await mainActorSentinel()

        #expect(model.status == .disconnected)
        #expect(await host.executions.count == 1)
        #expect(await host.unmetExpectations.count == 1)
    }

    @Test("第一次顯示:還沒有格數時 resume 什麼都不做")
    func resumeBeforeFirstSizeDoesNothing() async {
        let host = FakeHost()
        let model = Base.makeModel(host)

        model.resume()
        await mainActorSentinel()

        #expect(model.status == .waitingForSize)
        #expect(await host.executions.isEmpty)
    }

    @Test("回來時電腦正在操作(別的 client 接著 Pane) → 顯示被佔用，提供「接管」,不自動搶")
    func resumeFindsPaneInUse() async throws {
        let host = FakeHost()
        await host.expect(Base.control(), reply: FakeReply(keepsOpen: true))
        await host.expect(Base.control(), reply: FakeReply(keepsOpen: true))
        let model = Base.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Base.timeout)
        model.hangUp()

        model.resume()
        #expect(try await host.waitForExecutions(2, timeout: Base.timeout) == 2)
        await Base.replay("06-takeover-B.stdout.ndjson", on: host, execution: 1)
        try await waitUntil { model.status == .inUse }

        #expect(model.status == .inUse)
        #expect(model.canTakeOver)
        #expect(model.bannerText == "Someone is using this on the host. Tap Take Over to use it here.")
        #expect(await host.executions.map(\.command) == [Base.control(), Base.control()])
    }

    @Test("連線中斷的橫幅:說明並提供「重新連線」")
    func disconnectedBanner() async throws {
        let host = FakeHost()
        let model = try await Base.connected(host)
        await Base.replay("12-sigkill-then-reattach.stdout.ndjson", on: host)
        try await waitUntil { model.status == .disconnected }

        #expect(model.statusText == "Connection Lost")
        #expect(model.bannerText == "The connection dropped. Reconnect to pick up where this pane is now.")
        #expect(model.canReconnect)
    }

    @Test("快速進出:接上前就離開也送 release,不留控制;立刻回來只留一條新連線")
    func quickLeaveAndReturnLeavesNothingBehind() async throws {
        let host = FakeHost()
        await host.expect(Base.control(), reply: FakeReply(keepsOpen: true))
        await host.expect(Base.control(), reply: FakeReply(keepsOpen: true))
        let model = Base.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        // 還沒收到任何 frame(連線中)就離開,再立刻回來。
        model.hangUp()
        model.resume()
        #expect(try await host.waitForExecutions(2, timeout: Base.timeout) == 2)

        // 兩條連線誰先開不一定:一條放開控制並關閉 stdin(留下 release),另一條仍然開著、沒有任何 release。
        #expect(try await host.waitForStdin(ofExecution: 0, timeout: Base.timeout) { _ in true })
        try await waitUntil {
            let first = await Self.releaseCount(host, execution: 0)
            let second = await Self.releaseCount(host, execution: 1)
            return first + second == 1
        }
        var released: [Int] = []
        var open: [Int] = []
        for execution in 0..<2 {
            let lines = await Base.sentLines(host, execution: execution)
            if lines.contains(where: { $0["type"] as? String == "terminal.release" }) { released.append(execution) } else { open.append(execution) }
        }
        #expect(released.count == 1 && open.count == 1)
        if let released = released.first, let open = open.first {
            #expect(try await host.waitForStdin(ofExecution: released, timeout: Base.timeout) { $0.closedStdin })
            #expect(await Base.sentLines(host, execution: open).isEmpty)
            #expect(await host.executions[open].closedStdin == false)
        }
        #expect(model.status == .connecting)
    }

    static func releaseCount(_ host: FakeHost, execution: Int) async -> Int {
        await Base.sentLines(host, execution: execution).filter { $0["type"] as? String == "terminal.release" }.count
    }

    @Test("放開完成可以等:進背景時 App 要等 release 送出才能被系統凍結")
    func releasedCompletesAfterReleaseIsSent() async throws {
        let host = FakeHost()
        let model = try await Base.connected(host)

        model.hangUp()
        await model.released()

        #expect(await Base.sentLines(host).last == ["type": "terminal.release"])
        #expect(try await host.executions.element(at: 0).closedStdin)
    }

    @Test("唯讀裝置離開再回來也不送 resize(本來就不改尺寸)")
    func readOnlyNeverResizes() async throws {
        let connection = FakeHostConnection()
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", readOnly: true)
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", readOnly: true)
        let model = PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "t",
                                      resizeDebounce: .zero, sleep: { _ in })
        model.viewDidResize(columns: 40, rows: 12)
        try await waitUntil { model.status == .connected }
        model.hangUp()
        model.resume()
        model.viewDidResize(columns: 60, rows: 15)
        try await waitUntil { model.status == .connected }
        await model.pendingResize?.wait()
        model.hangUp()
        await model.released()

        #expect(await connection.paneTerminalInputs.isEmpty)
    }

    /// 放開後馬上接回:舊連線的 release 還在路上時,新連線不能先開(否則 release 可能晚到、把新接上的控制放掉)。
    @Test("放開後立刻接回:等舊連線的 release 送完才開新連線")
    func resumeWaitsForPreviousRelease() async throws {
        let connection = FakeHostConnection()
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson")
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson")
        let model = PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "t",
                                      resizeDebounce: .zero, sleep: { _ in })
        model.viewDidResize(columns: 40, rows: 12)
        try await waitUntil { model.status == .connected }
        await connection.holdPaneTerminalReleases()

        model.hangUp()
        model.resume()
        // 讓接回的工作有機會跑到開連線(沒等舊連線時,開連線的呼叫會搶在放行之前);判斷靠下面的順序。
        await mainActorSentinel()
        _ = await Task.detached { await connection.paneTerminalOpenings.count }.value

        await connection.releasePaneTerminalReleases()
        try await waitUntil { await connection.paneTerminalOpenings.count == 2 }
        // 第二筆是 release 送完、不是第二次開連線(release 本身可能被呼叫不只一次)。
        let lifecycle = await connection.paneTerminalLifecycle
        #expect(Array(lifecycle.prefix(2)) == ["open", "released"], "舊連線的 release 送完之前不該開新連線:\(lifecycle)")
        try await waitUntil { model.status == .connected }
    }
}
