import Foundation
import PurrdrAgentFeatures
import PurrdrFeatures
import PurrdrTestSupport
import Observation
import Synchronization
import Testing

/// 第一次開啟的歡迎頁(#34;HIG Onboarding:短、可跳過，跳過後不再出現但在設定找得到)。
@MainActor
@Suite("歡迎頁")
struct WelcomeTests {
    @Test("第一次開啟：視窗開出歡迎頁;之後的啟動(或另一個視窗)不再出現")
    func showsOnlyOnFirstLaunch() {
        let welcome = WelcomeModel(store: InMemoryWelcomeStore())

        let first = TopNavigationModel()
        first.launched(welcome: welcome)
        #expect(first.sheet == .welcome)

        let second = TopNavigationModel()
        second.launched(welcome: welcome)
        #expect(second.sheet == nil)
    }

    @Test("看過的紀錄存在 UserDefaults:重開 app 不再出現")
    func seenSurvivesRelaunch() throws {
        let suite = "WelcomeTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = TopNavigationModel()
        first.launched(welcome: WelcomeModel(store: UserDefaultsWelcomeStore(defaults: defaults)))
        #expect(first.sheet == .welcome)

        let relaunched = TopNavigationModel()
        relaunched.launched(welcome: WelcomeModel(store: UserDefaultsWelcomeStore(defaults: defaults)))
        #expect(relaunched.sheet == nil)
    }

    @Test("已經看過(UI 測試預設):啟動時不出現;帳號與設定可以再打開")
    func seenStoreSkipsButSettingsReopens() {
        let navigation = TopNavigationModel()
        navigation.launched(welcome: WelcomeModel(store: InMemoryWelcomeStore(hasSeen: true)))
        #expect(navigation.sheet == nil)

        navigation.sheet = .welcome
        navigation.showWelcome()
        #expect(navigation.sheet == .welcome)
    }

    @Test("歡迎頁的「開啟 Demo 模式」:空列表下也進得去,收起 sheet、回聊天 tab 的列表")
    func startDemoModeFromWelcome() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        let navigation = TopNavigationModel()
        navigation.tab = .settings
        navigation.sheet = .welcome

        navigation.startDemoMode(hosts: hosts)

        #expect(hosts.isDemoMode)
        #expect(navigation.sheet == nil)
        #expect(navigation.tab == .chats)
    }

    @Test("結束 Demo 模式:沒有已存主機回首次導覽頁,有已存主機回聊天列表(收起 sheet)")
    func endDemoModeDestination() {
        let empty = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        let navigation = TopNavigationModel()
        navigation.startDemoMode(hosts: empty)
        navigation.tab = .files
        navigation.sheet = .welcome

        navigation.endDemoMode(hosts: empty)

        #expect(!empty.isDemoMode)
        #expect(navigation.sheet == .welcome)
        #expect(navigation.tab == .chats)

        let store = MemoryHostStore()
        store.hosts = [HostsModelTests.studio]
        let saved = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        saved.load()
        navigation.startDemoMode(hosts: saved)
        navigation.tab = .settings
        navigation.sheet = .welcome

        navigation.endDemoMode(hosts: saved)

        #expect(navigation.sheet == nil)
        #expect(navigation.tab == .chats)
        #expect(navigation.chatsPath.isEmpty)
    }

    @Test("Demo 中儲存自己的主機:結束 Demo 也清掉範例聊天的選取與路徑(與退出膠囊同一條出口)")
    func savingHostInDemoClearsChatSelection() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        let navigation = TopNavigationModel()
        navigation.observeDemoExit(of: hosts)
        navigation.startDemoMode(hosts: hosts)
        navigation.selectedChat = ChatRoute(host: .demo, paneID: "w1:p1")

        hosts.didSave(HostsModelTests.studio)

        #expect(!hosts.isDemoMode)
        #expect(navigation.selectedChat == nil)
        #expect(navigation.chatsPath.isEmpty)
    }

    @Test("Demo 中在新增主機引導存了自己的主機:留在主機 tab,不被拉回聊天(引導最後一頁還要用)")
    func savingHostInDemoKeepsHostsTab() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        let navigation = TopNavigationModel()
        navigation.observeDemoExit(of: hosts)
        navigation.startDemoMode(hosts: hosts)
        navigation.tab = .settings

        hosts.didSave(HostsModelTests.studio)

        #expect(!hosts.isDemoMode)
        #expect(navigation.tab == .settings)
    }

    @Test("重複註冊 Demo 結束回呼不累積,註冊也不改被觀察的狀態(View.init 每次重算都會呼叫)")
    func demoExitObserverDoesNotAccumulateOrInvalidate() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        let navigation = TopNavigationModel()
        let invalidations = Mutex(0)
        withObservationTracking { _ = hosts.hosts; _ = hosts.isDemoMode; _ = hosts.demoExitDestination; _ = hosts.demoExitObserverCount } onChange: { invalidations.withLock { $0 += 1 } }

        navigation.observeDemoExit(of: hosts)
        navigation.observeDemoExit(of: hosts)

        #expect(hosts.demoExitObserverCount == 1)
        #expect(invalidations.withLock { $0 } == 0)
        var other: TopNavigationModel? = TopNavigationModel()
        other?.observeDemoExit(of: hosts)
        #expect(hosts.demoExitObserverCount == 2)
        other = nil
        #expect(hosts.demoExitObserverCount == 1)
    }

    @Test("歡迎頁的「新增主機」收起歡迎頁、選主機 tab 並直接進新增主機引導")
    func addHostOpensHosts() {
        let navigation = TopNavigationModel()
        navigation.launched(welcome: WelcomeModel(store: InMemoryWelcomeStore()))

        navigation.welcomeAddHost()

        #expect(navigation.sheet == nil)
        #expect(navigation.tab == .settings)
        #expect(navigation.pendingAddHost)
    }
}
