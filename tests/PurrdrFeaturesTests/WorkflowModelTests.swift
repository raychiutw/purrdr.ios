import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Workflow 卡與畫面的讀取(行為規格 F10「Workflow 卡/畫面」、R-W03):主機解析好的 run 直接顯示，認不得時顯示原文。
@MainActor
@Suite("Workflow 進度")
struct WorkflowModelTests {
    static let card = WorkflowCard(id: "w", callID: "toolu_demo_w1", name: "release-review", runID: "wf_demo01")

    static let runningRun = WorkflowRun(
        name: "release-review", isRunning: true,
        phases: [
            WorkflowPhase(title: "Check", agents: [
                WorkflowAgent(agentID: "a1", label: "links", state: .completed),
                WorkflowAgent(agentID: "a2", label: "images", state: .running),
            ]),
            WorkflowPhase(title: "Review", agents: [WorkflowAgent(agentID: "a3", label: "wording", state: .running)]),
        ])

    static var finishedRun: WorkflowRun {
        var run = runningRun
        run.isRunning = false
        run.summary = "Checked the release notes, then reviewed their wording."
        return run
    }

    static func setup() -> (FakeHostConnection, WorkflowModel, TestClock) {
        let connection = FakeHostConnection()
        let clock = TestClock()
        let model = WorkflowModel(
            transcripts: TranscriptReader(connection: connection), sessionFolder: "/Users/demo/s", card: card, clock: clock.clock)
        return (connection, model, clock)
    }

    @Test("執行中:顯示主機解析好的各 phase 與 agent")
    func runningShowsHostParsedRun() async {
        let (connection, model, _) = Self.setup()
        await connection.stub(.workflow, WorkflowRead.run(checksum: "c1", run: Self.runningRun))

        await model.poll()

        #expect(model.run?.phases.map(\.title) == ["Check", "Review"])
        #expect(model.checksum == "c1")
        #expect(model.isTracking)
        #expect(model.run.flatMap(DelegationText.progress(of:)) == "1 of 3 agents done")
    }

    @Test("下一次讀取帶回上次的 checksum;主機說沒變就保留原本的內容")
    func unchangedKeepsRunAndSendsKnownChecksum() async {
        let (connection, model, _) = Self.setup()
        await connection.stub(.workflow, WorkflowRead.run(checksum: "c1", run: Self.runningRun))
        await connection.stub(.workflow, WorkflowRead.unchanged)
        await model.poll()

        await model.poll()

        #expect(model.run == Self.runningRun)
        #expect(model.checksum == "c1")
    }

    @Test("認不得:沒有 run,留下原文給畫面展開")
    func unrecognizedKeepsRawContent() async {
        let (connection, model, _) = Self.setup()
        await connection.stub(.workflow, WorkflowRead.unrecognized(checksum: "c1", content: "not a workflow file"))

        await model.poll()

        #expect(model.run == nil)
        #expect(model.rawContent == "not a workflow file")
        #expect(model.checksum == "c1")
    }

    @Test("寫一半認不得:保留上次成功的 run 與舊 checksum(下次會再讀)，不用原文蓋掉")
    func unrecognizedAfterRunKeepsLastRunAndChecksum() async {
        let (connection, model, _) = Self.setup()
        await connection.stub(.workflow, WorkflowRead.run(checksum: "c1", run: Self.runningRun))
        await connection.stub(.workflow, WorkflowRead.unrecognized(checksum: "c2", content: "{\"status\":"))
        await model.poll()

        await model.poll()

        #expect(model.run == Self.runningRun)
        #expect(model.checksum == "c1")
        #expect(model.rawContent == nil)
    }

    @Test("之後讀到完整的 run:取代原文")
    func runReplacesRawContent() async {
        let (connection, model, _) = Self.setup()
        await connection.stub(.workflow, WorkflowRead.unrecognized(checksum: "c1", content: "{"))
        await connection.stub(.workflow, WorkflowRead.run(checksum: "c2", run: Self.runningRun))
        await model.poll()

        await model.poll()

        #expect(model.run == Self.runningRun)
        #expect(model.rawContent == nil)
    }

    @Test("結束:run 的狀態不是執行中就停止追蹤")
    func stopsWhenRunFinished() async {
        let (connection, model, _) = Self.setup()
        await connection.stub(.workflow, WorkflowRead.run(checksum: "c1", run: Self.finishedRun))

        await model.poll()

        #expect(model.isTracking == false)
        #expect(model.stoppedTracking == false)
    }

    @Test("結束:對話紀錄說結束 → 再讀一次就停止")
    func transcriptEndReadsOnceMore() async {
        let (connection, model, _) = Self.setup()
        await connection.stub(.workflow, WorkflowRead.run(checksum: "c1", run: Self.runningRun))
        await connection.stub(.workflow, WorkflowRead.unchanged)
        await model.poll()

        var ended = Self.card
        ended.status = .completed
        model.update(card: ended)
        #expect(model.isTracking)
        await model.poll()
        #expect(model.isTracking == false)
    }

    @Test("仍說執行中但 30 分鐘沒變化:停止追蹤並標示「不再追蹤」")
    func staleRunStopsTracking() async {
        let (connection, model, clock) = Self.setup()
        await connection.stub(.workflow, WorkflowRead.run(checksum: "c1", run: Self.runningRun))
        await connection.stub(.workflow, WorkflowRead.unchanged)
        await connection.stub(.workflow, WorkflowRead.unchanged)
        await model.poll()

        clock.advance(by: 29 * 60)
        await model.poll()
        #expect(model.isTracking)

        clock.advance(by: 2 * 60)
        await model.poll()
        #expect(model.isTracking == false)
        #expect(model.stoppedTracking)
    }

    @Test("沒有 run id(還沒拿到啟動結果)就不讀")
    func noRunIDNoRead() async {
        let connection = FakeHostConnection()
        var card = Self.card
        card.runID = nil
        let model = WorkflowModel(
            transcripts: TranscriptReader(connection: connection), sessionFolder: "/Users/demo/s", card: card, clock: TestClock().clock)

        await model.poll()

        #expect(await connection.typedCalls.isEmpty)
        #expect(model.run == nil)
    }

    @Test("主機服務太舊:說明需要更新主機服務並停止追蹤")
    func outdatedHostServiceStopsWithReason() async {
        let (connection, model, _) = Self.setup()
        await connection.stub(.workflow, failure: HostServiceError.hostServiceUpdateRequired(.conversationChannel, installedVersion: "0.6.2"))

        await model.poll()

        #expect(model.unavailableReason?.contains("0.6.2") == true)
        #expect(model.isTracking == false)
    }
}
