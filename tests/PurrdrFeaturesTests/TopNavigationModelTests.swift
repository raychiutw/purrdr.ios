import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

@MainActor
@Suite("iPhone 頂層導覽")
struct TopNavigationModelTests {
    @Test("建立中離開新增頁(之後又開一次):回來的結果不算這一次,不跳進新聊天")
    func resultAfterLeavingDoesNotOpen() {
        let model = TopNavigationModel()
        model.openNewItem()
        let visit = model.pane(.chats).newItemVisit
        model.pane(.chats).isNewItemOpen = false
        #expect(!model.pane(.chats).finishNewItem(startedIn: visit))

        model.openNewItem()
        #expect(!model.pane(.chats).finishNewItem(startedIn: visit))
        #expect(model.pane(.chats).isNewItemOpen)
        #expect(model.pane(.chats).finishNewItem(startedIn: model.pane(.chats).newItemVisit))
        #expect(!model.pane(.chats).isNewItemOpen)
    }

    @Test("深層連結 purrdr://settings 切到設定 tab,收起 sheet,不開帳號 sheet(#852)")
    func settingsDeepLinkSwitchesToSettingsTab() throws {
        let model = TopNavigationModel()
        model.tab = .files
        model.sheet = .welcome

        let handled = model.open(try #require(URL(string: "purrdr://settings")))

        #expect(handled)
        #expect(model.tab == .settings)
        #expect(model.sheet == nil)
        #expect(!model.pendingAccount)
    }

    @Test("鍵盤 ⌥⌘, 切到設定 tab 時一併收起 sheet(#848)")
    func settingsShortcutDismissesSheet() {
        let model = TopNavigationModel()
        model.sheet = .welcome

        model.perform(.settings, visibleAgents: [])

        #expect(model.tab == .settings)
        #expect(model.sheet == nil)
    }

    @Test("開帳號頁(#852):切到設定 tab,等設定 tab 推入帳號頁;收起 sheet")
    func openAccountSelectsSettingsTab() {
        let model = TopNavigationModel()
        model.tab = .files
        model.sheet = .welcome

        model.openAccount()

        #expect(model.tab == .settings)
        #expect(model.pendingAccount)
        #expect(model.sheet == nil)
    }

    @Test("帳號不再是 sheet(#852):TopLevelSheet 沒有 member")
    func accountIsNotASheet() throws {
        #expect(TopLevelSheet(rawValue: "member") == nil)
    }

    @Test("深層連結 purrdr://settings/host/<id>:切到設定 tab,帶著要開的主機(#851)")
    func settingsHostDeepLink() throws {
        let model = TopNavigationModel()
        model.tab = .files
        model.sheet = .welcome
        let id = UUID()

        let handled = model.open(try #require(URL(string: "purrdr://settings/host/\(id.uuidString)")))

        #expect(handled)
        #expect(model.tab == .settings)
        #expect(model.pendingSettingsHost == id)
        #expect(model.sheet == nil)
    }

    @Test("purrdr://settings/host/ 後面不是主機 id:不認得,不改畫面", arguments: ["purrdr://settings/host/not-a-uuid", "purrdr://settings/host", "purrdr://settings/other/x"])
    func settingsHostDeepLinkRejectsBadID(link: String) throws {
        let model = TopNavigationModel()
        model.tab = .files

        let handled = model.open(try #require(URL(string: link)))

        #expect(!handled)
        #expect(model.tab == .files)
        #expect(model.pendingSettingsHost == nil)
    }

    @Test("頂層有 5 個 tab:聊天、Bot、檔案、流量、設定(#848、#1739),預設停在聊天")
    func fiveTabsStartOnChats() {
        #expect(TopLevelTab.allCases == [.chats, .bots, .files, .traffic, .settings])
        #expect(TopNavigationModel().tab == .chats)
    }

    @Test("在此新增聊天:推入新增聊天並記下預選的主機與 Workspace;離開就清掉(#537、#621)")
    func startNewChatInWorkspace() {
        let model = TopNavigationModel()
        let host = HostSelection.host(UUID())

        model.startNewChat(inWorkspace: "w2", on: host)

        #expect(model.pane(.chats).isNewItemOpen)
        #expect(model.tab == .chats)
        #expect(model.sheet == nil, "新增聊天是 push,不是 sheet")
        #expect(model.pane(.chats).newItemPreselection == NewChatPreselection(host: host, workspaceID: "w2"))

        model.pane(.chats).isNewItemOpen = false
        #expect(model.pane(.chats).newItemPreselection == nil)
    }

    @Test("一般的新增聊天(快捷鍵)沒有預選,並切到聊天 tab")
    func plainNewChatHasNoPreselection() {
        let model = TopNavigationModel()
        model.tab = .files
        model.perform(.newChat, visibleAgents: [])
        #expect(model.pane(.chats).isNewItemOpen)
        #expect(model.tab == .chats)
        #expect(model.sheet == nil)
        #expect(model.pane(.chats).newItemPreselection == nil)
    }

    @Test("新增主機…:切到設定 tab 並直接進新增主機引導")
    func addHostSelectsHostsTab() {
        let model = TopNavigationModel()
        model.openAddHost()
        #expect(model.tab == .settings)
        #expect(model.pendingAddHost)
    }

    @Test("深層連結 purrdr://plus 切到設定 tab 開 Purrdr Plus 頁,不開 sheet(ADR-0030)")
    func plusDeepLinkOpensPlusPageInSettings() throws {
        let model = TopNavigationModel()
        model.sheet = .welcome

        let handled = model.open(try #require(URL(string: "purrdr://plus")))

        #expect(handled)
        #expect(model.tab == .settings)
        #expect(model.pendingPlus)
        #expect(model.sheet == nil)
        #expect(TopLevelSheet(rawValue: "plus") == nil, "付費牆不再是 sheet")
    }

    @Test("Plus 關閉(#676):purrdr://plus 不動作、不改任何狀態,也不當成已處理")
    func plusDeepLinkIsIgnoredWhenPlusIsOff() throws {
        let model = TopNavigationModel()
        model.offersPlus = false
        model.sheet = .welcome

        let handled = model.open(try #require(URL(string: "purrdr://plus")))

        #expect(!handled)
        #expect(!model.pendingPlus)
        #expect(model.sheet == .welcome)
    }

    @Test("UI 測試連結 purrdr://testing-content-size 換字級，只在開啟測試連結時生效")
    func testingContentSizeLinkChangesCategoryOnlyWhenAllowed() throws {
        let category = "UICTContentSizeCategoryAccessibilityXXXL"
        let link = try #require(URL(string: "purrdr://testing-content-size?category=\(category)"))
        let model = TopNavigationModel()

        #expect(!model.open(link))
        #expect(model.testingContentSizeCategory == nil)

        model.allowsTestingLinks = true
        #expect(model.open(link))
        #expect(model.testingContentSizeCategory == category)
        #expect(model.sheet == nil)

        // 沒帶 category 回到系統字級。
        #expect(model.open(try #require(URL(string: "purrdr://testing-content-size"))))
        #expect(model.testingContentSizeCategory == nil)
    }

    @Test("UI 測試連結 purrdr://testing-appearance 換淺色或深色，只在開啟測試連結時生效")
    func testingAppearanceLinkChangesStyleOnlyWhenAllowed() throws {
        let dark = try #require(URL(string: "purrdr://testing-appearance?style=dark"))
        let model = TopNavigationModel()

        #expect(!model.open(dark))
        #expect(model.testingAppearance == nil)

        model.allowsTestingLinks = true
        #expect(model.open(dark))
        #expect(model.testingAppearance == "dark")
        #expect(model.open(try #require(URL(string: "purrdr://testing-appearance"))))
        #expect(model.testingAppearance == nil)
    }

    @Test("UI 測試連結 purrdr://testing-chat 直接開聊天,只在開啟測試連結時生效;正式 app 不認得、不改任何狀態")
    func testingChatLinkOpensChatOnlyWhenAllowed() throws {
        let link = try #require(URL(string: "purrdr://testing-chat?host=demo&pane=w1:p1"))
        let model = TopNavigationModel()
        model.tab = .files
        model.sheet = .welcome

        #expect(!model.open(link))
        #expect(model.selectedChat == nil)
        #expect(model.tab == .files)
        #expect(model.sheet == .welcome)

        model.allowsTestingLinks = true
        #expect(model.open(link))
        #expect(model.selectedChat == ChatRoute(host: .demo, paneID: "w1:p1"))
        #expect(model.tab == .chats)
        #expect(model.sheet == nil)
    }

    @Test("UI 測試連結 purrdr://testing-chat 缺 pane 或主機看不懂:不開聊天、不當成已處理;窄視窗放進路徑")
    func testingChatLinkRejectsIncompleteLinks() throws {
        let model = TopNavigationModel()
        model.allowsTestingLinks = true
        model.pushesChatsOnPath = true

        #expect(!model.open(try #require(URL(string: "purrdr://testing-chat?host=demo"))))
        #expect(!model.open(try #require(URL(string: "purrdr://testing-chat?host=not-a-host&pane=w1:p1"))))
        #expect(!model.open(try #require(URL(string: "purrdr://testing-chat?pane=w1:p1"))))
        #expect(model.selectedChat == nil)

        #expect(model.open(try #require(URL(string: "purrdr://testing-chat?host=demo&pane=w2:p1"))))
        #expect(model.chatsPath == [.chat(ChatRoute(host: .demo, paneID: "w2:p1"))])
    }

    @Test("App 鎖定中收到 purrdr://testing-chat 延到解鎖後才開聊天")
    func lockedTestingChatLinkWaitsForUnlock() async throws {
        let lock = AppLock(authenticator: AppLockTests.ScriptedAuthenticator([.success]), defaults: AppLockTests.defaults(enabled: true))
        let model = TopNavigationModel(appLock: lock)
        model.allowsTestingLinks = true

        model.openExternal(try #require(URL(string: "purrdr://testing-chat?host=demo&pane=w1:p1")))
        #expect(model.selectedChat == nil, "鎖定中不該導航")

        await lock.unlock()
        #expect(model.selectedChat == ChatRoute(host: .demo, paneID: "w1:p1"))
    }

    @Test("已移除的主機分享連結(purrdr://host)不處理;配對連結選設定 tab,並帶著要匯入的連結")
    func hostLinkIsNotHandledButPairLinkIs() throws {
        let model = TopNavigationModel()
        model.tab = .files
        #expect(!model.open(URL(string: "purrdr://host?d=abc")!))
        #expect(model.tab == .files)
        #expect(model.pendingHostImport == nil)
        let link = URL(string: "purrdr://pair?address=https%3A%2F%2Fbox.tail1234.ts.net&code=K7QM-2XPA")!

        let handled = model.open(link)

        #expect(handled)
        #expect(model.tab == .settings)
        #expect(model.pendingHostImport == link)
    }

    @Test("點主機服務通知(#293、#1146):選設定 tab,帶著要開主機服務子頁的主機")
    func hostServiceNotificationOpensHostService() {
        let model = TopNavigationModel()
        model.tab = .files
        let hostID = UUID()

        model.openHostService(hostID)

        #expect(model.tab == .settings)
        #expect(model.pendingHostService == hostID)
        #expect(model.pendingSettingsHost == nil)
    }

    @Test("點聊天類通知(#668):不在聊天 tab 也切回聊天 tab、收起 sheet")
    func chatNotificationSelectsChatsTab() {
        let model = TopNavigationModel()
        model.tab = .files
        model.sheet = .welcome

        model.openPushDestination(.chat(ChatRoute(host: .demo, paneID: "w1:p1")))

        #expect(model.tab == .chats)
        #expect(model.sheet == nil)
    }

    @Test("點測試通知(沒有目的地)不換 tab,只收起 sheet(#668)")
    func testNotificationKeepsTab() {
        let model = TopNavigationModel()
        model.tab = .files
        model.sheet = .welcome

        model.openPushDestination(nil)

        #expect(model.tab == .files)
        #expect(model.sheet == nil)
    }

    @Test("點每日上限通知:切到設定 tab 並開帳號頁(#852)")
    func dailyLimitNotificationOpensAccount() {
        let model = TopNavigationModel()
        model.tab = .files
        model.openPushDestination(.accountNotifications)
        #expect(model.tab == .settings)
        #expect(model.pendingAccount)
        #expect(model.sheet == nil)
        #expect(model.pendingHostService == nil)
    }

    @Test("點主機離線／已恢復通知(#707、#1146):切到設定 tab 並開那台主機的詳細頁(不是連線設定或主機服務子頁)")
    func hostPageNotification() {
        let model = TopNavigationModel()
        let id = UUID()
        model.sheet = .welcome
        model.openPushDestination(.hostPage(id))
        #expect(model.tab == .settings)
        #expect(model.pendingSettingsHost == id)
        #expect(model.pendingHostService == nil)
        #expect(model.sheet == nil)
    }

    @Test("點新裝置核准通知(#1016):收起 sheet、回聊天 tab,信號指向被點的那台主機")
    func deviceApprovalNotificationReopensPrompt() {
        let model = TopNavigationModel()
        model.tab = .files
        model.sheet = .welcome
        let id = UUID()
        model.openPushDestination(.deviceApproval(id))
        #expect(model.tab == .chats)
        #expect(model.sheet == nil)
        #expect(model.deviceApprovalReopen == DeviceApprovalReopen(host: .host(id), count: 1))
        model.openPushDestination(.deviceApproval(id))
        #expect(model.deviceApprovalReopen.count == 2)
    }

    @Test("App 鎖定中點新裝置核准通知:解鎖後才切 tab 與重開提示(#1016)")
    func deviceApprovalNotificationWaitsForUnlock() async throws {
        let store = MemoryHostStore()
        store.hosts = [HostsModelTests.studio]
        let pairings = InMemoryPushPairingStore()
        pairings.setKeyHash("abc", forHost: HostsModelTests.studio.id.uuidString)
        let service = PushSettingsModelTests.makeService(
            backend: HTTPStub(), tokens: InMemoryTokenStore(), platform: FakePushPlatform(), store: pairings)
        let approvals = DeviceApprovalsModel(host: PushRouteEventTests.StubApprovalHost())
        await approvals.observe()
        let hosts = HostsModel(
            store: store, demoChannel: InertHostChannel(), push: service, deviceApprovalModels: { _ in approvals },
            makeChannel: ChannelFactory().make)
        hosts.load()

        let lock = AppLock(authenticator: AppLockTests.ScriptedAuthenticator([.success]), defaults: AppLockTests.defaults(enabled: true))
        let navigation = TopNavigationModel(appLock: lock)
        navigation.tab = .files
        navigation.openPush(PushRoute(keyHash: "abc", paneID: nil, event: "device_approval"), hosts: hosts)
        #expect(navigation.tab == .files)
        #expect(navigation.deviceApprovalReopen.count == 0)

        await lock.unlock()
        #expect(navigation.tab == .chats)
        #expect(navigation.deviceApprovalReopen == DeviceApprovalReopen(host: .host(HostsModelTests.studio.id), count: 1))
    }

    @Test("點方案用量通知(#794):切到設定 tab 並開所有主機用量頁")
    func planUsageNotificationOpensAllUsage() {
        let model = TopNavigationModel()
        model.tab = .files
        model.sheet = .welcome
        model.openPushDestination(.allUsage)
        #expect(model.tab == .settings)
        #expect(model.pendingAllUsage)
        #expect(model.pendingHostService == nil)
        #expect(model.sheet == nil)
    }

    @Test("聊天面板的「所有主機用量」入口:切到設定 tab 並開用量頁")
    func openAllUsageFromChat() {
        let model = TopNavigationModel()
        model.tab = .chats
        model.openAllUsage()
        #expect(model.tab == .settings)
        #expect(model.pendingAllUsage)
    }

    @Test("聊天用量面板的「開啟用量讀取」(#1267):切到設定 tab,帶著要開 Agent 頁的主機")
    func openAgentSettingsFromChat() {
        let model = TopNavigationModel()
        model.tab = .chats
        model.sheet = .welcome
        let id = UUID()
        model.openAgentSettings(of: id)
        #expect(model.tab == .settings)
        #expect(model.pendingAgentSettings == id)
        #expect(model.pendingAllUsage == false)
        #expect(model.sheet == nil)
    }

    @Test("點主機服務通知走主機服務子頁(#668、#1146)")
    func hostServiceNotificationViaDestination() {
        let model = TopNavigationModel()
        let id = UUID()
        model.openPushDestination(.hostService(id))
        #expect(model.tab == .settings)
        #expect(model.pendingHostService == id)
    }

    @Test(
        "不認得的連結不改變畫面，停在原本的 tab",
        arguments: ["purrdr://unknown", "https://settings", "otherapp://settings", "purrdr:settings"]
    )
    func unknownLinkKeepsCurrentSheet(link: String) throws {
        let model = TopNavigationModel()
        model.tab = .settings

        let handled = model.open(try #require(URL(string: link)))

        #expect(!handled)
        #expect(model.tab == .settings)
    }

    @Test("同一個聊天重複打開只計一次,離開後不留在「開著」(#641)")
    func reportingVisibleChatIsIdempotent() async {
        let (window, hosts) = await BotTabNavigationTests.make()
        // 導覽只弱持有主機清單。
        defer { withExtendedLifetime(hosts) {} }
        let chat = BotTabNavigationTests.chat
        window.openChat(chat)
        window.openChat(chat)
        window.visibleChatMayHaveChanged()
        #expect(hosts.agentList.visibleChats == [chat])
        window.back()
        #expect(hosts.agentList.visibleChats.isEmpty, "重複回報不能讓離開後仍算開著")
    }

    // MARK: - 導覽動作(#685)

    private static let chatA = ChatRoute(host: .demo, paneID: "w1:p1")
    private static let chatB = ChatRoute(host: .demo, paneID: "w2:p1")

    @Test("窄視窗開聊天:放進路徑,路徑上最後一個聊天就是選取的聊天")
    func openChatPushesOntoPath() {
        let model = TopNavigationModel()
        model.pushesChatsOnPath = true

        model.openChat(Self.chatA)
        #expect(model.chatsPath == [.chat(Self.chatA)])

        model.openChat(Self.chatB)
        #expect(model.chatsPath == [.chat(Self.chatA)], "已有聊天在路徑上換聊天不動路徑")
        #expect(model.selectedChat == Self.chatB)
    }

    @Test("窄視窗返回:路徑退一層,選取清成 nil")
    func backClearsSelection() {
        let model = TopNavigationModel()
        model.pushesChatsOnPath = true
        model.openChat(Self.chatA)

        model.back()

        #expect(model.chatsPath.isEmpty)
        #expect(model.selectedChat == nil)
    }

    @Test("系統返回手勢(直接改路徑)也清掉選取")
    func systemPopClearsSelection() {
        let model = TopNavigationModel()
        model.pushesChatsOnPath = true
        model.openChat(Self.chatA)

        model.chatsPath = []

        #expect(model.selectedChat == nil)
    }

    @Test("寬視窗開聊天只改選取,不動路徑;返回清掉選取")
    func wideWindowKeepsPathEmpty() {
        let model = TopNavigationModel()

        model.openChat(Self.chatA)
        #expect(model.selectedChat == Self.chatA)
        #expect(model.chatsPath.isEmpty)

        model.back()
        #expect(model.selectedChat == nil)
    }

    @Test("視窗由寬變窄:已選的聊天補進路徑")
    func narrowingAddsSelectedChatToPath() {
        let model = TopNavigationModel()
        model.openChat(Self.chatA)

        model.pushesChatsOnPath = true

        #expect(model.chatsPath == [.chat(Self.chatA)])
    }

    @Test("推播的聊天目的地:切回聊天 tab 並選取該聊天(路徑跟著)")
    func pushChatSelectsChat() {
        let model = TopNavigationModel()
        model.pushesChatsOnPath = true
        model.tab = .traffic

        model.openPushDestination(.chat(Self.chatA))

        #expect(model.tab == .chats)
        #expect(model.selectedChat == Self.chatA)
        #expect(model.chatsPath == [.chat(Self.chatA)])
    }

    @Test("App 鎖定中收到的外部網址延到解鎖後才開,只留最後一個")
    func lockedExternalURLsWaitAndKeepLast() async {
        let lock = AppLock(authenticator: AppLockTests.ScriptedAuthenticator([.success]), defaults: AppLockTests.defaults(enabled: true))
        let model = TopNavigationModel(appLock: lock)

        model.openExternal(URL(string: "purrdr://plus")!)
        model.openExternal(URL(string: "purrdr://settings")!)
        #expect(model.sheet == nil, "鎖定中不該導航")
        #expect(model.tab == .chats, "鎖定中不該導航")

        await lock.unlock()
        #expect(model.tab == .settings)
        #expect(model.sheet == nil)
    }

    @Test("App 鎖定中點推播:解鎖後才收起 sheet、執行導航;沒鎖定立即執行")
    func lockedPushWaitsForUnlock() async {
        let lock = AppLock(authenticator: AppLockTests.ScriptedAuthenticator([.success]), defaults: AppLockTests.defaults(enabled: true))
        let model = TopNavigationModel(appLock: lock)
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.sheet = .welcome

        model.openPush(PushRoute(keyHash: "abc", paneID: "w1:p1"), hosts: hosts)
        #expect(model.sheet == .welcome)

        await lock.unlock()
        #expect(model.sheet == nil)

        let open = TopNavigationModel()
        open.sheet = .welcome
        open.openPush(PushRoute(keyHash: "abc", paneID: "w1:p1"), hosts: hosts)
        #expect(open.sheet == nil)
    }
}
