import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 列表沒在更新的期間(App 在背景、斷線、開著別的畫面),聊天多了訊息、狀態卻和之前一樣:回來後要排到最前面。
@MainActor
@Suite("列表停止更新後再回來的順序")
struct ListOrderAfterReconnectTests {
    typealias Preview = AgentListPreviewTests

    static let idleSnapshot = FakeReply.recorded("session.snapshot.ndjson") {
        for pane in Preview.panes { SnapshotEdit.agent(pane, in: &$0) { $0["agent_status"] = "idle" } }
    }

    static func reply(_ text: String, at time: String) -> Data {
        Data(#"{"type":"assistant","isSidechain":false,"message":{"role":"assistant","content":[{"type":"text","text":"\#(text)"}]},"uuid":"\#(UUID().uuidString)","timestamp":"2026-11-14T\#(time).000Z"}"#.utf8) + [0x0A]
    }

    static let gardenPath = ".claude/projects/-Users-demo-Projects-garden-journal/00000000-0000-0000-0000-000000000001.jsonl"
    static let projectsPath = ".claude/projects/-Users-demo-Projects/00000000-0000-0000-0000-000000000002.jsonl"
    static let recipePath = ".claude/projects/-Users-demo-Projects-recipe-box/00000000-0000-0000-0000-000000000003.jsonl"

    /// 畫面用的合併列表。
    static func merged(_ host: RoutingHost) -> (MergedAgentListModel, AgentListModel) {
        let client = HerdrClient(channel: host)
        let list = AgentListModel(
            client: client, transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)), sleep: RecordingSleeper().sleep)
        let merged = MergedAgentListModel()
        merged.update(sources: [.init(
            host: .demo, name: "Studio", icon: .default, list: list,
            actions: WorkspaceActionsModel(client: client, preferences: InMemoryChatPreferencesStore()))], selected: .demo)
        return (merged, list)
    }

    /// 畫面上的順序(預設排序:都閒置時就是最近活動在前)。
    static func order(_ merged: MergedAgentListModel) -> [String] { merged.chatRows(in: .chats).compactMap { $0.agent?.paneID } }

    /// 三個聊天都閒置,garden(`w1:p6`)最舊;列表已在更新中。
    static func start(thenReplies replies: [FakeReply]) async throws -> (RoutingHost, MergedAgentListModel, AgentListModel, Task<Void, Never>) {
        let shell = try LocalShellHost.temporary()
        try shell.write(reply("舊的", at: "00:01:00"), to: gardenPath)
        try shell.write(reply("中間", at: "00:02:00"), to: recipePath)
        try shell.write(reply("最新", at: "00:03:00"), to: projectsPath)
        let host = RoutingHost(shell: shell)
        for reply in [idleSnapshot, Preview.started, idleSnapshot] + replies {
            await host.bridge.expect(Preview.bridge, reply: reply)
        }
        let (merged, list) = merged(host)
        let visible = Task { await merged.run() }
        try await settle(host, executions: 3)
        try await waitUntil { await MainActor.run { list.previews.count == 3 } }
        #expect(order(merged) == ["w1:pA", "w1:pB", "w1:p6"])
        return (host, merged, list, visible)
    }

    /// 等第 `executions` 次讀取(快照)做完。
    static func settle(_ host: RoutingHost, executions: Int) async throws {
        try await waitUntil { await host.bridge.executions.count == executions }
        try await waitUntil { try await host.bridge.executions.element(at: executions - 1).closed }
    }

    /// 哨兵:點名另一個聊天的讀取排在後面,讀到它代表先前該讀的都讀完了。
    static func drainReads(_ host: RoutingHost, subscription: Int) async throws {
        await host.bridge.send(stdout: Preview.paneEvent("w1:pB"), toExecution: subscription)
        try await waitUntil { await host.previewReads.last?.contains("w1:pB") == true }
    }

    @Test("列表停止更新時,閒置的聊天多了訊息,回來仍是閒置:排到最前面")
    func newMessageWhileAwayMovesChatToTop() async throws {
        let (host, merged, _, visible) = try await Self.start(thenReplies: [Preview.started, Self.idleSnapshot, Self.idleSnapshot])
        visible.cancel()
        await visible.value

        try await host.shell.append(Self.reply("離開時的回覆", at: "00:09:00"), to: Self.gardenPath)
        let returned = Task { await merged.run() }
        defer { returned.cancel() }
        try await Self.settle(host, executions: 5)
        try await Self.drainReads(host, subscription: 3)

        #expect(Self.order(merged).first == "w1:p6")
    }

    @Test("連線中斷時,閒置的聊天多了訊息,重連後仍是閒置:排到最前面")
    func newMessageWhileDisconnectedMovesChatToTop() async throws {
        let (host, merged, list, visible) = try await Self.start(thenReplies: [Preview.started, Self.idleSnapshot, Self.idleSnapshot])
        defer { visible.cancel() }

        try await host.shell.append(Self.reply("斷線時的回覆", at: "00:09:00"), to: Self.gardenPath)
        await host.bridge.finish(execution: 1)
        list.retryNow()
        try await Self.settle(host, executions: 5)
        try await Self.drainReads(host, subscription: 3)

        #expect(Self.order(merged).first == "w1:p6")
    }

    @Test("往下拉重新載入:狀態沒變、卻多了訊息的聊天也重讀,排到最前面")
    func pullToReloadMovesChatToTop() async throws {
        let (host, merged, _, visible) = try await Self.start(thenReplies: [Self.idleSnapshot, Self.idleSnapshot])
        defer { visible.cancel() }

        try await host.shell.append(Self.reply("沒收到事件的回覆", at: "00:09:00"), to: Self.gardenPath)
        await merged.reload()

        // 只有這次重讀會帶來新訊息:等到它排上去就是讀到了。
        try await waitUntil { await MainActor.run { Self.order(merged).first == "w1:p6" } }
    }

    @Test("聊天畫面開著、訂閱沒斷,列表沒在看的期間多了訊息:回到列表就排到最前面")
    func newMessageWhileChatIsOpenMovesChatToTop() async throws {
        let (host, merged, list, visible) = try await Self.start(thenReplies: [Self.idleSnapshot, Self.idleSnapshot])
        let chat = Task { await list.updates.liveUpdates.attach() }
        defer { chat.cancel() }
        try await waitUntil { await MainActor.run { list.updates.liveUpdates.viewers == 2 } }
        visible.cancel()
        await visible.value

        try await host.shell.append(Self.reply("聊天中的回覆", at: "00:09:00"), to: Self.gardenPath)
        await host.bridge.send(stdout: Preview.paneEvent("w1:p6"), toExecution: 1)
        try await Self.settle(host, executions: 4)
        let returned = Task { await merged.run() }
        defer { returned.cancel() }
        try await waitUntil { await MainActor.run { list.updates.liveUpdates.viewers == 2 } }
        try await Self.drainReads(host, subscription: 1)

        #expect(Self.order(merged).first == "w1:p6")
    }

    @Test("斷線期間另一個 pane 關掉、重新訂閱被拒:先讀快照再訂閱,有新訊息的聊天仍排到最前面")
    func newMessageWhileAnotherPaneClosesMovesChatToTop() async throws {
        let (host, merged, list, visible) = try await Self.start(thenReplies: [
            .recorded("error.pane-not-found.ndjson"),
            Self.idleSnapshot, Preview.started, Self.idleSnapshot, Self.idleSnapshot,
        ])
        defer { visible.cancel() }

        try await host.shell.append(Self.reply("斷線時的回覆", at: "00:09:00"), to: Self.gardenPath)
        await host.bridge.finish(execution: 1)
        list.retryNow()
        try await Self.settle(host, executions: 7)
        try await Self.drainReads(host, subscription: 5)

        #expect(Self.order(merged).first == "w1:p6")
    }
}
