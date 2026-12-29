import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// `/branch`(#1577、purrdr.host ADR-0039):同一個 Pane 的 `agent_session` 換成分支的 session,分支沿用原訊息的 id。
/// 開著的聊天改讀新紀錄;往上翻過的內容、輸入框草稿不丟,停在「已送達」的訊息對上新紀錄。
@MainActor
@Suite("對話:/branch 換 session")
struct ConversationBranchTests {
    typealias Page = TranscriptFeedChannelTests.Page
    private static let branchID = "00000000-0000-0000-0000-0000000000bb"

    private static func branchTarget() -> TranscriptTarget {
        let dialect = TranscriptDialect.claude
        return TranscriptTarget(
            dialect: dialect, location: dialect.location(kind: "id", value: branchID, cwd: "/Users/demo/Projects/garden-journal")!,
            key: .session(branchID))
    }

    /// 開啟原對話、往上翻一頁:顯示 o、a、b。
    private static func scrolledUp() async -> TranscriptFeedChannelTests.Setup {
        let setup = await TranscriptFeedChannelTests.setup(openPage: Page(
            reset: true, messages: [TranscriptFeedChannelTests.json("a"), TranscriptFeedChannelTests.json("b")], cursor: "c1", olderCursor: "o1"))
        _ = await TranscriptFeedChannelTests.opened(setup)
        await setup.channel.setOlderPages([Page(reset: false, messages: [TranscriptFeedChannelTests.json("o")])])
        await setup.feed.loadOlder()
        return setup
    }

    @Test("分支的快照接得上原對話:往上翻到的內容留著,接在新快照前面")
    func keepsOlderHistory() async throws {
        let setup = await Self.scrolledUp()
        #expect(setup.feed.messages.map(\.id) == ["o", "a", "b"])
        await setup.channel.setOpenPage(Page(
            reset: true, messages: [TranscriptFeedChannelTests.json("b"), TranscriptFeedChannelTests.json("c")], cursor: "c2", olderCursor: "o2"))

        _ = await setup.feed.bind(to: Self.branchTarget())
        _ = await setup.feed.read(Self.branchTarget())

        #expect(setup.feed.messages.map(\.id) == ["o", "a", "b", "c"])
        #expect(setup.feed.continuesPreviousSession)
        setup.feed.stopFollowing()
    }

    @Test("Pane 回收成不相干的聊天(沒有一則相同):舊內容整份換掉")
    func unrelatedSessionReplaces() async throws {
        let setup = await Self.scrolledUp()
        await setup.channel.setOpenPage(Page(reset: true, messages: [TranscriptFeedChannelTests.json("x")], cursor: "c2"))

        _ = await setup.feed.bind(to: Self.branchTarget())
        _ = await setup.feed.read(Self.branchTarget())

        #expect(setup.feed.messages.map(\.id) == ["x"])
        #expect(!setup.feed.continuesPreviousSession)
        setup.feed.stopFollowing()
    }

    @Test("只有 id 撞號、內容不同:不當成分支")
    func sameIDsDifferentContentReplaces() async throws {
        let setup = await Self.scrolledUp()
        await setup.channel.setOpenPage(Page(reset: true, messages: [TranscriptFeedChannelTests.json("b", "assistant", "別的聊天")], cursor: "c2"))

        _ = await setup.feed.bind(to: Self.branchTarget())
        _ = await setup.feed.read(Self.branchTarget())

        #expect(setup.feed.messages.map(\.id) == ["b"])
        setup.feed.stopFollowing()
    }

    @Test("同一個 session 的快照重送:照舊整份換上")
    func sameSessionResetStillReplaces() async throws {
        let setup = await Self.scrolledUp()

        await setup.channel.push(Page(reset: true, messages: [TranscriptFeedChannelTests.json("b")], cursor: "c2"))
        try await waitUntil { await MainActor.run { setup.feed.messages.map(\.id) == ["b"] } }
        setup.feed.stopFollowing()
    }

    @Test("保留舊訊息後往上翻一次:整頁重複就繼續翻,直到有新內容;不漏、不重複、順序正確")
    func loadOlderSkipsDuplicatePages() async throws {
        let json = { TranscriptFeedChannelTests.json($0) }
        let setup = await Self.scrolledUp()
        await setup.channel.setOpenPage(Page(reset: true, messages: [json("b"), json("c")], cursor: "c2", olderCursor: "o2"))
        _ = await setup.feed.bind(to: Self.branchTarget())
        _ = await setup.feed.read(Self.branchTarget())
        await setup.channel.setOlderPages([
            Page(reset: false, messages: [json("a")], olderCursor: "o3"),
            Page(reset: false, messages: [json("o")], olderCursor: "o4"),
            Page(reset: false, messages: [json("z")]),
        ])

        await setup.feed.loadOlder()

        #expect(setup.feed.messages.map(\.id) == ["z", "o", "a", "b", "c"])
        #expect(await setup.channel.olderCursors.suffix(3) == ["o2", "o3", "o4"])
        #expect(setup.feed.older == .reachedStart)
        setup.feed.stopFollowing()
    }

    @Test("剩下的整頁都重複:往上翻一次就明確到頂;舊分支多出來的訊息不在裡面")
    func loadOlderReachesStart() async throws {
        let json = { TranscriptFeedChannelTests.json($0) }
        let setup = await Self.scrolledUp()
        await setup.channel.push(Page(reset: false, messages: [json("old-only")], cursor: "c1b"))
        try await waitUntil { await MainActor.run { setup.feed.messages.map(\.id).contains("old-only") } }
        await setup.channel.setOpenPage(Page(reset: true, messages: [json("b"), json("c")], cursor: "c2", olderCursor: "o2"))
        _ = await setup.feed.bind(to: Self.branchTarget())
        _ = await setup.feed.read(Self.branchTarget())
        await setup.channel.setOlderPages([
            Page(reset: false, messages: [json("a")], olderCursor: "o3"), Page(reset: false, messages: [json("o")]),
        ])

        await setup.feed.loadOlder()

        #expect(setup.feed.messages.map(\.id) == ["o", "a", "b", "c"])
        #expect(setup.feed.older == .reachedStart)
        setup.feed.stopFollowing()
    }

    @Test("新 session 的第一份快照是空的:之後送來的內容仍和原本的比對、接回舊訊息")
    func emptyFirstSnapshot() async throws {
        let json = { TranscriptFeedChannelTests.json($0) }
        let setup = await Self.scrolledUp()
        await setup.channel.setOpenPage(Page(reset: true, messages: [], cursor: "c2"))
        _ = await setup.feed.bind(to: Self.branchTarget())
        _ = await setup.feed.read(Self.branchTarget())
        #expect(setup.feed.messages.isEmpty)

        await setup.channel.push(Page(reset: false, messages: [json("b"), json("c")], cursor: "c3"))
        try await waitUntil { await MainActor.run { setup.feed.messages.map(\.id) == ["o", "a", "b", "c"] } }

        #expect(setup.feed.continuesPreviousSession)
        setup.feed.stopFollowing()
    }

    // MARK: - 整個聊天

    private static let paneID = ConversationModelTests.paneID

    private struct Chat {
        let host: RoutingHost
        let shell: LocalShellHost
        let model: ConversationModel
        let drafts: DraftStore
    }

    private static func chat(
        offlineQueue: Bool = false, sendWhenDone: SendWhenDoneModel? = nil, clock: TestClock = TestClock()
    ) async throws -> Chat {
        let shell = try LocalShellHost.temporary()
        try shell.write(ConversationModelTests.fixture, to: ConversationModelTests.transcriptPath)
        let host = RoutingHost(shell: shell)
        let drafts = DraftStore()
        let stages = offlineQueue
            ? SendStages(offlineQueue: OfflineQueueStep(queue: OfflineQueueTests.queue())) : SendStages()
        let model = ConversationModel(
            client: HerdrClient(channel: host), transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)),
            paneID: paneID, knownSessionID: ConversationModelTests.sessionID, cache: InMemoryConversationCache(), clock: clock.clock,
            drafts: drafts, sendStages: stages, links: ConversationModel.HostLinks(sendWhenDoneQueue: sendWhenDone))
        await host.bridge.expect(HerdrCommand.bridge(), reply: ConversationModelTests.snapshot { $0["agent_status"] = "idle" })
        await model.poll()
        return Chat(host: host, shell: shell, model: model, drafts: drafts)
    }

    /// 寫出分支的對話紀錄(原內容加上 `extra`),下一次輪詢看到新的 session。
    private static func branch(_ chat: Chat, extra: String? = nil) async throws {
        var data = ConversationModelTests.fixture
        if let extra { data.append(Data((extra + "\n").utf8)) }
        try chat.shell.write(data, to: ".claude/projects/-Users-demo-Projects-garden-journal/\(branchID).jsonl")
        await chat.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationModelTests.snapshot {
            $0["agent_status"] = "idle"
            $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": branchID]
        })
        await chat.model.poll()
    }

    @Test("換 session 後草稿還在,重開聊天也還在(以新 session 存)")
    func draftSurvives() async throws {
        let chat = try await Self.chat()
        chat.model.draft = "打到一半"

        try await Self.branch(chat)

        #expect(chat.model.draft == "打到一半")
        #expect(chat.drafts.text(chatKey: Self.paneID, session: Self.branchID) == "打到一半")
    }

    @Test("停在「已送達」的訊息對上分支的紀錄")
    func deliveredEchoIsConfirmed() async throws {
        let chat = try await Self.chat()
        await chat.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationModelTests.snapshot { $0["agent_status"] = "idle" })
        await chat.host.bridge.expect(HerdrCommand.bridge(), reply: PromptReplies.prompted(delivery: nil))
        chat.model.draft = "分支後繼續"
        await chat.model.send()
        #expect(chat.model.echoes.count == 1)

        let line = try ConversationModelTests.fixtureLines.element(at: 6)
            .replacingOccurrences(of: "00000000-0000-4000-8000-000000000008", with: "00000000-0000-4000-8000-0000000000f8")
            .replacingOccurrences(of: "幫我把 CSV 匯出整理一下 🧾", with: "分支後繼續")
        try await Self.branch(chat, extra: line)

        #expect(chat.model.echoes.isEmpty)
    }

    /// 事件路徑:主機以 `pane.agent_detected` 通知換了 session,訂閱端讀快照、聊天重新綁定(不靠 app 比對任何文字)。
    /// 聊天沒有自己的輪詢節奏(睡眠不會到),換 session 只能從事件來。
    @Test("收到 pane.agent_detected:開著的聊天改綁新 session、讀新紀錄")
    func agentDetectedRebinds() async throws {
        #expect(EventSubscription.hostWide.contains(.init(.paneAgentDetected)))
        let shell = try LocalShellHost.temporary()
        try shell.write(ConversationModelTests.fixture, to: ConversationModelTests.transcriptPath)
        let line = try ConversationModelTests.fixtureLines.element(at: 6)
            .replacingOccurrences(of: "00000000-0000-4000-8000-000000000008", with: "00000000-0000-4000-8000-0000000000f8")
            .replacingOccurrences(of: "幫我把 CSV 匯出整理一下 🧾", with: "分支後的新訊息")
        var branched = ConversationModelTests.fixture
        branched.append(Data((line + "\n").utf8))
        try shell.write(branched, to: ".claude/projects/-Users-demo-Projects-garden-journal/\(Self.branchID).jsonl")

        func snapshot(session: String) -> Data {
            Fixtures.modifiedLine("session.snapshot.ndjson") {
                SnapshotEdit.agent(Self.paneID, in: &$0) {
                    $0["agent_status"] = "idle"
                    $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": session]
                }
            }
        }
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: snapshot(session: ConversationModelTests.sessionID))
        await connection.expectSubscription(wire: ConversationHostUpdatesTests.started)
        await connection.expect(.snapshot, wire: snapshot(session: ConversationModelTests.sessionID))
        await connection.expect(.snapshot, wire: snapshot(session: Self.branchID))
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        let live = Task { await updates.liveUpdates.attach() }
        defer { live.cancel() }
        try await waitUntil { await MainActor.run { updates.isSubscribed } }
        let model = ConversationModel(
            client: HerdrClient(connection: connection),
            transcripts: TranscriptReader(connection: ShellConversationConnection(host: RoutingHost(shell: shell))), paneID: Self.paneID,
            knownSessionID: nil, cache: InMemoryConversationCache(), clock: TestClock().clock, updates: updates)
        let neverFires = RecordingSleeper()
        let chat = Task { await model.run(sleep: neverFires.sleep) }
        defer { chat.cancel() }
        try await waitUntil { await MainActor.run { !model.entries.isEmpty } }
        #expect(!Self.shows(model, "分支後的新訊息"))

        let event = Data(#"{"event":"pane.agent_detected","data":{"pane_id":"w1:p6","workspace_id":"w1"}}"#.utf8)
        try await connection.send(event: event, toSubscription: 0)

        try await waitUntil { await MainActor.run { Self.shows(model, "分支後的新訊息") } }
    }

    private static func shows(_ model: ConversationModel, _ text: String) -> Bool {
        String(describing: model.entries).contains(text)
    }

    /// `/branch` 前排進離線佇列的訊息帶舊 session:不送進新對話,聊天說明原因、可放回輸入框。
    @Test("離線佇列帶舊 session:標示對話已變更,可放回輸入框")
    func offlineQueuedBeforeBranch() async throws {
        let chat = try await Self.chat(offlineQueue: true)
        let queue = try #require(chat.model.offlineQueue)
        _ = queue.enqueue(OutgoingPrompt(
            text: "斷線時打的", paneID: Self.paneID, expectedSession: ConversationModelTests.sessionID, createdAt: TestClock().now,
            workspaceID: "w1"))

        try await Self.branch(chat)
        try await waitUntil { await MainActor.run { chat.model.queuedPrompts.first?.problem != nil } }

        let entry = try #require(chat.model.queuedPrompts.first)
        #expect(entry.problem == .conversationChanged)
        chat.model.putBack(entry.id)
        #expect(chat.model.draft == "斷線時打的")
        #expect(chat.model.queuedPrompts.isEmpty)
    }


    /// 「做完再送」的佇列在主機上:換了 session 主機就暫停;聊天看得到原因,點編輯可放回輸入框。
    @Test("做完再送帶舊 session:分支後佇列仍在、顯示暫停原因,可放回輸入框")
    func sendWhenDoneAfterBranch() async throws {
        let host = FakeSendWhenDoneHost(queues: [
            SendWhenDoneQueue(
                paneID: Self.paneID, items: [SendWhenDoneItem(id: "q1", text: "做完跑測試", expectedSession: ConversationModelTests.sessionID)],
                pause: .sessionChanged),
        ])
        let queue = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let chat = try await Self.chat(sendWhenDone: queue)
        let running = Task { await queue.run() }
        defer { running.cancel() }
        try await waitUntil { await MainActor.run { queue.hasLoaded } }

        try await Self.branch(chat)

        #expect(chat.model.visibleSendWhenDoneQueue?.pause == .sessionChanged, "畫面依它顯示原因")
        #expect(chat.model.visibleSendWhenDoneQueue?.items.map(\.text) == ["做完跑測試"])
        await chat.model.editSendWhenDone("q1")
        #expect(chat.model.draft == "做完跑測試")
    }

    @Test("主機上的舊佇列真的排進對話列表")
    func sendWhenDoneQueueIsListed() async throws {
        let host = FakeSendWhenDoneHost(queues: [
            SendWhenDoneQueue(
                paneID: Self.paneID, items: [SendWhenDoneItem(id: "q1", text: "做完跑測試", expectedSession: ConversationModelTests.sessionID)]),
        ])
        let queue = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let clock = TestClock()
        let chat = try await Self.chat(sendWhenDone: queue, clock: clock)
        // 進入聊天的準備完成,列表才收得到內容。
        chat.model.beginOpen()
        await chat.model.poll()
        clock.advance(by: 1)
        chat.model.openTick()
        let running = Task { await queue.run() }
        defer { running.cancel() }
        try await waitUntil { await MainActor.run { queue.hasLoaded } }

        #expect(ConversationListContentBuilder.make(chat.model).ids.contains("sendWhenDone-q1"))
    }
}
