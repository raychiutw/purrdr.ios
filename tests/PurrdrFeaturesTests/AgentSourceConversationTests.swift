import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 其他對話來源的聊天與事件訂閱(#1601):讀不讀得到只看能力與參照,不談 herdr 整合;herdr 事件只訂 herdr 的 Pane。
@MainActor
@Suite("其他對話來源:聊天與訂閱")
struct AgentSourceConversationTests {
    typealias ReferenceHost = ConversationHostReferenceTests.ReferenceHost

    private static let paneID = "n:chat-1"

    private static func chat(_ capabilities: Set<ConversationCapability>, kind: String = "claude") -> Agent {
        Agent(
            paneID: paneID, workspaceID: nil, kind: kind, status: .idle, userTitle: "Seeds",
            conversationReference: capabilities.contains(.read) ? "ref-1" : nil,
            source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: capabilities))
    }

    private static func model(
        _ agent: Agent, pages: [HostServiceProtocol.ConversationPage] = []
    ) async -> (model: ConversationModel, fake: FakeHostConnection, host: ReferenceHost, provider: ScriptedIntegration) {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        let host = ReferenceHost(base: fake, openPages: pages)
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: paneID, knownSessionID: nil,
            cache: InMemoryConversationCache(), clock: TestClock().clock,
            links: .init(agentIntegration: AgentIntegrationModel.scripted(provider)))
        return (model, fake, host, provider)
    }

    @Test("沒有 session、種類不認得也照能力讀得到", arguments: ["claude", "nimbus-agent", ""])
    func readsByCapability(_ kind: String) async {
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let setup = await Self.model(Self.chat([.read], kind: kind), pages: [page])

        await setup.model.poll()

        #expect(setup.model.phase == .ready)
        #expect(await setup.host.opened.map(\.location) == [.hostReference("ref-1")])
    }

    @Test("讀不了時說明要到那個工具看,沒有 herdr 整合的提示,也不讀 Pane 畫面")
    func unreadableHasNoIntegrationPrompt() async {
        let setup = await Self.model(Self.chat([]))

        await setup.model.poll()
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.phase == .sourceUnreadable)
        #expect(setup.model.sourceName == "Nimbus")
        #expect(setup.model.integrationStatus == nil)
        #expect(setup.model.integrationOfferStatus == nil)
        #expect(setup.provider.calls.isEmpty)
        #expect(await setup.fake.typedCalls == ["readSnapshot"])
    }

    @Test("沒有 session 的來源聊天:快取鍵不當成 session id(列表、草稿)")
    func cacheKeyIsNotSessionID() async throws {
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.chat([.read])]))
        let host = ReferenceHost(base: fake, openPages: [page])
        let list = AgentListModel(client: HerdrClient(connection: host))
        await list.load()
        #expect(list.sessionID(ofPane: Self.paneID) == nil)

        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.chat([.read])]))
        let drafts = DraftStore()
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: Self.paneID,
            knownSessionID: list.sessionID(ofPane: Self.paneID), cache: InMemoryConversationCache(), clock: TestClock().clock,
            drafts: drafts)
        await model.poll()
        model.draft = "hello"

        // 草稿記的 session 不是假的 `pane:` 值:換一個真 session 查仍是同一份。
        #expect(drafts.text(chatKey: Self.paneID, session: "s-later") == "hello")
    }

    @Test("來源聊天不送只限 herdr Pane 的訊息(控制項、在場回報),還沒讀到快照時也一樣")
    func noHerdrPaneRequests() async {
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.chat([.read])]))
        let host = ReferenceHost(base: fake, openPages: [page])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: Self.paneID,
            knownSessionID: nil, knownAgent: Self.chat([.read]), cache: InMemoryConversationCache(), clock: TestClock().clock)
        let once: Sleep = { _ in throw CancellationError() }

        await model.reportPresence(sleep: once)
        await model.poll()
        await model.refreshControls()
        await model.reportPresence(sleep: once)

        #expect(await fake.typedCalls == ["readSnapshot"])
    }

    @Test("來源聊天:用量帶自己的 Pane 查,context 照對話給的顯示,唯讀裝置也一樣")
    func contextAndUsagePane() async {
        var page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        page.progress = .init(context: .init(tokens: 36_000, limit: 200_000))
        let setup = await Self.model(Self.chat([.read]), pages: [page])

        await setup.model.poll()
        await setup.model.refreshSessionStatusIfDue()

        #expect(setup.model.features.usage)
        #expect(setup.model.sourceUsagePaneID == Self.paneID)
        #expect(setup.model.displayProgress.contextPercent == 18)
        #expect(!setup.model.isSessionStatusLoading)
    }

    @Test("herdr 聊天的用量照舊:不帶 Pane")
    func herdrUsageHasNoPane() {
        let model = ConversationModel(
            client: HerdrClient(connection: FakeHostConnection()), transcripts: TranscriptReader(connection: FakeHostConnection()),
            paneID: "w1:p1", knownSessionID: nil, knownAgent: Agent(paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .idle),
            cache: InMemoryConversationCache(), clock: TestClock().clock)

        #expect(model.features.usage)
        #expect(model.sourceUsagePaneID == nil)
    }

    @Test("只能讀的來源聊天:沒有模型與權限模式、停止、送出評論與回覆的入口")
    func readOnlyCapabilityHidesEntries() async {
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        var agent = Self.chat([.read])
        agent.status = .working
        let setup = await Self.model(agent, pages: [page])

        await setup.model.poll()

        #expect(!setup.model.showsModelCapsule)
        #expect(!setup.model.supportsPermissionMode)
        #expect(!setup.model.canStop)
        #expect(!setup.model.canForceQuit)
        #expect(!setup.model.showsStopBar)
        #expect(!setup.model.canReply)
        #expect(!setup.model.canSendReview)
        setup.model.draft = "!ls"
        #expect(!setup.model.isShellMode)
    }

    private static func working(_ report: AgentStopReport) async -> (model: ConversationModel, fake: FakeHostConnection) {
        var agent = chat([.read, .send, .stop])
        agent.status = .working
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let setup = await model(agent, pages: [page])
        await setup.fake.setAdvertisedFeatures([.agentStop])
        await setup.fake.stub(.agentStop, report)
        await setup.model.poll()
        return (setup.model, setup.fake)
    }

    @Test("來源聊天按停止:已要求停止,不提供強制結束;Agent 停下後收起")
    func stopRequested() async {
        let setup = await Self.working(AgentStopReport(outcome: .accepted))
        #expect(setup.model.canStop)
        #expect(!setup.model.canForceQuit)

        await setup.model.stop()

        #expect(setup.model.stopPhase == .requested)
        var agent = Self.chat([.read, .send, .stop])
        agent.status = .working
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        await setup.model.poll()
        #expect(setup.model.stopPhase == .requested)
        agent.status = .idle
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        await setup.model.poll()
        #expect(setup.model.stopPhase == nil)
    }

    @Test("來源聊天無法確認有沒有停:之後仍在工作也不改口說還在跑")
    func stopUnconfirmed() async {
        let setup = await Self.working(AgentStopReport(outcome: .notStopped))
        await setup.model.stop()

        var agent = Self.chat([.read, .send, .stop])
        agent.status = .working
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        await setup.model.poll()

        #expect(setup.model.stopPhase == .unconfirmed)
        #expect(await setup.fake.requests.allSatisfy { !$0.contains("send_keys") })
    }

    private static func herdrPane(_ unready: HerdrUnreadiness?) -> HostSnapshot {
        var snapshot = HostSnapshot(
            version: "0.9.5",
            agents: [Agent(paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .idle), chat([.read])])
        if let unready {
            snapshot.agents.removeFirst()
            snapshot.herdrUnreadiness = unready
        }
        return snapshot
    }

    private static func run(
        _ snapshot: HostSnapshot, features: Set<HostServiceFeature>, subscriptions: Int, expected: Int? = nil
    ) async throws -> (fake: FakeHostConnection, updates: HostUpdates, task: Task<Void, Never>) {
        let fake = FakeHostConnection()
        await fake.setAdvertisedFeatures(features)
        for _ in 0..<6 { await fake.stub(.snapshot, snapshot) }
        for _ in 0..<(expected ?? subscriptions) { await fake.expectSubscription() }
        let updates = HostUpdates(client: HerdrClient(connection: fake), sleep: RecordingSleeper { _ in true }.sleep)
        let task = Task { await updates.run() }
        try await waitUntil { await fake.subscribeRequests.count == subscriptions }
        return (fake, updates, task)
    }

    @Test("主機有多來源:herdr 事件只訂 herdr 的 Pane,來源變動另一條訂閱,事件到了重讀")
    func subscribesSources() async throws {
        let setup = try await Self.run(Self.herdrPane(nil), features: [.agentSources], subscriptions: 2)
        defer { setup.task.cancel() }

        let requests = await setup.fake.subscribeRequests
        #expect(try requests.element(at: 0).compactMap(\.paneID) == ["w1:p1"])
        #expect(try !requests.element(at: 0).contains { $0.type == .agentSourcesChanged })
        #expect(try requests.element(at: 1) == [EventSubscription(.agentSourcesChanged)])

        try await waitUntil { setup.updates.isSubscribed }
        let reads = await setup.fake.typedCalls.filter { $0 == "readSnapshot" }.count
        try await setup.fake.send(.event(name: "agent_sources.changed", paneID: nil), toSubscription: 1)
        try await waitUntil { await setup.fake.typedCalls.filter { $0 == "readSnapshot" }.count > reads }
    }

    @Test("沒有 herdr:只訂來源變動,列表照常")
    func subscribesOnlySourcesWithoutHerdr() async throws {
        let setup = try await Self.run(Self.herdrPane(.notInstalled), features: [.agentSources], subscriptions: 1)
        defer { setup.task.cancel() }

        #expect(await setup.fake.subscribeRequests == [[EventSubscription(.agentSourcesChanged)]])
        try await waitUntil { setup.updates.isSubscribed }
        #expect(setup.updates.phase == .loaded)
    }

    @Test("主機沒宣告多來源:訂閱內容與原本相同")
    func unchangedWithoutFeature() async throws {
        var snapshot = Self.herdrPane(nil)
        snapshot.agents.removeLast()
        // 多備一條:若誤訂了來源變動,它會出現在紀錄裡。
        let setup = try await Self.run(snapshot, features: [], subscriptions: 1, expected: 2)
        defer { setup.task.cancel() }
        // 訂閱建立後才看紀錄:兩條訂閱是在同一步裡依序送出的。
        try await waitUntil { setup.updates.isSubscribed }

        #expect(await setup.fake.subscribeRequests == [[.agentStatusChanged(paneID: "w1:p1")] + EventSubscription.hostWide])
    }

    @Test("還不知道是哪一種聊天:沒有任何入口,不送只限 herdr Pane 的訊息")
    func unknownOrigin() async {
        let fake = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: fake), transcripts: TranscriptReader(connection: fake), paneID: "n:chat-1",
            knownSessionID: nil, cache: InMemoryConversationCache(), clock: TestClock().clock)

        await model.refreshControls()

        #expect(model.features == ConversationFeatures(origin: nil))
        #expect(!model.canReply)
        #expect(await fake.typedCalls.isEmpty)
    }

    @Test("還不知道是哪一種聊天時不回報在場;讀到是 herdr 的之後,下一輪就開始回報")
    func presenceStartsOnceOriginIsKnown() async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [Agent(paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .idle)]))
        await fake.stub(.reportPresence)
        let model = ConversationModel(
            client: HerdrClient(connection: fake), transcripts: TranscriptReader(connection: fake), paneID: "w1:p1",
            knownSessionID: nil, cache: InMemoryConversationCache(), clock: TestClock().clock)
        var waits: [Duration] = []

        await model.reportPresence { duration in
            try await MainActor.run {
                waits.append(duration)
                if waits.count == 2 { throw CancellationError() }
            }
            #expect(await fake.typedCalls.allSatisfy { !$0.hasPrefix("reportPresence") })
            await model.poll()
        }

        #expect(waits == [.seconds(2), .seconds(30)])
        #expect(await fake.typedCalls.filter { $0.hasPrefix("reportPresence w1:p1") }.count == 1)
    }

    @Test(
        "主機拒收送出:重讀到在等回答就請先回答,否則照實說沒收下;草稿都留著",
        arguments: [(AgentStatus.blocked, SendNotice.needsAnswer), (.idle, .actionRefused), (.working, .actionRefused)])
    func refusedSend(_ status: AgentStatus, _ notice: SendNotice) async {
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        var agent = Self.chat([.read, .send])
        let setup = await Self.model(agent, pages: [page])
        await setup.model.poll()
        // 送出前的確認還沒在等;被拒後重讀到的才是現在的狀態。
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        agent.status = status
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        await setup.fake.stub(.agentPrompt, failure: HerdrError.herdr(code: "agent_action_refused", message: ""))
        setup.model.draft = "hello"

        await setup.model.send()

        #expect(setup.model.notice == notice)
        #expect(setup.model.draft == "hello")
    }

    @Test("送出時主機回來源無法使用:用翻譯好的說明,不顯示主機原文")
    func sendRejectedBySource() async {
        let fake = FakeHostConnection()
        await fake.stub(.agentPrompt, failure: HostServiceError.agentSourceUnavailable(message: "not running"))
        let delivery = PromptDelivery(client: HerdrClient(connection: fake), sleep: RecordingSleeper { _ in true }.sleep)

        let outcome = await delivery.send("hi", to: Agent(paneID: "n:chat-1", workspaceID: nil, kind: "claude", status: .idle))

        #expect(outcome == .sourceUnavailable)
    }

    private struct HostSkills: SlashDiscovering {
        var agent: String
        var prefix = "/"
        func catalog(cwd: String?, transcriptPath: String?, paneID: String?) async -> SlashCatalog {
            SlashCatalog.merged([(.builtIn, SlashCommand(name: "model", summary: "Built-in"))], isComplete: true)
        }
        func agentSkills(paneID: String) async throws -> AgentSkillList? {
            AgentSkillList(
                catalog: SlashCatalog.merged([(.project, SlashCommand(name: "seed-plan", summary: "Plan seeds", prefix: prefix))], isComplete: true),
                agent: agent)
        }
    }

    private static func slashModel(
        _ kind: String, _ skills: HostSkills, _ features: Set<HostServiceFeature>, over time: [Set<ConversationCapability>] = [[.send]]
    ) async -> ConversationModel {
        let fake = FakeHostConnection()
        await fake.setAdvertisedFeatures(features)
        for capabilities in time {
            await fake.stub(.snapshot, HostSnapshot(version: "", agents: [chat(capabilities, kind: kind)]))
        }
        return ConversationModel(
            client: HerdrClient(connection: fake), transcripts: TranscriptReader(connection: fake), paneID: paneID, knownSessionID: nil,
            cache: InMemoryConversationCache(), clock: TestClock().clock, slashDiscovery: skills)
    }

    @Test("選單列出這個 Agent 自己的 skill;內建指令是終端機的操作,不列", arguments: [
        ("claude", "claude_code", "/"), ("codex", "codex", "$"), ("antigravity", "antigravity", "/"),
    ])
    func listsTheAgentsSkills(_ kind: String, _ reported: String, _ prefix: String) async {
        let model = await Self.slashModel(kind, HostSkills(agent: reported, prefix: prefix), [.slashListAgents, .slashListSources])

        model.draft = prefix
        await model.slash.load()

        #expect(model.slash.isVisible)
        #expect(model.slash.commands.map(\.name) == ["seed-plan"])
    }

    @Test("這種 Agent 沒有 skill 選單:主機回了清單也不用")
    func noMenuForAgentsWithoutSkills() async {
        let model = await Self.slashModel("opencode", HostSkills(agent: "opencode"), [.slashListAgents, .slashListSources])

        model.draft = "/"
        await model.slash.load()

        #expect(!model.slash.isVisible)
    }

    @Test("對話改成貼到群組:已載入的選單跟著收掉")
    func menuGoesAwayWhenPostingToGroup() async {
        let model = await Self.slashModel(
            "claude", HostSkills(agent: "claude_code"), [.slashListAgents, .slashListSources], over: [[.send], [.postToGroup]])
        await model.poll()
        model.draft = "/"
        await model.slash.load()
        #expect(model.slash.isVisible)

        await model.poll()
        await model.slash.backgroundReload?.wait()

        #expect(!model.slash.isVisible)
    }

    @Test("主機服務還不能列其他來源的 skill,或回了別的 Agent:沒有選單", arguments: [
        (Set<HostServiceFeature>([.slashListAgents]), "claude_code"), (Set<HostServiceFeature>([.slashListAgents, .slashListSources]), "codex"),
    ])
    func noMenuWithoutSupport(_ features: Set<HostServiceFeature>, _ reported: String) async {
        let model = await Self.slashModel("claude", HostSkills(agent: reported), features)

        model.draft = "/"
        await model.slash.load()

        #expect(!model.slash.isVisible)
    }
}
