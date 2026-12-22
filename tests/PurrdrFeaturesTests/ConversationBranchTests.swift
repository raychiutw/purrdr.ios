import Foundation
import PurrdrAgentFeatures
import PurrdrCore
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
            sessionKey: branchID)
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

    // MARK: - 整個聊天

    private static let paneID = ConversationModelTests.paneID

    private struct Chat {
        let host: RoutingHost
        let shell: LocalShellHost
        let model: ConversationModel
        let drafts: DraftStore
    }

    private static func chat() async throws -> Chat {
        let shell = try LocalShellHost.temporary()
        try shell.write(ConversationModelTests.fixture, to: ConversationModelTests.transcriptPath)
        let host = RoutingHost(shell: shell)
        let drafts = DraftStore()
        let model = ConversationModel(
            client: HerdrClient(channel: host), transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)),
            paneID: paneID, knownSessionID: ConversationModelTests.sessionID, cache: InMemoryConversationCache(), clock: TestClock().clock,
            drafts: drafts)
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

        let line = ConversationModelTests.fixtureLines[6]
            .replacingOccurrences(of: "00000000-0000-4000-8000-000000000008", with: "00000000-0000-4000-8000-0000000000f8")
            .replacingOccurrences(of: "幫我把 CSV 匯出整理一下 🧾", with: "分支後繼續")
        try await Self.branch(chat, extra: line)

        #expect(chat.model.echoes.isEmpty)
    }

    /// 事件路徑:主機以 `pane.agent_detected` 通知換了 session,訂閱端讀快照(不靠 app 比對任何文字)。
    @Test("主機更新來源訂了 pane.agent_detected")
    func subscribesAgentDetected() {
        #expect(EventSubscription.hostWide.contains(.init(.paneAgentDetected)))
    }
}
