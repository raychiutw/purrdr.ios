import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent
import PurrdrDesign
import SwiftUI

/// 一個視窗的頂層導覽(#37 故事 21、#31)。
///
/// 底部 5 個 tab:聊天、Bot、檔案、流量、設定(#376、#848、#1739);帳號頁在設定 tab 的堆疊裡(#852),付費牆與歡迎頁以 sheet 開啟,新增聊天(#621)從聊天 tab 推入。
/// 聊天 tab 依可用寬度排版(size class,不看裝置):寬視窗是兩欄 `NavigationSplitView`:Agent 列表(Spaces)→ 對話(#518;主機只看列表頂列的電腦圖示);
/// 窄的視窗(iPhone、iPad 窄視窗、iPhone Duo 外螢幕)是 `NavigationStack`,從 Agent 列表開始，點列推入對話(對話與終端機隱藏 tab bar)。
/// 導覽狀態每個視窗一份(`TopNavigationModel`);Agent 列表本身(`AgentListView`)不知道有哪些 sheet。
public struct TopNavigationView: View {
    @State private var navigation: TopNavigationModel
    /// 傳給子畫面的閉包(穩定物件,#581);根畫面重算時不產生新閉包。
    @State private var actions: RootActions
    /// 聊天 tab 的徽章數字(#581);只有小 View `RootTabs` 讀它。
    @State private var badge: NeedsYouBadge
    /// 兩欄預設都顯示。
    @State private var columns = NavigationSplitViewVisibility.all
    let hosts: HostsModel
    let member: MemberModel
    let settings: SettingsModel
    /// Purrdr Plus(#28);`nil` 時不提供付費牆。
    let plus: SubscriptionModel?
    /// 主機同步(#30);`nil` 時設定頁不顯示。
    let hostSync: HostSyncModel?
    /// 點了推播通知(#29);`nil` 時沒有推播。
    let notifications: PushNotificationRouter?
    /// 第一次開啟的歡迎頁(#34);`nil` 時不自動開出。
    let welcome: WelcomeModel?
    /// App 鎖(#284);推播開啟的導航等解鎖後才執行。`nil` 時沒有 App 鎖。
    let appLock: AppLock?
    /// 即時動態(#987);`nil` 時設定沒有那一列。
    let liveActivity: LiveActivityModel?
    let offlineContent: OfflineContentModel?
    /// 啟動提示「上次 Purrdr 意外關閉」(#632);`nil` 時不提示。
    let crashNotice: CrashNoticeModel?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.allowsTestingLinks) private var allowsTestingLinks

    public init(
        hosts: HostsModel, member: MemberModel, settings: SettingsModel, plus: SubscriptionModel? = nil,
        hostSync: HostSyncModel? = nil, notifications: PushNotificationRouter? = nil, welcome: WelcomeModel? = nil,
        appLock: AppLock? = nil, liveActivity: LiveActivityModel? = nil, offlineContent: OfflineContentModel? = nil,
        crashNotice: CrashNoticeModel? = nil,
        allowsTestingLinks: Bool = false
    ) {
        self.crashNotice = crashNotice
        let navigation = TopNavigationModel(appLock: appLock, hosts: hosts)
        // 冷啟動時 `onOpenURL` 早於任何 `.task`:測試連結的開關要在建立 model 時就設好,不能等環境值的 `.task` 才同步(#723)。
        navigation.allowsTestingLinks = allowsTestingLinks
        navigation.offersPlus = plus != nil
        _navigation = State(initialValue: navigation)
        _actions = State(initialValue: RootActions(navigation: navigation, hosts: hosts))
        _badge = State(initialValue: NeedsYouBadge(merged: hosts.agentList))
        #if canImport(UIKit)
        UnreadBadgeAppearance.apply()
        #endif
        self.welcome = welcome
        self.appLock = appLock
        self.liveActivity = liveActivity
        self.offlineContent = offlineContent
        self.hostSync = hostSync
        self.hosts = hosts
        self.member = member
        self.settings = settings
        self.plus = plus
        self.notifications = notifications
    }

    /// 聊天面板的「用量」入口(一律有:沒有用量時頁內導向 Agent 設定,#1267)。
    private var openAllUsageAction: OpenAllUsageAction {
        OpenAllUsageAction { [navigation] in navigation.openAllUsage() }
    }

    /// 聊天面板的「開啟用量讀取」:開那台主機的 Agent 頁。
    private var openAgentSettingsAction: OpenAgentSettingsAction {
        OpenAgentSettingsAction { [navigation] in navigation.openAgentSettings(of: $0) }
    }

    /// 聊天檔案卡片的「在檔案中顯示」(#1142):資料來源是各主機成員的,動作是切到檔案 tab 並開到那個資料夾。
    private var revealInFilesContext: RevealInFilesContext {
        RevealInFilesContext(
            source: { [hosts] in hosts.member(for: $0).revealInFilesSource },
            reveal: { [navigation, hosts] in navigation.revealInFiles(host: $0, routes: $1, hosts: hosts) })
    }

    public var body: some View {
        @Bindable var navigation = navigation
        tabs
            .environment(\.usageSections, UsageSectionContext(hosts: hosts))
            .environment(\.openAllUsage, openAllUsageAction)
            .environment(\.openAgentSettings, openAgentSettingsAction)
            .environment(\.revealInFiles, revealInFilesContext)
            .environment(\.interruptionCenter, navigation.interruptions)
            // 對話頂部的跨聊天「需要你」橫幅(#530):點了把目前的聊天換成那個聊天。
            .registersAsMainWindow()
            // `openWindow` 是環境值、只能在 View 裡取得:進畫面時交給 `RootActions`,之後閉包不必隨 body 重建。
            .onAppear { actions.openWindow = openWindow }
            .crashNotice(crashNotice, appLock: appLock)
            .environment(\.needsYouBanner, NeedsYouBannerContext(merged: hosts.agentList, open: actions.openBannerChat))
            // 選單列與快捷鍵作用在有焦點的視窗(`PurrdrCommands`)。
            .modifier(WindowCommandsModifier(navigation: navigation, hosts: hosts))
            // 新裝置要加入這台電腦時,請這支已核准的裝置確認(#904)。
            .deviceApprovalInterruptions(hosts.deviceApprovalSources, reopen: navigation.deviceApprovalReopen, center: navigation.interruptions)
            .rootPromptInterruptions(navigation: navigation, hosts: hosts, settings: settings)
            .interruptionOutlet(navigation.interruptions)
            .environment(\.tailscaleCheckHosts, hosts)
            // 第一次開啟 app:開出歡迎頁(#34)。
            .task { navigation.observeDemoExit(of: hosts) }
            // 打開時還不知道種類的聊天,讀到列表後移到它的分頁(#1739)。
            .onChange(of: navigation.misplacedChat, initial: true) { navigation.placeSelectedChats() }
            // 回到上次開著的聊天(#1707);通知與連結的目的地優先。
            .task { navigation.restoreLastChat() }
            .task { if let welcome { navigation.launched(welcome: welcome) } }
            .onAppear { MainWindowRegistry.shared.navigation = navigation }
            // 冷啟動與從背景回來的深層連結都會走到這裡。
            .onOpenURL { url in
                // 即時動態與小工具的一列(#763):和點推播同一條路由。
                if let link = LiveActivityLink(url: url) {
                    navigation.openPush(link.pushRoute, hosts: hosts)
                } else {
                    navigation.openExternal(url)
                }
            }
            // UI 測試:不重啟換字級(`purrdr://testing-content-size`),套到視窗讓 SwiftUI 與 UIKit 都跟著變。
            .task(id: allowsTestingLinks) { navigation.allowsTestingLinks = allowsTestingLinks }
            .onChange(of: navigation.testingContentSizeCategory) { _, category in
                TestingContentSize.apply(category)
            }
            .onChange(of: navigation.testingAppearance) { _, appearance in
                TestingContentSize.apply(appearance: appearance)
            }
            // StoreKit 的交易更新(續訂、別台裝置購買、兌換 Offer Code、未 finish 的交易)從啟動就要接。
            .task { await plus?.observeTransactionUpdates() }
            // 主機同步(開啟時):啟動時拿別台裝置的修改。
            .task { await hostSync?.sync() }
            // 連線韌性(行為規格 §7.4、§7.5):網路切換丟棄連線;背景太久回前景先探測連線。
            .task {
                for await signature in NetworkPaths.signatures() { hosts.networkPathChanged(signature) }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    navigation.enteredBackground()
                    hosts.sceneDidEnterBackground(at: .now)
                case .active:
                    Task { await hosts.sceneDidBecomeActive(at: .now) }
                    // 主機同步(開啟時):回到前景拿別台裝置的修改。
                    Task { await hostSync?.sync() }
                default: break
                }
            }
            // 推播：APNs token 換了就向後台重新註冊(不請求權限)。
            .task { await hosts.refreshPushRegistrations() }
            // 點了通知：先收起 sheet(否則聊天會推到 sheet 下面),再開該 Agent 的聊天;主機服務通知開那台主機的編輯頁(#293)。
            // App 鎖定中等解鎖後才開(#284)。
            .onChange(of: notifications?.pending, initial: true) { _, route in
                guard let route else { return }
                notifications?.pending = nil
                navigation.openPush(route, hosts: hosts)
            }
    }

    /// 聊天 tab:窄視窗是一般 `NavigationStack`(列表為根、聊天推入,轉場與主機 tab 的子頁一樣順),
    /// 寬視窗是兩欄。選取的聊天(`navigation.selectedChat`)兩種排版共用,縮放視窗時不丟失。
    @ViewBuilder
    private func chatsRoot(_ pane: ChatPane) -> some View {
        Group {
            if sizeClass == .compact {
                compactStack(pane)
            } else {
                splitView(pane)
            }
        }
        // 路徑與選取的對齊由 `TopNavigationModel` 維持(#685);這裡只告訴它聊天是推入路徑還是列表欄選取。
        .onChange(of: sizeClass == .compact, initial: true) { _, compact in navigation.pushesChatsOnPath = compact }
    }

    /// 窄視窗:Agent 列表為根,選到的聊天(對話或 Pane 終端機)推入;返回時選取清成 `nil`。
    private func compactStack(_ pane: ChatPane) -> some View {
        @Bindable var pane = pane
        return NavigationStack(path: $pane.chatsPath) {
            agentList(pane)
        }
        .tabBarHidden(for: pane.chatsPath)
    }

    /// 窄視窗路徑上的聊天內容。
    private func compactChatDestination(_ route: ChatRoute, in pane: ChatPane) -> AnyView {
        AnyView(CompactChatPage(hosts: hosts, pane: pane, pushedRoute: route))
    }

    /// 兩欄(寬視窗)。
    private func splitView(_ pane: ChatPane) -> some View {
        NavigationSplitView(columnVisibility: $columns) {
            // 所有主機合併的 Agent 列表(#39)。換選取中主機不重建列表，只改排序與主機名標示。
            // 列表欄本身就是 NavigationSplitView 的導覽欄:不再包 `NavigationStack`(巢狀會讓 `List(selection:)` 點列不選取),
            // 版面圖與新增聊天以系統 `NavigationLink`／`navigationDestination` 推進這一欄;聊天由選取顯示在對話欄。
            agentList(pane)
            .environment(\.isSplitViewSidebar, true)
            .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 460)
        } detail: {
            WindowDetail(hosts: hosts, pane: pane, newChat: { AnyView(newChatPage(pane)) })
        }
    }

    /// 所有主機合併的 Agent 列表(#39)。
    private func agentList(_ pane: ChatPane) -> some View {
        let hosts = hosts
        let chatDestination: (ChatRoute) -> AnyView = sizeClass == .compact
            ? { compactChatDestination($0, in: pane) } : { _ in AnyView(EmptyView()) }
        // 閉包是 `RootActions` 上的穩定物件,不在每次 body 重算時產生新的(#581)。
        let open = supportsMultipleWindows ? actions.openInNewWindow : nil
        let topBar = ChatTopBarActions(
            newChat: actions.newChat,
            newChatInWorkspace: actions.newChatInWorkspace,
            canNewChatInWorkspace: actions.canNewChatInWorkspace,
            addHost: actions.addHost,
            // 在列表的 body 裡讀:清單讀到或變了,「＋」跟著換。
            newItems: { current in
                let host = current ?? hosts.selection
                guard case .menu(let sections) = NewItemPlan.make(
                    chatToolName: NewItemPlan.chatToolName(hosts.overview(for: host)),
                    catalog: hosts.member(for: host).creationCatalogModel()?.catalog)
                else { return nil }
                return sections
            },
            newItem: actions.newItem)
        @Bindable var pane = pane
        let tools = HostToolsAccess(hosts: hosts)
        return AgentListView(
            model: hosts.agentList, window: pane, openInNewWindow: open, topBar: topBar, chatDestination: chatDestination,
            pushesChats: sizeClass == .compact,
            prefetchConversations: actions.prefetchConversations
        ) { route, sessionID in
            hosts.member(for: route.host).conversation(route, sessionID: sessionID)
        } terminal: { route, title, isSourceTerminal in
            hosts.member(for: route.host).terminal(paneID: route.paneID, title: title, isSourceTerminal: isSourceTerminal)
        }
        .environment(\.hostTools, tools)
        // 「＋」按下去之前就要知道有哪些能新增(#1712)。
        .task(id: CreationWatch(host: hosts.agentList.currentHost ?? hosts.selection, hosts: hosts, isActive: scenePhase == .active)) {
            if scenePhase == .active { await hosts.member(for: hosts.agentList.currentHost ?? hosts.selection).creationCatalogModel()?.load() }
        }
        // 新增聊天從右推入(#621):左上「<」離開;開好後先退回列表再開新聊天。
        // 窄視窗推進列表堆疊;寬視窗推進對話欄的堆疊(`WindowDetail`),所以這裡只在窄視窗開。
        .navigationDestination(isPresented: sizeClass == .compact ? $pane.isNewChatOpen : .constant(false)) {
            newChatPage(pane)
        }
    }

    private func newChatPage(_ pane: ChatPane) -> some View {
        NewChatPage(
            hosts: hosts, preferred: hosts.screens.newChatHost(preferring: pane.newChatPreselection?.host),
            preselection: pane.newChatPreselection, choice: pane.newItemChoice,
            choose: { pane.newItemChoice = $0 },
            currentVisit: { pane.newChatVisit }
        ) {
            pane.isNewChatOpen = false
        } onStarted: { workspace, host, unsentMessage, visit in
            // agent 停在啟動問題時沒送的第一則訊息：放進聊天的輸入框，回答後自己送(#272)。
            if let unsentMessage { hosts.member(for: host).keepDraft(unsentMessage, paneID: workspace.rootPaneID) }
            // 建立中就離開的:留在目前的畫面,新聊天出現在列表就好。
            let stayed = pane.finishNewChat(startedIn: visit)
            Task {
                let route = await hosts.startedChat(workspace, on: host)
                if stayed { navigation.openChat(route) }
            }
            return stayed
        } setUpTool: { tool, host in
            guard case .host(let id) = host, hosts.canOpenInSettings(id) else { return }
            pane.isNewChatOpen = false
            navigation.openToolSetup(tool, of: id)
        }
        .appNavigationBackground()
    }

    /// 結束 Demo 模式(#741):回到聊天列表或首次導覽頁,補上 Demo 期間沒做的主機同步。
    private func endDemoMode() {
        navigation.endDemoMode(hosts: hosts)
        Task { await hostSync?.sync() }
    }

    /// 5 個 tab。徽章數字在小 View `RootTabs` 讀(#581)。
    private var tabs: some View {
        RootTabs(
            navigation: navigation, hosts: hosts, member: member, plus: plus, hostSync: hostSync, badge: badge,
            generalSettings: generalSettings, endDemo: { endDemoMode() },
            chats: chatsRoot(navigation.pane(.chats)).tint(AccentTintStyle()),
            bots: chatsRoot(navigation.pane(.bots)).tint(AccentTintStyle()))
    }

    /// 設定 tab 一般設定各頁用的 App 設定內容(外觀、App 鎖、歡迎頁、Demo 模式)。
    private var generalSettings: GeneralSettings {
        GeneralSettings(
            model: settings, openWelcome: { navigation.showWelcome() }, appLock: appLock,
            demo: DemoModeActions(
                hosts: hosts, start: { navigation.startDemoMode(hosts: hosts) },
                end: { endDemoMode() }),
            liveActivity: liveActivity, offlineContent: offlineContent)
    }
}

/// 5 個 tab 的容器。只有它讀聊天 tab 的徽章數字(`NeedsYouBadge`):數量變了只重算這一層,根畫面不重算(#581)。
/// 每個 tab 的頂列一致:中間是這頁看什麼,右上依 tab 不同;帳號在設定 tab(#852)。
private struct RootTabs<Chats: View>: View {
    let navigation: TopNavigationModel
    let hosts: HostsModel
    let member: MemberModel
    let plus: SubscriptionModel?
    let hostSync: HostSyncModel?
    let badge: NeedsYouBadge
    let generalSettings: GeneralSettings
    /// 結束 Demo 模式(確認後)。
    let endDemo: () -> Void
    let chats: Chats
    let bots: Chats

    @State private var confirmingEndDemo = false

    var body: some View {
        @Bindable var navigation = navigation
        TabView(selection: Binding(
            get: { TopLevelTab.visibleSelection(navigation.tab, visible: TopLevelTab.allCases) },
            set: { navigation.tab = $0 })) {
            Tab("Chats", systemImage: "bubble.left.and.bubble.right.fill", value: TopLevelTab.chats) {
                // 選取中主機的主題(#23)只套在聊天 tab 的列表、對話與終端機。
                chats
            }
            .badge(badge.count)
            Tab("Bot", systemImage: "person.crop.circle.fill", value: TopLevelTab.bots) {
                bots
            }
            .badge(badge.botCount)
            Tab("Files", systemImage: "folder.fill", value: TopLevelTab.files) {
                FilesTab(hosts: hosts, addHost: { navigation.openAddHost() }, isSelected: navigation.tab == .files, reveal: $navigation.pendingFilesReveal)
                    .tint(AccentTintStyle())
            }
            Tab("Traffic", systemImage: "arrow.up.arrow.down.circle.fill", value: TopLevelTab.traffic) {
                TrafficTab(hosts: hosts)
                    .tint(AccentTintStyle())
            }
            Tab("Settings", systemImage: "gearshape.fill", value: TopLevelTab.settings) {
                SettingsTab(
                    hosts: hosts, member: member, plus: plus, hostSync: hostSync, importURL: $navigation.pendingHostImport,
                    hostServiceID: $navigation.pendingHostService, addHost: $navigation.pendingAddHost, openAllUsage: $navigation.pendingAllUsage,
                    openAgentsHostID: $navigation.pendingAgentSettings, openHerdrHostID: $navigation.pendingHerdrSetup, openADEPage: $navigation.pendingADEPage,
                    openHostID: $navigation.pendingSettingsHost, openAccountPage: $navigation.pendingAccount,
                    openPlusPage: $navigation.pendingPlus,
                    settings: generalSettings, isSelected: navigation.tab == .settings, interruptions: navigation.interruptions)
                    .tint(AccentTintStyle())
            }
        }
        // 底部 tab 的選取色維持 App 綠(使用者 2026-12-23 決定先不動);各 tab 內容另設系統 tint。
        .tint(.palette(.tabSelected))
        // Demo 模式(#741):浮動 tab 膠囊正上方獨立一顆「Demo 模式 · 結束 Demo」(系統 tab bar accessory),每個 tab 都在。
        .demoExitAccessory(isEnabled: hosts.isDemoMode) { confirmingEndDemo = true }
        // rootPresentation:exempt 使用者按退出膠囊叫出的確認,不是 app 主動跳出 test:testExitWithRealHostReturnsToChatsAndBringsHostsBack
        .alert("End Demo Mode?", isPresented: $confirmingEndDemo) {
            Button("End Demo Mode", role: .destructive, action: endDemo)
                .accessibilityIdentifier("demo.exit.confirm")
            Button("Keep Looking", role: .cancel) {}
        } message: {
            Text(DemoModeText.message(true, hasSavedHosts: !hosts.hosts.isEmpty))
        }
        .task { badge.start() }
    }
}

/// 視窗指令(選單列與快捷鍵)的接線(#581):body 只查選取的聊天(`windowTarget`),不對所有主機做完整 Spaces 投影;
/// 放在 ViewModifier 裡,資料變了只重算這一層,不連累根畫面。
private struct WindowCommandsModifier: ViewModifier {
    let navigation: TopNavigationModel
    let hosts: HostsModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.windowCommands, windowCommands)
            // 沒有焦點值時(焦點在 UIKit 視圖)選單退回這份;視窗出現、前景、聊天或 tab 變了就更新。
            .onAppear { WindowCommandsHub.shared.latest = windowCommands }
            .onChange(of: scenePhase) { _, phase in if phase == .active { WindowCommandsHub.shared.latest = windowCommands } }
            .onChange(of: navigation.selectedChat) { WindowCommandsHub.shared.latest = windowCommands }
            .onChange(of: navigation.tab) { WindowCommandsHub.shared.latest = windowCommands }
    }

    private var windowCommands: WindowCommands {
        let navigation = navigation
        let hosts = hosts
        let target = hosts.agentList.windowTarget(for: navigation.selectedChat)
        let opening = target.opening
        let openWindow = openWindow
        let context = KeyboardCommandContext(
            hasSelectedChat: opening != nil, hasSelectedConversation: target.hasConversation, tab: navigation.tab,
            isWideWindow: sizeClass != .compact,
            supportsMultipleWindows: supportsMultipleWindows)
        return WindowCommands(perform: { command in
            if command == .openInNewWindow {
                if let route = navigation.selectedChat, let opening {
                    openWindow(value: PaneWindow(
                        kind: opening.isTerminal ? .terminal : .chat, host: route.host, paneID: route.paneID,
                        sessionID: hosts.agentList.sessionID(of: route), title: opening.title))
                }
                return
            }
            // 執行時才算完整投影(切換聊天的快捷鍵),不在 body 裡讀。
            navigation.perform(command, visibleAgents: navigation.visibleAgents(hosts.agentList.spacesSections(in: navigation.chatKind)))
        }, context: context)
    }
}

/// 根畫面傳給子畫面的閉包(#581):一份穩定物件,根畫面重算時不產生新閉包。
@MainActor
final class RootActions {
    let openBannerChat: @MainActor (ChatRoute) -> Void
    let newChat: () -> Void
    let newItem: (NewItemChoice) -> Void
    let newChatInWorkspace: (HostSelection, String) -> Void
    let canNewChatInWorkspace: (HostSelection) -> Bool
    let addHost: () -> Void
    let prefetchConversations: @MainActor ([ChatRoute], Bool) async -> Void
    /// 把列表上的 Agent 開在新視窗(context menu,HIG Windows)。任何一台主機的 Agent 都可以(每台主機各自連線,#39)。
    /// 系統的 `openWindow` 由畫面在出現時放進 `openWindow`。
    private(set) var openInNewWindow: ((PaneWindow.Kind, ChatRoute, String) -> Void)!
    var openWindow: OpenWindowAction?

    init(navigation: TopNavigationModel, hosts: HostsModel) {
        openBannerChat = { [weak navigation] in navigation?.openChat($0) }
        newChat = { [weak navigation] in navigation?.openNewChat() }
        newItem = { [weak navigation] in navigation?.openNewChat($0) }
        newChatInWorkspace = { [weak navigation] in navigation?.startNewChat(inWorkspace: $1, on: $0) }
        canNewChatInWorkspace = { [weak hosts] in hosts?.supportsNewChatInWorkspace($0) ?? false }
        addHost = { [weak navigation] in navigation?.openAddHost() }
        prefetchConversations = { [weak hosts] in await hosts?.prefetchConversations($0, readsTranscripts: $1) }
        openInNewWindow = { [weak self, weak hosts] kind, route, title in
            guard let self, let hosts else { return }
            openWindow?(value: PaneWindow(
                kind: kind, host: route.host, paneID: route.paneID, sessionID: hosts.agentList.sessionID(of: route), title: title))
        }
    }
}

/// 新增頁(#245、#621、#1741):第一格是主機,換主機就在那台主機重建表單。
private struct NewChatPage: View {
    let hosts: HostsModel
    /// 目前主機;推入時記下,預設選它。
    @State private var preferred: HostSelection
    /// 選好的主機與開著的表單:清單晚到、重讀、斷線重連都沿用,輸入的內容才不會不見。
    @State private var page: NewItemPageModel
    let preselection: NewChatPreselection?
    /// 「＋」選的那一種(#1712)。
    let choice: NewItemChoice?
    let choose: (NewItemChoice) -> Void
    let onLeave: () -> Void
    /// 結果回傳有沒有打開新聊天;`Int` 是這一頁開著的那一次。
    let onStarted: (CreatedWorkspace, HostSelection, String?, Int) -> Bool
    let setUpTool: (HostADEs.Tool, HostSelection) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var visit: Int

    init(
        hosts: HostsModel, preferred: HostSelection, preselection: NewChatPreselection?, choice: NewItemChoice?,
        choose: @escaping (NewItemChoice) -> Void, currentVisit: () -> Int, onLeave: @escaping () -> Void,
        onStarted: @escaping (CreatedWorkspace, HostSelection, String?, Int) -> Bool,
        setUpTool: @escaping (HostADEs.Tool, HostSelection) -> Void
    ) {
        self.setUpTool = setUpTool
        _visit = State(initialValue: currentVisit())
        self.hosts = hosts
        _preferred = State(initialValue: preferred)
        _page = State(wrappedValue: NewItemPageModel(preselected: preselection?.host))
        self.preselection = preselection
        self.choice = choice
        self.choose = choose
        self.onLeave = onLeave
        self.onStarted = onStarted
    }

    private func canSetUp(_ host: HostSelection) -> Bool {
        if case .host(let id) = host { hosts.canOpenInSettings(id) } else { false }
    }

    var body: some View {
        let route = route
        let list = route.kind.map { hosts.newItemHosts(for: $0) }
        Group {
            switch route {
            case .loading:
                PageSkeleton(identifier: "newItem.loading")
            case .chooser(let sections):
                NewItemChooserView(sections: sections, choose: choose)
            case .form(let kind):
                if let list { form(kind, list) }
            }
        }
        .onChange(of: PageState(kind: route.kind, list: list, selection: page.selection), initial: true) {
            guard let kind = route.kind, let list else { return }
            page.settle(list, preferred: preferred, kept: hosts.newItemKeptHosts(for: kind))
            open(kind)
        }
        // 能新增什麼是非同步讀到的,讀到了再開表單。
        .onChange(of: page.selection.flatMap { hosts.member(for: $0).creationCatalogModel()?.catalog }) {
            if let kind = route.kind { open(kind) }
        }
        .task(id: HostsWatch(hosts: hosts.newItemHostOptions.map(\.id), isActive: scenePhase == .active)) {
            if scenePhase == .active { await hosts.watchNewItemTools() }
        }
        .task(id: hosts.newItemHostOptions.map { CreationWatch(host: $0.id, hosts: hosts, isActive: scenePhase == .active) }) {
            if scenePhase == .active { await hosts.loadNewItemCatalogs() }
        }
    }

    /// 要開哪一種:「＋」選的、或開著的表單;都沒有(鍵盤快捷鍵、在此新增聊天)照目前主機能新增什麼。
    private var route: NewItemRoute {
        if let choice { return .form(choice.kind) }
        if let kind = page.heldKind { return .form(kind) }
        let overview = hosts.overview(for: preferred)
        let catalog = hosts.member(for: preferred).creationCatalogModel()
        return NewItemPlan.route(
            plan(preferred), choice: nil, hasPreselection: preselection != nil,
            // 有對話來源的主機要先知道能新增什麼,免得先畫出聊天表單又換掉。
            isCatalogLoading: catalog?.isLoaded == false && overview?.sources.isEmpty == false)
    }

    private func plan(_ host: HostSelection) -> NewItemPlan {
        NewItemPlan.make(
            chatToolName: NewItemPlan.chatToolName(hosts.overview(for: host)),
            catalog: hosts.member(for: host).creationCatalogModel()?.catalog)
    }

    private func hostChoice(_ kind: NewItemKind, _ list: NewItemHostList) -> NewItemHostChoice {
        NewItemHostChoice(list: list, selection: page.selection, preferred: preferred) { host in
            let previous = page.selection
            // 這一台上沒送出的那份表單丟掉,打的字已經帶走;結果不明的留著。
            if let released = page.select(host), let previous { hosts.creationForms(for: previous).discard(released) }
            open(kind)
        }
    }

    @ViewBuilder
    private func form(_ kind: NewItemKind, _ list: NewItemHostList) -> some View {
        let choice = hostChoice(kind, list)
        switch kind {
        case .chat: chatForm(choice)
        case .source(let kind): sourceForm(kind, choice)
        }
    }

    private func content(_ choice: NewItemHostChoice, hasForm: Bool, formHasInput: Bool = false, isBlocked: Bool = false) -> NewItemContent {
        .of(selection: page.selection, list: choice.list, hasForm: hasForm, formHasInput: formHasInput, isBlocked: isBlocked)
    }

    @ViewBuilder
    private func chatForm(_ choice: NewItemHostChoice) -> some View {
        let host = page.selection
        let target = host ?? preferred
        let form = host.flatMap { page.chatForm(on: $0) }
        let blocker = blocker(target)
        switch content(choice, hasForm: form != nil, formHasInput: form?.hasUnsentInput == true, isBlocked: blocker != nil) {
        case .blocked:
            if let blocker {
                NewChatBlockedView(blocker: blocker, hostChoice: choice, setUp: canSetUp(target) ? { setUpTool($0, target) } : nil)
            }
        case .form:
            if let host, let form {
                NewChatView(model: form, hostChoice: choice, onLeave: onLeave) { _ = onStarted($0, host, $1, visit) }
                    .id(ObjectIdentifier(form))
            }
        case .loadingRest: NewItemHostsOnlyView(title: "New Chat", choice: choice, isLoading: true)
        case .hostsOnly: NewItemHostsOnlyView(title: "New Chat", choice: choice)
        }
    }

    @ViewBuilder
    private func sourceForm(_ kind: CreationKind, _ choice: NewItemHostChoice) -> some View {
        let model = page.selection.flatMap { page.sourceForm(on: $0, kind: kind) }
        if let host = page.selection, let model {
            SourceCreationView(
                model: model, source: hosts.member(for: host).creationCatalogModel()?.source(model.sourceID),
                unavailable: unavailable(in: plan(host)), hostChoice: choice,
                onLeave: {
                    hosts.creationForms(for: host).discard(model)
                    onLeave()
                }
            ) { created in
                hosts.member(for: host).createdPaneIDs.insert(created.paneID)
                // 使用者已經離開:建好了,這一份不再留著。
                if !onStarted(CreatedWorkspace(workspaceID: "", rootPaneID: created.paneID), host, created.unsentMessage, visit) {
                    hosts.creationForms(for: host).discard(model)
                }
            }
            .id(ObjectIdentifier(model))
        } else {
            NewItemHostsOnlyView(
                title: SourceCreationView.title(of: kind), choice: choice, isLoading: content(choice, hasForm: false) == .loadingRest)
        }
    }

    private func blocker(_ host: HostSelection) -> NewChatBlocker? {
        hosts.overview(for: host).flatMap(NewChatBlocker.init)
    }

    /// 替選好的主機建立表單(不在 body 求值中寫狀態)。
    private func open(_ kind: NewItemKind) {
        guard let host = page.selection else { return }
        let member = hosts.member(for: host)
        guard case .source(let creationKind) = kind else {
            guard page.chatForm(on: host) == nil, blocker(host) == nil else { return }
            // 預選只在主機沒被改掉時有效。
            let preselected = preselection.flatMap { $0.host == host ? $0.workspaceID : nil }
            page.hold(chat: member.newChat(preselectingWorkspace: preselected), on: host)
            return
        }
        guard page.sourceForm(on: host, kind: creationKind) == nil else { return }
        let catalog = member.creationCatalogModel()
        let preferredSource: String? = if case .source(let id, _)? = choice { id } else { nil }
        // 結果不明的那一份先拿回來:來源現在不能用也要還原,原因一起顯示。
        if let kept = hosts.creationForms(for: host).kept(creationKind), preferredSource == nil || preferredSource == kept.sourceID {
            kept.update(catalog?.source(kept.sourceID))
            page.hold(source: kept, on: host)
            return
        }
        guard let catalog, let sourceID = catalog.catalog?.sourceID(offering: creationKind, preferring: preferredSource),
              let source = catalog.source(sourceID),
              let model = member.sourceCreation(kind: creationKind, source: source)
        else { return }
        page.hold(source: model, on: host)
    }

    private func unavailable(in plan: NewItemPlan) -> [NewItemEntry] {
        if case .single(_, let entries) = plan { entries } else { [] }
    }
}

private struct PageState: Equatable {
    let kind: NewItemKind?
    let list: NewItemHostList?
    let selection: HostSelection?
}

private struct HostsWatch: Equatable {
    let hosts: [HostSelection]
    let isActive: Bool
}

/// 對話來源的狀態變了就重讀能新增什麼。
private struct CreationWatch: Equatable {
    let host: HostSelection
    let sources: [AgentSourceStatus]
    let isActive: Bool

    @MainActor init(host: HostSelection, hosts: HostsModel, isActive: Bool) {
        self.host = host
        sources = hosts.overview(for: host)?.sources ?? []
        self.isActive = isActive
    }
}

/// 電腦圖示的選單內容(#244、#499):所有主機或某一台,改「目前主機」;選某一台時同時設成選取中主機。最下面是「新增主機…」。
struct CurrentHostMenu: View {
    @Bindable var list: MergedAgentListModel
    /// 選單最下面的「新增主機…」。
    var addHost: (() -> Void)?

    var body: some View {
        Picker(selection: $list.currentHost) {
            Label("All Hosts", systemImage: "square.grid.2x2")
                .tag(HostSelection?.none)
            ForEach(list.hostFilterOptions) { option in
                HostMenuLabel(option)
                    .tag(HostSelection?.some(option.id))
            }
        } label: {
            Text("Hosts")
        }
        .accessibilityIdentifier("currentHost.picker")
        Picker(selection: $list.chatSort) {
            ForEach(ChatSortOrder.allCases) { order in
                Text(order.title).tag(order)
            }
        } label: {
            Text("Sort Chats")
        }
        .pickerStyle(.inline)
        .accessibilityIdentifier("chatSort.picker")
        if let addHost {
            Divider()
            Button("Add Host…", systemImage: "plus", action: addHost)
                .accessibilityIdentifier("hostMenu.addHost")
        }
    }
}

/// 窄視窗路徑上的聊天頁。顯示的聊天跟著 `selectedChat`(換聊天就整個重建:對話 model、推入的終端機);
/// 返回時 `selectedChat` 先清成 `nil`,轉場中仍顯示原本那個。
private struct CompactChatPage: View {
    let hosts: HostsModel
    let pane: ChatPane
    let pushedRoute: ChatRoute
    @State private var shown: ChatRoute?

    var body: some View {
        let route = shown ?? pushedRoute
        WindowDetailContent(hosts: hosts, pane: pane, route: route)
            .appNavigationBackground()
            .id(route)
            .onChange(of: pane.selectedChat) { _, chat in
                if let chat { shown = chat }
            }
    }
}
