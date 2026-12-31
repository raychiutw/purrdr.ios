import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Bot 分頁的落點(#1739):外部開啟的 Bot 對話在 Bot 分頁,返回到 Bot 列表;兩個分頁各記自己開著什麼。
@MainActor
@Suite("Bot 分頁:落點")
struct BotTabNavigationTests {
    static let chat = ChatRoute(host: .demo, paneID: "n:1")
    static let bot = ChatRoute(host: .demo, paneID: "n:3")

    static func make(loaded: Bool = true) async -> (TopNavigationModel, HostsModel) {
        let service = InMemoryHostService.serving(snapshots: [BotTabListTests.snapshot])
        let hosts = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), demoHostService: service, makeChannel: { _, _, _ in InertHostChannel() })
        hosts.load()
        hosts.enterDemoMode()
        if loaded { await hosts.agentList.load() }
        let navigation = TopNavigationModel(hosts: hosts)
        navigation.pushesChatsOnPath = true
        return (navigation, hosts)
    }

    @Test("通知、即時動態打開 Bot 對話:落在 Bot 分頁,返回到 Bot 列表")
    func externalBotChatLandsOnBotTab() async {
        let (navigation, hosts) = await Self.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }

        navigation.openPushDestination(.chat(Self.bot))

        #expect(navigation.tab == .bots)
        #expect(navigation.pane(.bots).chatsPath == [.chat(Self.bot)])
        #expect(navigation.pane(.chats).selectedChat == nil)

        navigation.back()
        #expect(navigation.tab == .bots)
        #expect(navigation.pane(.bots).chatsPath.isEmpty)
    }

    @Test("橫幅打開另一個分頁的對話:切過去,原分頁開著的留著")
    func bannerSwitchesTab() async {
        let (navigation, hosts) = await Self.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        navigation.openChat(Self.chat)

        navigation.openChat(Self.bot)

        #expect(navigation.tab == .bots)
        #expect(navigation.selectedChat == Self.bot)
        navigation.tab = .chats
        #expect(navigation.selectedChat == Self.chat)
    }

    @Test("列表還沒讀到就打開(冷啟動):知道是 Bot 之後移到 Bot 分頁")
    func unknownKindMovesOnceListed() async {
        let (navigation, hosts) = await Self.make(loaded: false)
        navigation.openPushDestination(.chat(Self.bot))
        #expect(navigation.tab == .chats)
        #expect(navigation.misplacedChat == nil)

        await hosts.agentList.load()
        #expect(navigation.misplacedChat == Self.bot)
        navigation.placeSelectedChats()

        #expect(navigation.tab == .bots)
        #expect(navigation.pane(.bots).selectedChat == Self.bot)
        #expect(navigation.pane(.chats).selectedChat == nil)
        #expect(navigation.pane(.chats).chatsPath.isEmpty)
    }

    @Test("「＋」的種類決定分頁;快捷鍵照目前分頁")
    func newItemOpensOnItsTab() async {
        let (navigation, hosts) = await Self.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }

        navigation.openNewItem(.bot)
        #expect(navigation.tab == .bots)
        #expect(navigation.pane(.bots).isNewItemOpen)
        #expect(!navigation.pane(.chats).isNewItemOpen)

        navigation.tab = .settings
        navigation.openNewItem(.chat)
        #expect(navigation.tab == .chats)
        #expect(navigation.pane(.chats).isNewItemOpen)
    }

    @Test("purrdr://testing-chat 打開 Bot 對話也在 Bot 分頁")
    func deepLinkedBotChat() async throws {
        let (navigation, hosts) = await Self.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        navigation.allowsTestingLinks = true

        navigation.open(try #require(URL(string: "\(TopNavigationModel.urlScheme)://testing-chat?host=demo&pane=n:3")))

        #expect(navigation.tab == .bots)
        #expect(navigation.selectedChat == Self.bot)
    }

    @Test("快捷鍵照分頁順序切換;聊天面板在 Bot 分頁也能開")
    func keyboardFollowsTabOrder() async {
        #expect(TopLevelTab.allCases == [.chats, .bots, .files, .traffic, .settings])
        #expect(KeyboardCommand.viewMenu.compactMap(\.tab) == TopLevelTab.allCases)
        #expect(KeyboardCommand.toggleConversationPanel.isEnabled(in: .init(hasSelectedConversation: true, tab: .bots)))
    }

    @Test("正開著只算畫面上看得到的那個:切到別的分頁就不算,切回來才算")
    func onlyTheChatOnScreenIsOpen() async {
        let (navigation, hosts) = await Self.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        navigation.openChat(Self.chat)
        #expect(hosts.agentList.visibleChats == [Self.chat])

        navigation.openChat(Self.bot)
        #expect(hosts.agentList.visibleChats == [Self.bot])

        for tab in [TopLevelTab.files, .traffic, .settings] {
            navigation.tab = tab
            #expect(hosts.agentList.visibleChats.isEmpty)
        }

        navigation.tab = .chats
        #expect(hosts.agentList.visibleChats == [Self.chat])
        navigation.back()
        #expect(hosts.agentList.visibleChats.isEmpty)
    }

    @Test("離線冷啟動點 Bot 通知:用這支手機上次知道的種類決定落點與返回")
    func rememberedKindDecidesLanding() async {
        let store = InMemoryChatSeenStore()
        let (_, seen) = await Self.make()
        seen.agentList.chatSeen = ChatSeenModel(store: store)
        let input = seen.agentList.chatSeenInput
        seen.agentList.chatSeen.observe(input.hosts, visible: input.visible)

        let (navigation, hosts) = await Self.make(loaded: false)
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        hosts.agentList.chatSeen = ChatSeenModel(store: store)
        navigation.openPushDestination(.chat(Self.bot))

        #expect(navigation.tab == .bots)
        navigation.back()
        #expect(navigation.tab == .bots)
        #expect(navigation.pane(.bots).chatsPath.isEmpty)

        hosts.agentList.chatSeen.forget(host: .demo)
        #expect(hosts.agentList.listKind(of: Self.bot) == nil)
    }

    @Test("Agent 暫時從快照消失:維持原來的分頁")
    func vanishedAgentKeepsItsTab() async {
        var gone = BotTabListTests.snapshot
        gone.agents.removeAll { $0.paneID == Self.bot.paneID }
        gone.panes = [Pane(id: Self.bot.paneID, workspaceID: "w1", tabID: "w1:t1")]
        let service = InMemoryHostService.serving(snapshots: [BotTabListTests.snapshot, gone])
        let hosts = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), demoHostService: service, makeChannel: { _, _, _ in InertHostChannel() })
        hosts.load()
        hosts.enterDemoMode()
        await hosts.agentList.load()
        let input = hosts.agentList.chatSeenInput
        hosts.agentList.chatSeen.observe(input.hosts, visible: input.visible)
        let navigation = TopNavigationModel(hosts: hosts)
        navigation.openPushDestination(.chat(Self.bot))

        await hosts.agentList.load()

        #expect(navigation.misplacedChat == nil)
        #expect(navigation.tab == .bots)
    }

    @Test("晚到的分頁移動:目標分頁已經開著別的聊天、舊的沒在看,只收掉舊的")
    func lateMoveDoesNotReplaceAnotherChat() async {
        let (navigation, hosts) = await Self.make(loaded: false)
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        let other = ChatRoute(host: .demo, paneID: "n:4")
        navigation.openPushDestination(.chat(Self.bot))
        navigation.pane(.bots).selectedChat = other
        navigation.tab = .bots
        await hosts.agentList.load()

        navigation.placeSelectedChats()

        #expect(navigation.tab == .bots)
        #expect(navigation.pane(.bots).selectedChat == other)
        #expect(navigation.pane(.chats).selectedChat == nil)
        #expect(hosts.agentList.visibleChats == [other])
    }

    @Test("晚到的分頁移動:正在看的那個聊天移過去後仍然開著")
    func lateMoveKeepsTheChatOnScreen() async {
        let (navigation, hosts) = await Self.make(loaded: false)
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        navigation.pane(.bots).selectedChat = ChatRoute(host: .demo, paneID: "n:4")
        navigation.openPushDestination(.chat(Self.bot))
        await hosts.agentList.load()

        navigation.placeSelectedChats()

        #expect(navigation.tab == .bots)
        #expect(navigation.selectedChat == Self.bot)
        #expect(hosts.agentList.visibleChats == [Self.bot])
    }

    @Test("⌘N 的指令名稱依分頁")
    func newItemCommandTitlePerTab() {
        #expect(KeyboardCommand.newChat.titleText(in: .init(tab: .chats)) == "New Chat")
        #expect(KeyboardCommand.newChat.titleText(in: .init(tab: .bots)) == "New Bot")
    }

    @Test("建立中切到別的分頁:完成後不拉回來,只在原分頁準備好,也不算正開著")
    func startedChatDoesNotPullBack() async {
        let (navigation, hosts) = await Self.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        navigation.openNewItem(.bot)
        navigation.tab = .chats

        navigation.showStartedChat(Self.bot, from: .bots)

        #expect(navigation.tab == .chats)
        #expect(navigation.pane(.bots).selectedChat == Self.bot)
        #expect(hosts.agentList.visibleChats.isEmpty)
    }

    @Test("建立中切走、原分頁已開著別的聊天:不蓋掉")
    func startedChatKeepsTheOpenChat() async {
        let (navigation, hosts) = await Self.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        let other = ChatRoute(host: .demo, paneID: "n:4")
        navigation.openChat(other)
        navigation.tab = .chats

        navigation.showStartedChat(Self.bot, from: .bots)

        #expect(navigation.tab == .chats)
        #expect(navigation.pane(.bots).selectedChat == other)
    }

    @Test("新增頁還在畫面上的分頁:完成就打開")
    func startedChatOpensOnItsTab() async {
        let (navigation, hosts) = await Self.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        navigation.openNewItem(.bot)

        navigation.showStartedChat(Self.bot, from: .bots)

        #expect(navigation.tab == .bots)
        #expect(navigation.selectedChat == Self.bot)
    }
}
