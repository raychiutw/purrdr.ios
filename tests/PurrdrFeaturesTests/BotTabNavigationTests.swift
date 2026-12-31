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

        navigation.openNewChat(.source(sourceID: "nimbus", kind: .bot))
        #expect(navigation.tab == .bots)
        #expect(navigation.pane(.bots).isNewChatOpen)
        #expect(!navigation.pane(.chats).isNewChatOpen)

        navigation.tab = .settings
        navigation.openNewChat(.chat)
        #expect(navigation.tab == .chats)
        #expect(navigation.pane(.chats).isNewChatOpen)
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
}
