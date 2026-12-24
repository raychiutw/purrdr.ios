import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrNotificationContent
import PurrdrTestSupport
import Testing

/// 其他對話來源的推播(#1604):pane id 帶來源前綴、app 原樣使用不解析;對話已經不在主機上就回聊天列表說明。
/// 來源用虛構名稱:功能不認名稱。
@Suite("其他對話來源:點通知")
@MainActor
struct AgentSourcePushTests {
    nonisolated private static let paneID = "nimbus:chat:0123456789abcdef0123456789abcdef"
    private static let route = PushRoute(keyHash: "abc", paneID: paneID)
    private static var chatRoute: ChatRoute { ChatRoute(host: .host(HostsModelTests.studio.id), paneID: paneID) }

    nonisolated private static func chat(_ paneID: String = paneID) -> Agent {
        Agent(
            paneID: paneID, workspaceID: nil, kind: "claude", status: .blocked,
            source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.read]))
    }

    nonisolated private static func snapshot(
        agents: [Agent] = [], panes: [Pane] = [], sources: [AgentSourceStatus.State] = [.available],
        herdrReady: Bool = true
    ) -> HostSnapshot {
        var snapshot = HostSnapshot(version: "", agents: agents, panes: panes)
        snapshot.agentSources = sources.enumerated().map {
            AgentSourceStatus(id: $0.offset == 0 ? "nimbus" : "cirrus", name: "Nimbus", state: $0.element)
        }
        if !herdrReady { snapshot.herdrUnreadiness = .notRunning }
        return snapshot
    }

    struct Rule: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let snapshot: HostSnapshot
        var paneID = AgentSourcePushTests.paneID
        let isGone: Bool
    }

    nonisolated private static let rules: [Rule] = [
        Rule(testDescription: "來源可用、清單上沒有:不在了", snapshot: snapshot(agents: [chat("nimbus:other")]), isGone: true),
        Rule(testDescription: "清單上有這段對話", snapshot: snapshot(agents: [chat()]), isGone: false),
        Rule(testDescription: "Pane 還在(Agent 結束了)", snapshot: snapshot(panes: [Pane(id: paneID, workspaceID: "w1", tabID: "w1:t1")]), isGone: false),
        Rule(testDescription: "自己的來源不能用:無從判斷", snapshot: snapshot(sources: [.notRunning]), isGone: false),
        Rule(testDescription: "別的來源不能用:不影響", snapshot: snapshot(sources: [.available, .notRunning]), isGone: true),
        Rule(testDescription: "herdr 沒在跑,來源的對話照樣能確定", snapshot: snapshot(herdrReady: false), isGone: true),
        Rule(testDescription: "herdr 沒在跑,herdr 的 Pane 不下結論", snapshot: snapshot(herdrReady: false), paneID: "w1:p1", isGone: false),
        Rule(testDescription: "herdr 在跑,herdr 的 Pane 不在清單上", snapshot: snapshot(), paneID: "w1:p1", isGone: true),
        Rule(testDescription: "不屬於任何來源的 pane:有來源不能用就不下結論", snapshot: snapshot(sources: [.available, .notRunning]), paneID: "w1:p1", isGone: false),
        Rule(testDescription: "只用 herdr 的主機維持原本的畫面", snapshot: snapshot(sources: []), isGone: false),
    ]

    @Test("什麼時候能確定對話已經不在主機上", arguments: rules)
    func goneRule(_ rule: Rule) {
        #expect(rule.snapshot.conversationIsGone(paneID: rule.paneID) == rule.isGone)
    }

    private static func setUp(
        _ snapshot: HostSnapshot?, appLock: AppLock? = nil
    ) async -> (navigation: TopNavigationModel, hosts: HostsModel, pairings: InMemoryPushPairingStore, host: FakeHostConnection) {
        let host = FakeHostConnection()
        if let snapshot {
            await host.stub(.snapshot, snapshot)
        } else {
            await host.stub(.snapshot, failure: SSHConnectionError.timedOut)
        }
        let store = MemoryHostStore()
        store.hosts = [HostsModelTests.studio]
        let pairings = InMemoryPushPairingStore()
        pairings.setKeyHash("abc", forHost: HostsModelTests.studio.id.uuidString)
        let channels = BridgesByAddress(["studio-mac": host])
        let service = PushSettingsModelTests.makeService(
            backend: HTTPStub(), tokens: InMemoryTokenStore(), platform: FakePushPlatform(), store: pairings)
        let hosts = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: channels.access(), push: service, makeChannel: channels.make)
        hosts.load()
        return (TopNavigationModel(appLock: appLock), hosts, pairings, host)
    }

    @Test("推播帶的前綴 pane id 原樣用來開那段對話,不改目前主機")
    func opensPrefixedPane() async {
        let setup = await Self.setUp(Self.snapshot(agents: [Self.chat()]))
        setup.hosts.select(.demo)
        let payload: [AnyHashable: Any] = ["aps": [:], "pairing": "abc", "pane": Self.paneID, "status": "blocked"]
        #expect(PushRoute(userInfo: payload) == Self.route)

        setup.navigation.tab = .files
        setup.navigation.openPush(Self.route, hosts: setup.hosts)
        await setup.navigation.pushedChatCheck?.value

        #expect(setup.navigation.tab == .chats)
        #expect(setup.navigation.selectedChat == Self.chatRoute)
        #expect(!setup.navigation.pushedChatIsGone)
        #expect(setup.hosts.selection == .demo)
    }

    @Test("對話已經不在:回聊天列表並說明")
    func goneReturnsToList() async {
        let setup = await Self.setUp(Self.snapshot(agents: [Self.chat("nimbus:other")]))
        setup.navigation.pushesChatsOnPath = true

        setup.navigation.openPush(Self.route, hosts: setup.hosts)
        await setup.navigation.pushedChatCheck?.value

        #expect(setup.navigation.selectedChat == nil)
        #expect(setup.navigation.chatsPath.isEmpty)
        #expect(setup.navigation.pushedChatIsGone)
    }

    @Test("連不上主機:留在對話(看快取與離線說明),不說它不在了")
    func offlineStays() async {
        let setup = await Self.setUp(nil)

        setup.navigation.openPush(Self.route, hosts: setup.hosts)
        await setup.navigation.pushedChatCheck?.value

        #expect(setup.navigation.selectedChat == Self.chatRoute)
        #expect(!setup.navigation.pushedChatIsGone)
    }

    @Test("手上只有舊清單、這次讀不到:不拿舊清單下結論(可能是剛開的對話)")
    func staleListDoesNotDecide() async {
        let setup = await Self.setUp(Self.snapshot())
        await setup.hosts.member(for: Self.chatRoute.host).list.updates.load()
        await setup.host.stub(.snapshot, failure: SSHConnectionError.timedOut)

        setup.navigation.openPush(Self.route, hosts: setup.hosts)
        await setup.navigation.pushedChatCheck?.value

        #expect(setup.navigation.selectedChat == Self.chatRoute)
        #expect(!setup.navigation.pushedChatIsGone)
    }

    @Test("讀主機期間使用者開了別的聊天:不把人拉走")
    func doesNotPullUserAway() async {
        let setup = await Self.setUp(Self.snapshot())
        let other = ChatRoute(host: .demo, paneID: "w1:p1")

        setup.navigation.openPush(Self.route, hosts: setup.hosts)
        // 確認的工作還沒開始跑(同在 main actor),使用者已經開了別的。
        setup.navigation.openChat(other)
        await setup.navigation.pushedChatCheck?.value

        #expect(setup.navigation.selectedChat == other)
        #expect(!setup.navigation.pushedChatIsGone)
    }

    @Test("App 鎖定中點通知:解鎖後才開,也才查對話還在不在")
    func waitsForUnlock() async {
        let lock = AppLock(authenticator: AppLockTests.ScriptedAuthenticator([.success]), defaults: AppLockTests.defaults(enabled: true))
        let setup = await Self.setUp(Self.snapshot(), appLock: lock)

        setup.navigation.openPush(Self.route, hosts: setup.hosts)
        #expect(setup.navigation.selectedChat == nil)
        #expect(setup.navigation.pushedChatCheck == nil)

        await lock.unlock()
        await setup.navigation.pushedChatCheck?.value
        #expect(setup.navigation.pushedChatIsGone)
    }

    @Test("說明經打斷仲裁呈現,按下就收掉")
    func explanationGoesThroughArbiter() throws {
        let center = InterruptionCenter()
        let recorder = RootPromptInterruptionsTests.Recorder()
        let state = RootPromptState(
            welcome: false, addAsConnectionMethod: nil, addAsConnectionMethodError: nil, leftBehind: nil, pushedChatIsGone: true)
        center.reconcile(
            RootPrompts.interruptions(state, actions: RootPromptInterruptionsTests.actions(recorder), center: center), owned: \.isRootPrompt)
        #expect(center.presented == .pushedChatGone)

        try #require(RootPromptInterruptionsTests.button("chats.pushedChatGone.ok", of: .pushedChatGone, in: center)).perform()
        #expect(recorder.calls == ["dismissPushedChatGone"])
        #expect(center.presented == nil)
    }

    struct Notice: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var title = "claude"
        var subtitle = "Studio Mac Pro · seed"
        var locKey = "An agent needs you."
        var locArgs: [String]?
        var pane: String = AgentSourcePushTests.paneID
        var sources: [String: [String: String]] = ["abc": ["nimbus": "Nimbus"]]
        let expected: PushNotificationEnrichment.Content
    }

    nonisolated private static func content(_ title: String, _ subtitle: String) -> PushNotificationEnrichment.Content {
        PushNotificationEnrichment.Content(title: title, subtitle: subtitle)
    }

    nonisolated private static let notices: [Notice] = [
        Notice(testDescription: "代號換成全名,副標題加來源", expected: content("Claude Code", "Studio… · Nimbus · seed")),
        Notice(testDescription: "別名也換", title: "claude-code", subtitle: "seed", expected: content("Claude Code", "Studio… · Nimbus · seed")),
        Notice(testDescription: "沒有 Agent:標題是資料夾,副標題只有主機", title: "seed", subtitle: "Studio Mac Pro",
               expected: content("seed", "Studio… · Nimbus")),
        Notice(testDescription: "副標題空白", title: "seed", subtitle: "", expected: content("seed", "Studio… · Nimbus")),
        Notice(testDescription: "佇列暫停的標題是資料夾,不換", title: "claude", subtitle: "Studio Mac Pro", locKey: "Queue paused in %@.",
               locArgs: ["claude"], expected: content("claude", "Studio… · Nimbus")),
        Notice(testDescription: "herdr 的 Pane 原樣", pane: "w1:p1", expected: content("claude", "Studio Mac Pro · seed")),
        Notice(testDescription: "查不到來源原樣", sources: [:], expected: content("claude", "Studio Mac Pro · seed")),
        Notice(testDescription: "別組配對的來源不套用", sources: ["other": ["nimbus": "Nimbus"]], expected: content("claude", "Studio Mac Pro · seed")),
    ]

    @Test("來源推播看得出主機、來源與 Agent;herdr 通知不變", arguments: notices)
    func notificationText(_ notice: Notice) {
        var alert: [String: Any] = ["title": notice.title, "subtitle": notice.subtitle, "loc-key": notice.locKey]
        alert["loc-args"] = notice.locArgs
        let payload: [AnyHashable: Any] = ["aps": ["alert": alert], "pairing": "abc", "pane": notice.pane, "status": "blocked"]
        let content = PushNotificationEnrichment.enriched(
            title: notice.title, subtitle: notice.subtitle, userInfo: payload, hostNames: ["abc": "Studio Mac Pro"], sourceNames: notice.sources)
        #expect(content == notice.expected)
    }
}
