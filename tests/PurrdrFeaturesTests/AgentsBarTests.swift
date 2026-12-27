import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 背景 agents 列的讀取時機(行為規格 F10「背景 agents 列」、R-W05)。窗格由主機判讀(`pane.screen_state` 的 agents_pane,ADR-0037):
/// 這裡的假主機只送結構化欄位,不出現任何畫面文字;「這一輪問不問」由 `ScreenStateStub.reads` 斷言。
@MainActor
@Suite("背景 agents 列")
struct AgentsBarTests {
    typealias Base = ConversationModelTests

    static func snapshot(_ status: String) -> FakeReply {
        Base.snapshot { $0["agent_status"] = status }
    }

    static func agentsPaneReads(_ setup: Base.Setup) async -> Int {
        await setup.host.screenStateStub.reads.filter { $0.want.contains(.agentsPane) }.count
    }

    @Test("工作中：每次輪詢向主機問窗格,套用結構化的列")
    func workingReadsEveryPoll() async throws {
        let setup = try Base.setup()
        await setup.host.screenStateStub.set(.claude(agentsPane: .sample()))
        await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot("working"))

        await setup.model.poll()

        #expect(setup.model.agentsPane?.rows.count == 5)
        #expect(setup.model.agentsPane?.hiddenCount == 4)
        #expect(await Self.agentsPaneReads(setup) == 1)
        // 一輪最多一次 pane.screen_state:即時預覽與窗格合成同一個請求。
        #expect(await setup.host.screenStateStub.reads.count == 1)
    }

    @Test("閒置：沒有窗格、也不是剛從工作中變閒置時不問窗格")
    func idleWithoutPaneSkipsRead() async throws {
        let setup = try Base.setup()
        await setup.host.screenStateStub.set(.claude())
        await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot("idle"))

        await setup.model.poll()

        #expect(await Self.agentsPaneReads(setup) == 0)
        #expect(setup.model.agentsPane == nil)
    }

    /// commit e0d34ce:一輪可能在兩次輪詢之間開始背景 agent 並結束。
    @Test("working 後第一次閒置要問;上次有窗格就繼續問;窗格消失後閒置不再問")
    func firstIdleAfterWorkingReads() async throws {
        let setup = try Base.setup()
        let stub = setup.host.screenStateStub
        for status in ["working", "idle", "idle", "idle"] { await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot(status)) }

        await stub.set(.claude(agentsPane: .sample()))
        await setup.model.poll()
        await stub.set(.claude(agentsPane: .sample(state: .completed)))
        await setup.model.poll()
        #expect(setup.model.agentsPane?.rows.allSatisfy { $0.state == .completed } == true)
        await stub.set(.claude())
        await setup.model.poll()
        #expect(setup.model.agentsPane == nil)
        await setup.model.poll()

        #expect(await Self.agentsPaneReads(setup) == 3)
        #expect(await setup.host.bridge.unmetExpectations.isEmpty)
    }

    @Test("問題開著(blocked)時沿用上次的窗格，不問")
    func blockedKeepsLastPane() async throws {
        let setup = try Base.setup()
        await setup.host.screenStateStub.set(.claude(agentsPane: .sample()))
        await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot("working"))
        await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot("blocked"))

        await setup.model.poll()
        await setup.model.poll()

        #expect(setup.model.agentsPane?.rows.count == 5)
        #expect(await Self.agentsPaneReads(setup) == 1)
    }

    /// commit 0a3b0d7:herdr 在背景 agent 執行時回報 idle。
    @Test("窗格有執行中的列時維持快速輪詢(即使 herdr 說閒置)")
    func runningRowsKeepFastPolling() async throws {
        let setup = try Base.setup()
        let stub = setup.host.screenStateStub
        for status in ["working", "idle", "idle"] { await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot(status)) }
        await stub.set(.claude(agentsPane: .sample()))

        await setup.model.poll()
        await setup.model.poll()
        #expect(setup.model.agentStatus == .idle)
        #expect(setup.model.pollInterval == .seconds(2))
        await stub.set(.claude(agentsPane: .sample(state: .completed)))
        await setup.model.poll()
        #expect(setup.model.pollInterval == .seconds(4))
    }

    @Test("任務文字與某張 subagent 卡的描述完全相同的列，可以打開那張卡的對話紀錄")
    func rowMatchesSubagentCard() async throws {
        let setup = try Base.setup(transcript: Fixtures.transcript("delegation.jsonl"))
        var pane = ReportedAgentsPane.sample()
        pane.rows.update(at: 1) { $0.task = "Compare two CSV parsing libraries" }
        await setup.host.screenStateStub.set(.claude(agentsPane: pane))
        await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot("working"))

        await setup.model.poll()

        let rows = try #require(setup.model.agentsPane?.rows)
        #expect(try setup.model.subagentCard(forTask: rows.element(at: 1).task)?.callID == "toolu_demo_d01")
        #expect(try setup.model.subagentCard(forTask: rows.element(at: 0).task) == nil)
        #expect(setup.model.subagentCard(forTask: "Compare two CSV parsing") == nil)
    }

    @Test("舊主機(沒宣告 pane_screen_agents_status):不送窗格項目、不顯示、不退回讀畫面")
    func oldHostDoesNotAskForPane() async throws {
        let setup = try Base.setup()
        await setup.host.screenStateStub.set(.claude(agentsPane: .sample()))
        await setup.host.screenStateStub.set(advertised: true)
        await setup.host.screenStateStub.set(agentsStatusAdvertised: false)
        await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot("working"))

        await setup.model.poll()

        #expect(setup.model.agentsPane == nil)
        #expect(await Self.agentsPaneReads(setup) == 0)
        #expect(await setup.host.bridge.executions.count == 1)  // 只有快照;沒有 pane.read
    }

    @Test("主機看不懂窗格(unknown):不顯示,記診斷類別")
    func unknownPaneIsNotShown() async throws {
        let setup = try Base.setup()
        await setup.host.screenStateStub.set(ReportedScreenState(agent: "claude", agentsPane: .unknown))
        await setup.host.bridge.expect(Base.bridge, reply: Self.snapshot("working"))

        await setup.model.poll()

        #expect(setup.model.agentsPane == nil)
        #expect(UnknownInterpretation.kinds(in: ReportedScreenState(agent: "claude", agentsPane: .unknown)) == [.agentsPane])
    }
}
