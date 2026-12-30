import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 其他對話來源的建議提示詞(#1728):只讀主機隨對話推送的 `suggestion`,不讀 Pane 畫面。
@MainActor
@Suite("其他對話來源:建議提示詞")
struct AgentSourceSuggestionTests {
    typealias ReferenceHost = ConversationHostReferenceTests.ReferenceHost
    typealias Page = HostServiceProtocol.ConversationPage

    private static let paneID = "n:chat-1"

    private static func chat(
        _ status: AgentStatus = .idle, capabilities: Set<ConversationCapability> = [.read, .send]
    ) -> Agent {
        Agent(
            paneID: paneID, workspaceID: nil, kind: "claude", status: status, userTitle: "Seeds", conversationReference: "ref-1",
            source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: capabilities))
    }

    private static func page(_ suggestion: String??, reset: Bool = false, message: String? = nil) -> Page {
        var page = Page(reset: reset, messages: message.map { [ConversationHostReferenceTests.json($0)] } ?? [], cursor: "c")
        if let suggestion { page.suggestion = .init(text: suggestion) }
        return page
    }

    private struct Setup {
        let model: ConversationModel
        let fake: FakeHostConnection
        let host: ReferenceHost

        /// 推一頁並等它套用(以訊息出現為準)。
        @MainActor
        func push(_ suggestion: String??, message: String) async throws {
            await host.push(AgentSourceSuggestionTests.page(suggestion, message: message))
            try await waitUntil { await MainActor.run { model.items.contains { $0.id.hasPrefix(message) } } }
        }
    }

    private static func setup(
        _ opening: String??, status: AgentStatus = .idle, capabilities: Set<ConversationCapability> = [.read, .send]
    ) async -> Setup {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [chat(status, capabilities: capabilities)]))
        let host = ReferenceHost(base: fake, openPages: [page(opening, reset: true, message: "m1")])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: paneID, knownSessionID: nil,
            cache: InMemoryConversationCache(), clock: TestClock().clock)
        await model.poll()
        return Setup(model: model, fake: fake, host: host)
    }

    @Test("出現、更換、缺欄位不變、空物件拿掉")
    func followsHost() async throws {
        let setup = await Self.setup("跑測試")
        #expect(setup.model.suggestion == "跑測試")
        #expect(setup.model.topAccessory == .suggestion("跑測試"))

        try await setup.push("開 PR", message: "m2")
        #expect(setup.model.suggestion == "開 PR")

        try await setup.push(nil, message: "m3")
        #expect(setup.model.suggestion == "開 PR")

        try await setup.push(.some(nil), message: "m4")
        #expect(setup.model.suggestion == nil)
    }

    @Test("整頁重來(reset)沒帶建議:拿掉")
    func resetWithoutFieldClears() async throws {
        let setup = await Self.setup("跑測試")

        await setup.host.push(Self.page(nil, reset: true, message: "m2"))
        try await waitUntil { await MainActor.run { setup.model.items.contains { $0.id.hasPrefix("m2") } } }

        #expect(setup.model.suggestion == nil)
    }

    @Test("來源不能用:不顯示")
    func hiddenWhenSourceUnavailable() async {
        let setup = await Self.setup("跑測試")
        var snapshot = HostSnapshot(
            version: "", agents: [Agent(
                paneID: Self.paneID, workspaceID: nil, kind: "claude", status: .idle, userTitle: "Seeds",
                source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.read, .send]))])
        snapshot.agentSources = [AgentSourceStatus(id: "nimbus", name: "Nimbus", state: .notRunning)]
        await setup.fake.stub(.snapshot, snapshot)

        await setup.model.poll()

        #expect(setup.model.banner == .sourceUnavailable("Nimbus"))
        #expect(setup.model.suggestion == nil)
    }

    @Test("輸入列的文字當拒絕理由送出後:舊建議清掉")
    func clearedAfterDenyReason() async throws {
        let setup = await Self.setup("跑測試", capabilities: [.read, .send, .answer])
        let host = ConversationDenyReasonSendTests.Host()
        let requests = AgentRequestsModel(host: host)
        setup.model.agentRequests = requests
        let observing = Task { await requests.observe() }
        defer { observing.cancel() }
        try await pollWhile(interval: .milliseconds(10)) { !host.subscribed.withLock({ $0 }) }
        let deny = HostServiceProtocol.PermissionOption(index: 0, suggestionJson: "{}", label: "No", semantic: .deny, acceptsText: true)
        host.push(.snapshot([HostServiceProtocol.AgentRequest(
            agentRequestId: "a", kind: .permission, paneId: Self.paneID, sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Bash", toolInputJson: "{}", options: [deny]))]))
        try await pollWhile(interval: .milliseconds(10)) { !requests.isLive }
        #expect(setup.model.sendsAsDenyReason)
        // 等你回覆時不顯示建議。
        #expect(setup.model.suggestion == nil)
        setup.model.draft = "改用 rg"

        await setup.model.send()

        #expect(host.answers.withLock { $0 } == [.denyWithReason("改用 rg")])
        #expect(requests.board.cards.first?.resolution == .answered)
        #expect(setup.model.suggestion == nil)
    }

    @Test("送出失敗、什麼都沒送到:原本的建議回來(主機不會重送沒改的建議)")
    func restoredWhenNothingSent() async {
        let setup = await Self.setup("跑測試")
        await setup.fake.stub(.agentPrompt, failure: HerdrError.herdr(code: "bad_request", message: "no"))
        setup.model.draft = "先別管"

        await setup.model.send()
        setup.model.draft = ""

        #expect(setup.model.suggestion == "跑測試")
    }

    @Test("主機沒推建議:不顯示,也不讀 Pane 畫面")
    func nothingWithoutHostField() async {
        let setup = await Self.setup(nil)

        #expect(setup.model.suggestion == nil)
        #expect(await setup.fake.typedCalls.allSatisfy { !$0.hasPrefix("paneScreenState") })
    }

    @Test("接受只填入輸入框;有字時不顯示,清空後再顯示")
    func acceptFillsDraft() async {
        let setup = await Self.setup("跑測試")

        setup.model.draft = "x"
        #expect(setup.model.suggestion == nil)
        setup.model.draft = ""
        #expect(setup.model.acceptSuggestion())
        #expect(setup.model.draft == "跑測試")
        #expect(await setup.fake.typedCalls.allSatisfy { !$0.hasPrefix("agentPrompt") })
    }

    @Test("送出後清掉;之後沒帶欄位的頁不會讓它回來")
    func clearedAfterSend() async throws {
        let setup = await Self.setup("跑測試")
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.chat()]))
        await setup.fake.stub(.agentPrompt)
        setup.model.draft = "好"

        await setup.model.send()
        #expect(setup.model.suggestion == nil)

        try await setup.push(nil, message: "m2")
        #expect(setup.model.suggestion == nil)
    }

    @Test("Agent 在工作中時不顯示")
    func hiddenWhileWorking() async {
        let setup = await Self.setup("跑測試", status: .working)

        #expect(setup.model.suggestion == nil)
    }

    @Test("離線時不顯示;連回來、主機沒改過就照舊顯示")
    func offline() async {
        let setup = await Self.setup("跑測試")
        await setup.fake.stub(.snapshot, failure: HostServiceError.unreachable)
        await setup.fake.stub(.snapshot, failure: HostServiceError.unreachable)

        await setup.model.poll()
        #expect(setup.model.isOffline)
        #expect(setup.model.suggestion == nil)

        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.chat()]))
        await setup.model.poll()
        #expect(setup.model.suggestion == "跑測試")
    }

    @Test("herdr 的聊天不理會對話頁帶的建議(只看畫面判讀)")
    func herdrIgnoresPageSuggestion() async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [Agent(paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .done, session: AgentSessionReference(kind: "id", value: "s1"))]))
        let host = ReferenceHost(base: fake, openPages: [Self.page("跑測試", reset: true, message: "m1")])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: "w1:p1", knownSessionID: nil,
            cache: InMemoryConversationCache(), clock: TestClock().clock)

        await model.poll()

        #expect(model.items.count == 1)
        #expect(model.suggestion == nil)
    }

    @Test("只有 Agent 訊息的開啟視窗算有可讀內容(能從快取還原、不往前補讀)")
    func mailIsReadable() {
        let mail = TranscriptMessage(
            id: "a", role: .system, date: nil,
            parts: [.agentMessages(AgentMessages(direction: .received, items: [AgentMail(name: nil, subject: nil, body: "x")]))])
        #expect(TranscriptFeed.hasReadableMessage(in: [mail]))
        #expect(TranscriptFeed.hasReadableMessage(in: [TranscriptMessage(id: "q", role: .assistant, date: nil, parts: [.quiet])]))
    }
}
