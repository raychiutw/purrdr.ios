import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 列表預覽只讀狀態變化、事件指名或沒有快取的 Agent,一次一個;第一次讀全部(#164)。
@MainActor
@Suite("Agent 列表預覽(增量)")
struct AgentListPreviewTests {
    static let bridge = HerdrCommand.bridge()
    static let started = FakeReply.recorded("events.subscribe.started.ndjson", keepsOpen: true)
    static let snapshot = FakeReply.recorded("session.snapshot.ndjson")
    nonisolated static let panes = ["w1:p6", "w1:pA", "w1:pB"]

    static func paneEvent(_ paneID: String) -> Data {
        Data(#"{"event":"pane.agent_status_changed","data":{"agent":"claude","agent_status":"working","pane_id":"\#(paneID)","workspace_id":"w1"}}"#.utf8) + [0x0A]
    }

    static let layoutUpdatedEvent = Data(#"{"event":"layout_updated","data":{"workspace_id":"w1","tab_id":"w1:t1"}}"#.utf8) + [0x0A]

    static let newReply = Data(
        #"{"type":"assistant","isSidechain":false,"message":{"role":"assistant","content":[{"type":"text","text":"新的回覆"}]},"uuid":"00000000-0000-4000-8000-0000000000aa","timestamp":"2026-11-14T00:03:00.000Z"}"#.utf8) + [0x0A]

    static let workspaceEvent = Data(#"{"event":"workspace_updated","data":{"workspace_id":"w1"}}"#.utf8) + [0x0A]

    /// 一次預覽讀取裡的 pane(依 fixture 的 pane id 順序)。
    nonisolated static func panes(in keys: [String]) -> [String] {
        panes.filter { keys.contains($0) }
    }

    /// 開始即時更新：讀快照、訂閱、訂閱開始時對帳，三個 bridge 執行都完成後回傳。
    static func start(_ host: RoutingHost) async throws -> (AgentListModel, Task<Void, Never>) {
        let model = AgentListModel(client: HerdrClient(channel: host), transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)), sleep: RecordingSleeper().sleep)
        let task = Task { await model.run() }
        try await waitUntil { await host.bridge.executions.count == 3 }
        try await waitUntil { try await host.bridge.executions.element(at: 2).closed }
        return (model, task)
    }

    static func makeHost(thenSnapshots replies: [FakeReply]) async throws -> RoutingHost {
        let shell = try LocalShellHost.temporary()
        try shell.write(Fixtures.transcript(), to: ".claude/projects/-Users-demo-Projects-garden-journal/00000000-0000-0000-0000-000000000001.jsonl")
        let host = RoutingHost(shell: shell)
        await host.bridge.expect(bridge, reply: snapshot)
        await host.bridge.expect(bridge, reply: started)
        await host.bridge.expect(bridge, reply: snapshot)
        for reply in replies {
            await host.bridge.expect(bridge, reply: reply)
        }
        return host
    }

    @Test("第一次讀到快照：一次往返讀全部 Agent;訂閱開始的對帳沒有變化就不讀")
    func firstSnapshotReadsAllThenResyncReadsNothing() async throws {
        let host = try await Self.makeHost(thenSnapshots: [Self.snapshot])
        let (model, task) = try await Self.start(host)
        defer { task.cancel() }

        await host.bridge.send(stdout: Self.paneEvent("w1:pA"), toExecution: 1)

        try await waitUntil { await host.previewReads.count >= 2 }
        let commands = await host.previewReads
        #expect(commands.count == 2)
        #expect(try Self.panes(in: commands.element(at: 0)) == Self.panes)
        #expect(try Self.panes(in: commands.element(at: 1)) == ["w1:pA"])
        #expect(model.previews["w1:p6"] != nil, "沒有重讀的 Agent 保留預覽")
    }

    @Test("事件指名的 pane:只讀那一個 Agent")
    func namedPaneReadsOnlyThatAgent() async throws {
        let host = try await Self.makeHost(thenSnapshots: [Self.snapshot])
        let (_, task) = try await Self.start(host)
        defer { task.cancel() }

        await host.bridge.send(stdout: Self.paneEvent("w1:pB"), toExecution: 1)

        try await waitUntil { await host.previewReads.count >= 2 }
        let commands = await host.previewReads
        #expect(commands.count == 2)
        #expect(try Self.panes(in: commands.element(at: 1)) == ["w1:pB"])
    }

    @Test("事件沒指名 pane、快照也沒變：不讀預覽")
    func unchangedSnapshotReadsNothing() async throws {
        let host = try await Self.makeHost(thenSnapshots: [Self.snapshot, Self.snapshot])
        let (_, task) = try await Self.start(host)
        defer { task.cancel() }

        await host.bridge.send(stdout: Self.workspaceEvent, toExecution: 1)
        try await waitUntil { await host.bridge.executions.count == 4 }
        await host.bridge.send(stdout: Self.paneEvent("w1:pA"), toExecution: 1)

        try await waitUntil { await host.bridge.consumedAll(executions: 5) }
        try await waitUntil { await host.previewReads.count >= 2 }
        #expect(await host.previewReads.count == 2, "workspace 事件不讀預覽，只有指名 w1:pA 的那次")
    }

    @Test("快照裡狀態變了的 Agent 合併成一個請求讀")
    func statusChangesReadChangedAgentsInOneRequest() async throws {
        let changed = FakeReply.recorded("session.snapshot.ndjson") {
            SnapshotEdit.agent("w1:p6", in: &$0) { $0["agent_status"] = "working" }
            SnapshotEdit.agent("w1:pB", in: &$0) { $0["agent_status"] = "blocked" }
        }
        let host = try await Self.makeHost(thenSnapshots: [changed, changed])
        let (_, task) = try await Self.start(host)
        defer { task.cancel() }

        await host.bridge.send(stdout: Self.workspaceEvent, toExecution: 1)

        try await waitUntil { await host.previewReads.count >= 2 }
        // 哨兵:再一個事件的讀取排在後面;前一個事件若多讀了一次,這裡的內容與數量就不同。
        await host.bridge.send(stdout: Self.paneEvent("w1:p6"), toExecution: 1)
        try await waitUntil { await host.previewReads.count >= 3 }
        let commands = await host.previewReads
        #expect(commands.count == 3)
        #expect(try Self.panes(in: commands.element(at: 1)) == ["w1:p6", "w1:pB"])
        #expect(try Self.panes(in: commands.element(at: 2)) == ["w1:p6"])
    }

    @Test("Spaces 檢視的版面事件：只重讀快照，不讀預覽")
    func layoutEventReadsNoPreviews() async throws {
        let host = try await Self.makeHost(thenSnapshots: [Self.snapshot, Self.snapshot])
        let model = AgentListModel(client: HerdrClient(channel: host), transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)), sleep: RecordingSleeper().sleep)
        model.subscribesToLayout = true
        let task = Task { await model.run() }
        defer { task.cancel() }
        try await waitUntil { await host.bridge.executions.count == 3 }
        try await waitUntil { try await host.bridge.executions.element(at: 2).closed }
        try await waitUntil { await MainActor.run { !model.previews.isEmpty } }
        let readsBefore = await host.previewReads.count

        await host.bridge.send(stdout: Self.layoutUpdatedEvent, toExecution: 1)

        try await waitUntil { await host.bridge.executions.count == 4 }
        // 哨兵:點名 w1:p6 的事件讀一次預覽;版面事件若讀過預覽,數量或內容就不同。
        await host.bridge.send(stdout: Self.paneEvent("w1:p6"), toExecution: 1)
        try await waitUntil { await host.previewReads.count > readsBefore }
        let commands = await host.previewReads
        #expect(commands.count == readsBefore + 1)
        #expect(try Self.panes(in: #require(commands.last)) == ["w1:p6"])
        #expect(try await host.bridge.executions.element(at: 1).stdinText.contains(#""type":"layout.updated""#))
    }

    @Test("列表可見時，一直在工作、狀態沒變的 Agent 每 30 秒合併成一個預覽請求(帶已知版本:沒變只回 unchanged,不另外問大小)")
    func workingAgentsRefreshEvery30Seconds() async throws {
        let host = try await Self.makeHost(thenSnapshots: [])
        let shell = await host.shell
        let pAPath = ".claude/projects/-Users-demo-Projects/00000000-0000-0000-0000-000000000002.jsonl"
        try shell.write(Fixtures.transcript(), to: pAPath)
        try shell.write(Fixtures.transcript(), to: ".claude/projects/-Users-demo-Projects-recipe-box/00000000-0000-0000-0000-000000000003.jsonl")
        let clock = SimulatedClock()
        let model = AgentListModel(client: HerdrClient(channel: host), transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)), sleep: clock.sleep)
        let task = Task { await model.run() }
        defer { task.cancel() }
        try await waitUntil { await host.bridge.executions.count == 3 }
        try await waitUntil { try await host.bridge.executions.element(at: 2).closed }
        try await waitUntil { await host.previewReads.count == 1 }
        try await waitUntil { await MainActor.run { model.previews["w1:pA"] != nil } }
        let previewBefore = model.previews["w1:pA"]

        try await waitUntil { await clock.nextDeadline != nil }
        await clock.advance(to: .seconds(30))

        try await waitUntil { await host.previewReads.count >= 2 }
        try await waitUntil { await clock.nextDeadline == .seconds(60) }
        var commands = await host.previewReads
        #expect(commands.count == 2, "不另外問對話紀錄大小")
        #expect(try Self.panes(in: commands.element(at: 1)) == ["w1:pA", "w1:pB"])
        #expect(model.previews["w1:pA"] == previewBefore, "沒變：保留預覽")

        try shell.append(Self.newReply, to: pAPath)
        await clock.advance(to: .seconds(60))
        try await waitUntil { await MainActor.run { model.previews["w1:pA"]?.text == "新的回覆" } }
        commands = await host.previewReads
        #expect(commands.count == 3)
    }

    @Test("其他 Agent 的事件不延後工作中 Agent 的 30 秒預覽更新:從上次定期更新起算，中間讀了快照也不重新計時")
    func otherAgentEventsDoNotPostponeWorkingRefresh() async throws {
        let host = try await Self.makeHost(thenSnapshots: [Self.snapshot])
        let shell = await host.shell
        try shell.write(Fixtures.transcript(), to: ".claude/projects/-Users-demo-Projects/00000000-0000-0000-0000-000000000002.jsonl")
        try shell.write(Fixtures.transcript(), to: ".claude/projects/-Users-demo-Projects-recipe-box/00000000-0000-0000-0000-000000000003.jsonl")
        let clock = SimulatedClock()
        let model = AgentListModel(client: HerdrClient(channel: host), transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)), sleep: clock.sleep)
        let task = Task { await model.run() }
        defer { task.cancel() }
        try await waitUntil { await host.bridge.executions.count == 3 }
        try await waitUntil { try await host.bridge.executions.element(at: 2).closed }
        try await waitUntil { await host.previewReads.count == 1 }
        try await waitUntil { await clock.nextDeadline == .seconds(30) }
        await clock.advance(to: .seconds(20))

        await host.bridge.send(stdout: Self.paneEvent("w1:p6"), toExecution: 1)
        try await waitUntil { await host.previewReads.count == 2 }
        await clock.advance(to: .seconds(30))

        try await waitUntil { await host.previewReads.count == 3 }
        let commands = await host.previewReads
        #expect(try Self.panes(in: commands.element(at: 1)) == ["w1:p6"])
        #expect(try Self.panes(in: commands.element(at: 2)) == ["w1:pA", "w1:pB"])
    }

    @Test("預覽重讀沒變(unchanged)：不通知觀察者(#582)")
    func unchangedPreviewReadDoesNotNotifyObservers() async throws {
        let host = try await Self.makeHost(thenSnapshots: [Self.snapshot, Self.snapshot])
        let (model, task) = try await Self.start(host)
        defer { task.cancel() }
        try await waitUntil { await MainActor.run { model.previews["w1:p6"] != nil } }
        let readsBefore = await host.previewReads.count

        let changed = ObservedChange()
        withObservationTracking {
            _ = model.previews
        } onChange: {
            changed.happened = true
        }
        await host.bridge.send(stdout: Self.paneEvent("w1:p6"), toExecution: 1)
        try await waitUntil { await host.previewReads.count > readsBefore }
        // 預覽的讀取依序進行:下一次讀取開始,代表上一次的結果已套用完。
        await host.bridge.send(stdout: Self.paneEvent("w1:p6"), toExecution: 1)
        try await waitUntil { await host.previewReads.count > readsBefore + 1 }
        #expect(!changed.happened, "主機回 unchanged、預覽沒變，不該通知")
    }
}
