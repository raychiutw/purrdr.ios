import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 聊天 tab 頂列的動作(#499):由 `TopNavigationView` 提供,列表本身不知道有哪些 sheet。
package struct ChatTopBarActions {
    var newChat: () -> Void
    /// 列長按選單的「在此新增聊天」(#537):參數是主機與 Workspace id。
    var newChatInWorkspace: (HostSelection, String) -> Void
    /// 這台主機有沒有「在此新增聊天」(HTTPS 主機服務還沒有 tab.create)。
    var canNewChatInWorkspace: (HostSelection) -> Bool
    var addHost: () -> Void
    /// 這個分頁的「＋」現在能列的種類(看所有主機,#1739);不只一種是選單。
    var newItems: (ChatListKind) -> [NewItemKind]
    var newItem: (NewItemKind) -> Void
    /// 還有主機在讀,可能多出別的種類。
    var isReadingNewItems: (ChatListKind) -> Bool
    /// Bot 分頁沒有主機能用 Bot 時的提示(#1740)。
    var botSetup: () -> BotSetup
    /// 提示開著時持續讀各主機的工具清單,在主機上做完步驟就跟著換。
    var watchBotSetup: () async -> Void

    package init(
        newChat: @escaping () -> Void, newChatInWorkspace: @escaping (HostSelection, String) -> Void,
        canNewChatInWorkspace: @escaping (HostSelection) -> Bool, addHost: @escaping () -> Void,
        newItems: @escaping (ChatListKind) -> [NewItemKind] = { _ in [] },
        newItem: @escaping (NewItemKind) -> Void = { _ in },
        isReadingNewItems: @escaping (ChatListKind) -> Bool = { _ in false },
        botSetup: @escaping () -> BotSetup = { .none },
        watchBotSetup: @escaping () async -> Void
    ) {
        self.isReadingNewItems = isReadingNewItems
        self.botSetup = botSetup
        self.watchBotSetup = watchBotSetup
        self.newItems = newItems
        self.newItem = newItem
        self.newChat = newChat
        self.newChatInWorkspace = newChatInWorkspace
        self.canNewChatInWorkspace = canNewChatInWorkspace
        self.addHost = addHost
    }
}

/// Agent 列表:聊天 tab 只有 Spaces 一種呈現(#501)——依「主機 · Workspace」分組、每個 Tab 一列。
///
/// 所有主機合併在同一個列表(#39):每段標題帶主機名;某台主機連不上時保留它最後的列，
/// 列表下方顯示「主機名：原因」。每台主機都讀不到、也沒有任何列時，選取中主機的錯誤才佔滿畫面。
/// 不整頁轉圈(#221):還在連的主機在列表上方各一行「連線中」(超過 10 秒「仍在連線」與再試一次);
/// 第一次載入還沒有列時是列表骨架;裝置沒網路時直接顯示離線。
///
/// 畫面可見且 app 在前景時才即時更新(長駐的訂閱通道在背景是 iOS 第一個殺的，行為規格 §3.7)。
/// app 在前景時，新的「需要你」只出現在列表裡，這個畫面不發任何系統通知。
public struct AgentListView: View {
    @Bindable var model: MergedAgentListModel
    @State private var presentation = WorkspacePresentation()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.hostTools) private var hostTools
    /// 聊天是推入(窄視窗的 `NavigationStack`)還是選取(寬視窗,對話在對話欄)。由視窗層級的 size class 決定:
    /// 列表欄自己的環境 size class 在 split view 的欄裡可能是 compact(實測),不能用。
    private let pushesChats: Bool
    /// 建立某台主機上某個 Agent 的對話 model(列表看到的 session)。由 composition root 提供。
    private let makeConversation: @MainActor (ChatRoute, String?) -> ConversationModel
    /// 建立某台主機上某個 Pane 的終端機 model(標題)。由 composition root 提供。
    private let makeTerminal: (@MainActor (ChatRoute, String, Bool) -> PaneTerminalModel)?
    /// 列表顯示時預先把前幾個聊天的快取讀進記憶體層,點進去時第一幀就有內容。
    private let prefetchConversations: (@MainActor ([ChatRoute], Bool) async -> Void)?
    /// 所在視窗的導覽狀態(#31)。有的話：列是 split view 的選取(對話顯示在對話欄)、套用側欄的 workspace 篩選;
    /// 沒有的話列表自己推入對話。
    private let window: ChatPane?
    /// 這個列表是聊天還是 Bot 分頁(#1739)。
    private var kind: ChatListKind { window?.kind ?? .chats }
    /// 路徑上聊天目的地的畫面(窄視窗的堆疊給;寬視窗聊天顯示在對話欄,不給)。
    private let chatDestination: (ChatRoute) -> AnyView
    /// 把 Agent 對話或終端機開在新視窗(支援多視窗時才有)。
    private let openInNewWindow: ((PaneWindow.Kind, ChatRoute, String) -> Void)?
    /// 共用頂列的動作(#499):新增聊天、新增主機與帳號鈕。
    private let topBarActions: ChatTopBarActions
    @FocusState private var searchFocused: Bool
    /// 主機連線狀態行用的現在時間(有主機在連線時每秒更新，換成「仍在連線」)。
    @State private var now = Date()

    package init(
        model: MergedAgentListModel, window: ChatPane? = nil,
        openInNewWindow: ((_ kind: PaneWindow.Kind, _ route: ChatRoute, _ title: String) -> Void)? = nil,
        topBar: ChatTopBarActions,
        chatDestination: @escaping (ChatRoute) -> AnyView = { _ in AnyView(EmptyView()) },
        pushesChats: Bool = false,
        prefetchConversations: (@MainActor ([ChatRoute], Bool) async -> Void)? = nil,
        conversation: @escaping @MainActor (_ route: ChatRoute, _ sessionID: String?) -> ConversationModel,
        terminal: (@MainActor (_ route: ChatRoute, _ title: String, _ isSourceTerminal: Bool) -> PaneTerminalModel)? = nil
    ) {
        self.model = model
        self.makeConversation = conversation
        self.makeTerminal = terminal
        self.prefetchConversations = prefetchConversations
        self.window = window
        self.openInNewWindow = openInNewWindow
        self.topBarActions = topBar
        self.chatDestination = chatDestination
        self.pushesChats = pushesChats
    }

    private static let prefetchCount = 8

    private struct PrefetchKey: Equatable {
        var routes: [ChatRoute]
        var active: Bool
    }

    /// 即時更新在前景時執行;主機新增、刪除或編輯後重來。
    private struct RunKey: Equatable {
        var active: Bool
        var lists: [ObjectIdentifier]
    }

    /// 放在呼叫端的 `NavigationStack` 或 `NavigationSplitView` 的列表欄裡(導覽層與工具列見 `TopNavigationView`)。
    public var body: some View {
        Group {
            if let window {
                content
                    // 對話欄打開與換掉的聊天各記一次開啟時間;開在旁邊的不算未讀(行為規格 F2.6)。
                    .onChange(of: window.reselections) {
                        if let chat = window.selectedChat { model.chatReopened(chat) }
                    }
            } else {
                content
                    .navigationDestination(for: ChatRoute.self) { route in
                        conversationScreen(route)
                    }
            }
        }
        // 共用頂列(#499):左側大標題「聊天」,右側 [電腦圖示｜＋] 膠囊與頭像;大標題與搜尋欄的收合由系統處理。
        // 搜尋範圍是目前主機(所有主機就搜全部),比對 Tab、Workspace、主機(含 Tab 裡的 Agent 標題)。
        // 共用頁面(`topBarPage`):頁面底色、iPad 內容寬度上限、導覽標題(返回鈕用,導覽列隱藏)與頂列。
        .topBarPage(topBarContent)
        // 「You should know」:每台主機各自輪詢(列表可見且在前景時，#23)。
        .task(id: RunKey(active: scenePhase == .active, lists: model.runKey)) {
            guard scenePhase == .active else { return }
            await model.runNotes()
        }
        // 有主機在連線時每秒更新現在時間，連線狀態行到 10 秒換成「仍在連線」(#221)。
        // 只在前景跑，過了門檻(「仍在連線」)就停(#492)。
        .task(id: ConnectingClockKey(active: scenePhase == .active, needsTicks: needsConnectingTicks)) {
            await ConnectingClock.run(
                isActive: scenePhase == .active, needsTicks: { needsConnectingTicks }, tick: { now = $0 }, sleep: Sleeping.task)
        }
        // 預先載入前幾個聊天的快取(列表順序變了才重做;已在記憶體的不會再讀 SQLite)。
        // 「離開期間」徽章的輪數(#308):有徽章的列變動時才算(每個聊天、每個開啟時間只算一次)。
        // 離開期間門檻(15 分鐘)一到就重算,徽章不晚到下一次無關的更新(#583);只在前景等。
        .task(id: AwayTransitionKey(active: scenePhase == .active, at: model.nextAwayTransition(after: now))) {
            guard scenePhase == .active, let at = model.nextAwayTransition(after: Date()) else { return }
            try? await Task.sleep(for: .seconds(max(0, at.timeIntervalSinceNow) + 0.05))
            guard !Task.isCancelled else { return }
            now = Date()
        }
        .task(id: model.awayRoutes(in: kind)) {
            await model.refreshAwayTurns()
        }
        .task(id: RunKey(active: scenePhase == .active, lists: model.runKey)) {
            guard scenePhase == .active else { return }
            // 同一份列表開在好幾個視窗時，每台主機的即時更新各只跑一份(`AgentListModel.liveUpdates`,#31)。
            await model.run()
        }
    }

    private var topBarContent: TopBarContent {
        let filtered = model.currentHost.flatMap { model.hostLabel(of: $0) }
        let newItems = topBarActions.newItems(kind)
        let isReading = topBarActions.isReadingNewItems(kind)
        let plus = NewItemPlusButton(
            title: kind.newItemTitle, identifier: "toolbar.newChat", kinds: newItems, isReading: isReading,
            choose: topBarActions.newItem, action: topBarActions.newChat)
        return TopBarContent(
            tab: kind.tab, title: kind.title,
            hostScope: TopBarHostScope(filteredHostName: filtered?.name),
            hostMenu: AnyView(CurrentHostMenu(list: model, addHost: topBarActions.addHost)),
            plus: !kind.tab.topBar.plusIsOptional || !newItems.isEmpty || isReading ? AnyView(plus) : nil,
            search: TopBarContent.Search(text: $model[queryIn: kind], focus: $searchFocused, identifier: "agentList.search", prompt: "Search Tabs, Workspaces, Hosts"))
    }

    /// 搜尋了但沒有任何符合(顯示「找不到」,連線錯誤區塊先收起,免得疊在說明上)。
    private func searchHasNoMatch(_ sections: [SpacesSection]) -> Bool {
        guard !model[queryIn: kind].trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return sections.isEmpty && model.pinnedTabs(in: kind).isEmpty
    }

    private var needsConnectingTicks: Bool { ConnectingClock.needsTicks(for: model.hostStatuses(at: now)) }

    private struct ConnectingClockKey: Equatable {
        var active: Bool
        var needsTicks: Bool
    }

    private var sidebarSelection: Binding<SidebarSelection?> {
        Binding { window?.sidebarSelection } set: { window?.sidebarSelection = $0 }
    }

    /// Agent 的 pane 開對話;agent 以外的 pane(終端機列、版面圖的終端機方塊)開它的 Pane 終端機(#37 故事 14)。
    @ViewBuilder
    private func conversationScreen(_ route: ChatRoute) -> some View {
        if let title = model.terminalTitle(of: route), let makeTerminal {
            PaneTerminalScreen(model: makeTerminal(route, title, false))
        } else {
            ConversationScreen(
                model: makeConversation(route, model.sessionID(of: route)),
                makeTerminal: makeTerminal.map { make in
                    { @MainActor paneID, title, sizing in make(ChatRoute(host: route.host, paneID: paneID), title, sizing) }
                })
            .environment(\.usageHost, route.host)
            // 進入與離開對話各記一次開啟時間;開著時不算未讀(行為規格 F2.6)。
            .onAppear { model.chatAppeared(route) }
            .onDisappear { model.chatDisappeared(route) }
        }
    }

    /// 目的地登記在所有列表狀態的外層:列表還在載入、離線或讀取失敗時也能推入聊天(冷啟動回到上次的聊天)。
    /// 只登記在 `list` 上的話,系統找不到目的地,會先顯示黃色警告符號。
    private var content: some View {
        Group { listState }
        // 工具清單的持續讀取跟著「Bot 分頁沒有 Bot」走,不跟著提示畫面:提示一時收掉也要讀得到後來的狀態。
        .task(id: RunKey(active: scenePhase == .active && lacksBots, lists: model.runKey)) {
            if scenePhase == .active, lacksBots { await topBarActions.watchBotSetup() }
        }
        // 版面圖選的 Pane:聊天推入對話(或在對話欄打開);Pane 終端機畫面還沒有(Pane 終端機那張票接上)。
        .workspaceActionsPresentation(
            actions: { model.actions(for: $0) }, snapshot: { model.snapshot(for: $0) }, presentation: presentation,
            path: Binding { window?.chatsPath ?? [] } set: { window?.chatsPath = $0 },
            showLayoutInDetail: window != nil && !pushesChats ? { [weak window] route in window?.selectedLayout = route } : nil,
            chatDestination: chatDestination) { host, target in
            // 版面圖選的 Pane:Agent 開對話，終端機方塊開它的 Pane 終端機(兩者都以 pane 指定，見 `conversationScreen`)。
            switch target {
            case .chat(let paneID), .terminal(let paneID): window?.openChat(ChatRoute(host: host, paneID: paneID))
            }
        }
    }

    @ViewBuilder
    private var listState: some View {
        switch shownBotSetup {
        case .none: chatState
        case .reading: loadingList
        case .prompt(let prompt):
            BotSetupEmptyState(prompt: prompt) { window?.openBotSetup($0, on: $1) }
                .pullToReload(reload)
        }
    }

    /// 這是 Bot 分頁,而且一個 Bot 都沒有。
    private var lacksBots: Bool { kind == .bots && !model.hasAgents(in: .bots) }

    /// 只有 Bot 分頁、一個 Bot 都沒有、也有主機和網路時才看提示;其餘照分頁內容。
    private var shownBotSetup: BotSetup {
        guard lacksBots else { return .none }
        switch model.content(in: kind) {
        case .noHosts, .offline: return .none
        default: return topBarActions.botSetup()
        }
    }

    @ViewBuilder
    private var chatState: some View {
        switch model.content(in: kind) {
        case .loading:
            loadingList
        case .noHosts:
            // 還沒有任何主機(#332):說明加主要按鈕(系統 glass prominent)。Demo 入口只有首次導覽頁與帳號與設定(#741)。
            ContentUnavailableView {
                Label("No Hosts Yet", systemImage: "desktopcomputer")
            } description: {
                Text("Add the host where your agents run, and they show up here.")
            } actions: {
                if let window {
                    Button("Add Host") { window.openAddHost() }
                        .primaryInlineButton()
                        .accessibilityIdentifier("agentList.addHost")
                }
            }
            .emptyStateLabels()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("agentList.noHosts")
            .scrollableEmptyState()
        case .offline:
            // 沒網路就直接說，不等連線逾時(#221);網路恢復後自動重連。
            ContentUnavailableView {
                Label("No Internet Connection", systemImage: "wifi.slash")
            } description: {
                Text("Connect to Wi-Fi or cellular data to see your agents. Purrdr reconnects automatically.")
            } actions: {
                Button("Try Again") { model.retry() }
                    .primaryInlineButton()
                    .accessibilityIdentifier("agentList.retry")
            }
            .emptyStateLabels()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("agentList.offline")
            .scrollableEmptyState()
            .pullToReload(reload)
        case .failed(let message):
            ContentUnavailableView {
                Label("Can’t Load Agents", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { model.retry() }
                    .primaryInlineButton()
                    .accessibilityIdentifier("agentList.retry")
            }
            .emptyStateLabels()
            .reportsErrorDisplay(
                fingerprint: message.hashValue, descriptor: model.allFailedDescriptor ?? ErrorDescriptor(category: "HostUpdates", code: "failed"),
                area: "AgentList")
            .scrollableEmptyState()
            .pullToReload(reload)
        case .empty:
            ContentUnavailableView(kind.emptyTitle, systemImage: kind.emptySymbol, description: Text(kind.emptyDescription))
            .emptyStateLabels()
            .scrollableEmptyState()
            .pullToReload(reload)
        case .herdrNotReady(let waiting):
            HerdrNotReadyEmptyState(waiting: waiting, window: window)
                .pullToReload(reload)
        case .list:
            list
        }
    }

    /// 第一次載入、還沒有任何列：大標題、各主機的連線狀態與列表骨架(不整頁轉圈,#221)。
    private var loadingList: some View {
        List {
            Group {
                hostStatusRows
                // 列數取上次列表的列數(#496);整區是一個「載入中」元素,VoiceOver 不逐列念。
                Section {
                    VStack(spacing: 20) {
                        ForEach(0..<model.loadingRowCount(in: kind), id: \.self) { index in
                            ChatRowView(content: .placeholder(index))
                        }
                    }
                    .skeleton(identifier: "agentList.loading.skeleton")
                }
            }
            .listRow()
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .appGroupedList()
        #endif
        .pullToReload(reload)
        .accessibilityIdentifier("agentList.loading")
    }

    private func reload() async { await model.reload() }

    /// 裝置離線(已有列時)與還在連線的主機：放在大標題下面，一眼看到哪台在連(#221)。
    @ViewBuilder
    private var hostStatusRows: some View {
        if !model.isNetworkAvailable {
            Section {
                Label("No internet connection. Showing agents from your last connection.", systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .keepsIconColor()
                    .accessibilityIdentifier("agentList.offlineBanner")
            }
        }
        let waiting = kind.showsHostSetup ? model.hostsNotReady : []
        if !waiting.isEmpty {
            Section {
                ForEach(waiting, id: \.host) { waiting in
                    let next = hostTools?.ades(waiting.host)?.nextStep
                    let text = HostNotReadyText(next, reason: waiting.reason)
                    Button {
                        guard case .host(let id) = waiting.host else { return }
                        window?.continueSetup(next, of: id)
                    } label: {
                        LabeledContent {
                            Text(verbatim: text.shortTitle).foregroundStyle(.palette(.inkSecondary))
                        } label: {
                            Text(verbatim: waiting.name)
                        }
                    }
                    .listAction()
                    .accessibilityLabel(Text(verbatim: "\(waiting.name), \(text.title)"))
                    .accessibilityIdentifier("agentList.herdrNotReady.row")
                    .task(id: scenePhase == .active) {
                        if scenePhase == .active { await hostTools?.watch(waiting.host) }
                    }
                }
            }
        }
        let statuses = model.hostStatuses(at: now)
        if !statuses.isEmpty {
            Section {
                ForEach(statuses, id: \.host) { status in
                    HostLoadStatusRow(status: status) { model.retry() }
                }
            }
        }
    }

    private var list: some View {
        // 這一次繪製只投影一次(投影要走過所有主機的 snapshot);列、搜尋無結果與預讀都用同一份。
        let sections = model.spacesSections(in: kind)
        let prefetchRoutes = AgentListProjection.prefetchRoutes(from: sections, limit: Self.prefetchCount)
        return Group {
            // 寬視窗(split view 的列表欄):列是系統選取(`List(selection:)` 加同型別的 `NavigationLink(value:)`,持續高亮,HIG 20.9),
            // 聊天與多 Pane Tab 的版面圖都顯示在對話欄;窄視窗的堆疊是推入,List 不能有 selection
            // (NavigationLink 在有 selection 的 List 裡,push 後第一下返回會被吃掉,#641 查出的根因)。
            // 推入或選取看**視窗層級**的 size class(`pushesChats`):列表欄自己的環境值在 split view 的欄內可能是 compact(實測)。
            if window != nil && !pushesChats {
                List(selection: sidebarSelection) {
                    Group {
                        hostStatusRows
                        listRows(sections)
                    }
                    .listRow()
                }
                .environment(\.selectedChatRoute, window?.selectedChat)
                .environment(\.usesSidebarSelection, true)
            } else {
                List {
                    Group {
                        hostStatusRows
                        listRows(sections)
                    }
                    .listRow()
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .appGroupedList()
        #endif
        .pullToReload(reload)
        .environment(\.pushesChatsByPath, window != nil && pushesChats)
        // 記住列數,下次冷啟動的載入骨架照這個數量(#496)。
        .onAppear { model.rememberRowCount(of: sections, in: kind) }
        .onChange(of: MergedAgentListModel.rowCount(of: sections)) { model.rememberRowCount(of: sections, in: kind) }
        // 預先載入畫面上前幾列聊天的快取(列表順序變了才重做;已在記憶體的不會再讀 SQLite)。
        // 進背景不預讀(#492):前景才讀主機;切到背景時 task 被取消。
        .task(id: PrefetchKey(routes: prefetchRoutes, active: scenePhase == .active)) {
            await prefetchConversations?(prefetchRoutes, scenePhase == .active)
        }
        .overlay {
            if searchHasNoMatch(sections) {
                ContentUnavailableView.search(text: model[queryIn: kind])
                    .emptyStateLabels()
                    .accessibilityIdentifier("agentList.noMatches")
            }
        }
        // Command-F(#31):視窗的導覽狀態要求搜尋欄取得焦點(#391)。
        .onChange(of: window?.isSearchFocused ?? false) { _, focused in
            guard focused else { return }
            searchFocused = true
        }
        .onChange(of: searchFocused) { _, focused in
            if !focused { window?.isSearchFocused = false }
        }
    }

    @ViewBuilder
    private func listRows(_ sections: [SpacesSection]) -> some View {
        let failures = model.failures
        SpacesSectionsContent(
            pinned: model.pinnedTabs(in: kind), kind: kind, model: model, presentation: presentation, openInNewWindow: openInNewWindow,
            newChatInWorkspace: topBarActions.newChatInWorkspace, canNewChatInWorkspace: topBarActions.canNewChatInWorkspace)
        if let filtered = model.currentHost.flatMap({ model.hostLabel(of: $0) }),
           model[queryIn: kind].trimmingCharacters(in: .whitespaces).isEmpty,
           sections.isEmpty {
            // 篩選的主機沒有東西：留在列表裡說明，篩選鈕仍在左上角可改回所有主機。
            // 系統空狀態(ContentUnavailableView)放在列裡,與下面的「連線中斷」區塊同時出現時也不疊在一起。
            Section {
                ContentUnavailableView(
                    kind.emptyTitle, systemImage: "bubble.left.and.bubble.right",
                    description: kind.noneText(onHost: filtered.name))
                    .emptyStateLabels()
                    .accessibilityIdentifier("agentList.filterEmpty")
                    .clearRow()
                    .listRowSeparator(.hidden)
            }
        }
        if !failures.isEmpty, !searchHasNoMatch(sections) {
            // 讀不到的主機：列已經在畫面上時，錯誤放在列下方，不把列推走(行為規格 F2.9)。不用 alert,也不自動消失:
            // 重新連上才會消失;列保持最後一次讀到的樣子(HIG 20.5)。每台主機一行「主機名：原因」(#37 故事 3)。
            Section {
                ForEach(failures, id: \.host) { failure in
                    Label(failure.text, systemImage: "wifi.exclamationmark")
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                        .keepsIconColor()
                        .accessibilityIdentifier("agentList.error.\(failure.host.storedValue)")
                        .reportsErrorDisplay(
                            fingerprint: failure.text.hashValue, descriptor: failure.descriptor ?? ErrorDescriptor(category: "HostUpdates", code: "failed"),
                            area: "AgentListConnection")
                }
                Button("Try Again", systemImage: "arrow.clockwise") { model.retry() }
                    .font(.footnote)
                    .listAction()
                    .accessibilityIdentifier("agentList.retry")
            } header: {
                Text("Connection Lost")
            }
        }
    }

    /// 某台主機讀不到(Claude 方案用量只在選取中主機讀得到時顯示)。
    private func list(failedFor host: HostSelection) -> Bool {
        if case .failed? = model.list(for: host)?.phase { return true }
        return false
    }
}

/// 持有對話 model 的容器:navigationDestination 的內容可能被重建,model 與初始終端機只在第一次建立(#1715,見 `Once`)。
///
/// 聊天與這個 Pane 的終端機是**同一頁的兩種模式**(#1193):切換只換內容、不推導覽層,所以左上返回一律回聊天列表;
/// 對話 model 與聊天畫面在終端機模式時仍留著(只是隱藏),切回來閱讀位置與草稿都在。
/// `window` 有值時(split view 的對話欄)，終端機模式也記在視窗的導覽狀態(Command-Shift-T 也能切到終端機);
/// `route` 是這個聊天(用來比對視窗要開的終端機)。`initialMode` 是上次用的模式,`modeChanged` 在切換時通知呼叫端記下。
struct ConversationScreen: View {
    private let make: @MainActor () -> ConversationModel
    /// 同一台主機上某個 Pane 的終端機 model(pane id、標題、尺寸由誰持有)。
    private let makeTerminal: (@MainActor (String, String, Bool) -> PaneTerminalModel)?
    private let window: ChatPane?
    private let route: ChatRoute?
    private let initialMode: @MainActor () -> ChatPaneMode
    private let modeChanged: (@MainActor (ChatPaneMode) -> Void)?
    @State private var opening = Once<ConversationOpening>()

    init(
        model: @autoclosure @escaping @MainActor () -> ConversationModel,
        makeTerminal: (@MainActor (String, String, Bool) -> PaneTerminalModel)?,
        window: ChatPane? = nil, route: ChatRoute? = nil,
        initialMode: @autoclosure @escaping @MainActor () -> ChatPaneMode = .chat,
        modeChanged: (@MainActor (ChatPaneMode) -> Void)? = nil
    ) {
        make = model
        self.makeTerminal = makeTerminal
        self.window = window
        self.route = route
        self.initialMode = initialMode
        self.modeChanged = modeChanged
    }

    var body: some View {
        ConversationContent(
            opening: opening { ConversationOpening(model: make(), initialMode: initialMode(), makeTerminal: makeTerminal) },
            makeTerminal: makeTerminal, window: window, route: route, modeChanged: modeChanged)
    }
}

/// 打開聊天那一刻要建的東西。
@MainActor
private struct ConversationOpening {
    let model: ConversationModel
    var terminal: PaneTerminalModel?
    var wantsTerminal = false

    init(
        model: ConversationModel, initialMode: ChatPaneMode,
        makeTerminal: (@MainActor (String, String, Bool) -> PaneTerminalModel)?
    ) {
        self.model = model
        // 上次停在終端機、或這段對話只有終端機可看,就直接以終端機模式開啟(不先閃一下聊天)。
        guard initialMode == .terminal || model.features.opensInTerminal, let makeTerminal else { return }
        if model.features.terminal {
            terminal = makeTerminal(model.paneID, ConversationContent.terminalTitle(of: model), model.features.isFromConversationSource)
        } else {
            // 還不知道有沒有終端機(快照沒到):知道了再開。
            wantsTerminal = true
        }
    }
}

private struct ConversationContent: View {
    @State private var model: ConversationModel
    /// 同一台主機上某個 Pane 的終端機 model(pane id、標題、尺寸由誰持有)。
    let makeTerminal: (@MainActor (String, String, Bool) -> PaneTerminalModel)?
    let window: ChatPane?
    let route: ChatRoute?
    @State private var terminal: PaneTerminalModel?
    /// 推入中的變更頁(#310)。
    @State private var changes: ChangesModel?
    /// 用量環與面板(#513、#617):這個聊天的 Agent 在這台主機的方案用量(沒有來源時是 `nil`)。
    @Environment(\.usageSections) private var usageContext
    @Environment(\.usageHost) private var usageHost
    @Environment(\.scenePhase) private var scenePhase
    @State private var usageSection: UsageSectionModel?
    @State private var showsUsage = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// 「⋯」選單開的 sheet(#515):權限模式、待辦、背景子 Agent;模型與推理強度另用 `isChoosingModel`(畫面自己的 sheet 旗標,同輸入框的模型膠囊)。
    @State private var menuSheet: ConversationMenuSheetKind?
    @State private var isChoosingModel = false
    @State private var wantsTerminal = false

    /// 切換模式時通知呼叫端(記住每個聊天上次的模式,#1193)。
    let modeChanged: (@MainActor (ChatPaneMode) -> Void)?

    init(
        opening: ConversationOpening, makeTerminal: (@MainActor (String, String, Bool) -> PaneTerminalModel)?,
        window: ChatPane?, route: ChatRoute?, modeChanged: (@MainActor (ChatPaneMode) -> Void)?
    ) {
        _model = State(wrappedValue: opening.model)
        _terminal = State(initialValue: opening.terminal)
        _wantsTerminal = State(initialValue: opening.wantsTerminal)
        self.makeTerminal = makeTerminal
        self.window = window
        self.route = route
        self.modeChanged = modeChanged
    }

    static func terminalTitle(of model: ConversationModel) -> String {
        model.title.isEmpty ? model.paneID : model.title
    }

    var body: some View {
        modes
            .toolbar {
                // 右上角一顆玻璃膠囊 [用量環｜終端機｜⋯](#513、#844,同一個 ToolbarItemGroup 由系統合成):「⋯」是權限模式、模型、Git 變更等。
                // 終端機模式的頂列由終端機畫面自己放(只有「聊天」與字級,#1193)。
                if terminal == nil {
                    ToolbarItemGroup(placement: .primaryAction) {
                        usageRing
                        terminalButton.iconMonochrome()
                        moreMenu.iconMonochrome()
                    }
                }
            }
            .task(id: UsageLifecycleKey(active: scenePhase == .active, agentKind: model.agentKind, available: model.features.usage)) { startUsage() }
            .onChange(of: model.modelName) { _, name in usageSection?.activeGroup = name.flatMap(PlanUsage.Group.init(modelName:)) }
            .conversationPanelSheet(
                isPresented: panelBinding(compact: true), model: model, usageSection: usageSection,
                display: usageContext?.display.display ?? .used)
            .onChange(of: window?.conversationPanelToggleCount) { if model.features.usage { showsUsage.toggle() } }
            .sheet(item: $menuSheet) { ConversationMenuSheet(kind: $0, model: model).interruptionTask() }
            .sheet(isPresented: $isChoosingModel) {
                ModelSheet(model: model)
                    .interruptionTask()
            }
            // 輸入 `/model`、`/effort`:開同一份模型 sheet(#1413)。
            .onChange(of: model.showsModelSheet) { _, shown in
                guard shown else { return }
                model.showsModelSheet = false
                isChoosingModel = true
            }
            // 工作中膠囊的子 Agent 數被點了:開背景子 Agent sheet。
            .onChange(of: model.showsBackgroundAgentsSheet) { _, shown in
                guard shown else { return }
                model.showsBackgroundAgentsSheet = false
                menuSheet = .backgroundAgents
            }
            .task(id: model.canOpenChanges) { await model.refreshGitMenu() }
            .onChange(of: model.features.terminal) { _, available in
                guard available, wantsTerminal else { return }
                wantsTerminal = false
                openTerminal()
            }
            .navigationDestination(isPresented: Binding(get: { changes != nil }, set: { if !$0 { changes = nil } })) {
                if let changes {
                    ChangesView(model: changes) { review in
                        // 聊天收下了才清評論並回到聊天(機密偵測的確認在聊天畫面);沒收下就留在原頁。
                        if changes.handOff(review, to: { model.sendReview($0, sessionID: $1) != nil }) { self.changes = nil }
                    }
                }
            }
            // 快照到了才知道這段對話只有終端機可看(還原的視窗);這不是使用者的選擇,不記成上次模式。
            .onChange(of: model.features.opensInTerminal) { _, only in
                if only { openTerminal(remembers: false) }
            }
            .onChange(of: window?.openedTerminal, initial: true) { _, opened in
                if let route, opened == route, terminal == nil { openTerminal() }
            }
    }

    /// 聊天與終端機兩種模式(#1193):同一頁換內容。對話 model(`model`,含草稿與已載入的訊息)留在這個畫面的 `@State`,
    /// 不隨模式重建;終端機模式時聊天畫面移出階層(輸入列是 `safeAreaBar`,隱藏手段蓋不住它,會與終端機的按鍵列重疊、
    /// 也會留在 VoiceOver 與畫面樹裡),切回聊天時重新建立並以已載入的內容開啟。
    @ViewBuilder
    private var modes: some View {
        #if canImport(UIKit)
        if let terminal {
            // 只有一個終端機畫面,能力翻轉(來源關閉、重開)不重建它;沒有對話可看也不能回答的來源不給切回聊天。
            PaneTerminalView(
                model: terminal, openChat: model.features.chat ? { closeTerminal() } : nil,
                usageRing: model.features.chat ? usageRingData : nil)
            .modifier(SourceTerminalPrompt(model: model))
        } else {
            ConversationView(model: model)
        }
        #else
        ConversationView(model: model)
        #endif
    }

    /// 切回聊天模式(頂列「聊天」鈕):清掉終端機 model 與視窗記的終端機模式。
    private func closeTerminal() {
        guard terminal != nil else { return }
        terminal = nil
        if let route, window?.openedTerminal == route { window?.openedTerminal = nil }
        modeChanged?(.chat)
    }

    private struct UsageLifecycleKey: Hashable {
        var active: Bool
        var agentKind: String?
        var available: Bool
    }

    /// 用量:herdr 與其他對話來源的聊天都有。
    @ViewBuilder
    private var usageRing: some View {
        if model.features.usage {
            UsageRingButton(data: usageRingData)
        }
    }

    private var usageRingData: UsageRingData {
        UsageRingData(
            state: usageRingState, showsPopover: panelBinding(compact: false), tap: { showsUsage = true },
            model: model, usageSection: usageSection, display: usageContext?.display.display ?? .used)
    }

    /// 頂列終端機按鈕(#844):只在能開終端機時顯示。
    @ViewBuilder
    private var terminalButton: some View {
        if makeTerminal != nil, model.features.terminal {
            PaneSwitchButton(.terminal) { openTerminal() }
        }
    }

    private var moreMenu: some View {
        ConversationMoreMenu(
            model: model, usageSummary: usageSummary, select: selectMenuItem)
    }

    /// 聊天面板的開關(#617):compact 是 sheet、regular 是 popover,只有符合目前 size class 的那個開。
    private func panelBinding(compact: Bool) -> Binding<Bool> {
        Binding(
            get: { showsUsage && (horizontalSizeClass == .compact) == compact },
            set: { showsUsage = $0 })
    }

    /// 頂列用量環的內容:固定只取 Context(#1500),方案用量在用量 sheet 裡看。
    private var usageSummary: UsageSummary? {
        UsageSummary.make(
            contextUsed: model.displayProgress.contextPercent,
            display: usageContext?.display.display ?? .used)
    }

    /// 頂列用量環的狀態(#644):Context 還沒讀到第一次結果前是載入中。
    private var usageRingState: UsageRingState {
        UsageRingState.make(
            summary: usageSummary, isContextLoading: model.isSessionStatusLoading,
            showsOpenProgress: model.showsOpenProgress)
    }

    /// 聊天在畫面上才查方案用量,離開或進背景就停(沒有來源的 Agent 種類不查)。
    private func startUsage() {
        guard scenePhase == .active, model.features.usage else {
            usageSection?.disappeared()
            return
        }
        let account = model.sourceUsagePaneID.map(PlanUsageAccount.sourceChat) ?? .host
        if usageSection == nil, let usageContext, let usageHost,
            let agent = AgentID.planUsageAgent(agentKind: model.agentKind, fromSource: account != .host) {
            let section = usageContext.section(usageHost, [agent], false, account)
            section.activeGroup = model.modelName.flatMap(PlanUsage.Group.init(modelName:))
            // 這台主機沒有啟用這個 Agent 的用量(#477):當作沒有來源。
            if !section.agents.isEmpty { usageSection = section }
        }
        usageSection?.appeared()
    }

    /// 點「⋯」選單的項目:開各自的 sheet 或畫面。
    private func selectMenuItem(_ item: ConversationMoreMenuPlan.Item) {
        switch item {
        case .usage: showsUsage = true    // 開面板(從用量環展開)
        case .permissionMode: menuSheet = .permissionMode
        case .model:
            model.clearControlSwitchFailure()
            isChoosingModel = true
        case .todos: menuSheet = .todos
        case .backgroundAgents: menuSheet = .backgroundAgents
        case .gitChanges: changes = model.makeChanges()
        }
    }

    /// 切到終端機模式(頂列「終端機」鈕與 Command-Shift-T)。
    private func openTerminal(remembers: Bool = true) {
        guard let makeTerminal, terminal == nil else { return }
        guard model.features.terminal else {
            // 快照還沒到時的「開終端機」先記著。
            if !model.isOriginKnown { wantsTerminal = true }
            return
        }
        endEditing()  // 聊天輸入框的鍵盤先收起,終端機要點了才升起鍵盤(#918)。
        terminal = makeTerminal(model.paneID, Self.terminalTitle(of: model), model.features.isFromConversationSource)
        if let window, let route, window.openedTerminal != route { window.openedTerminal = route }
        if remembers { modeChanged?(.terminal) }
    }

    private func endEditing() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}

/// 一台還在連線的主機(#221):主機圖示、名稱與「連線中…」(系統小型進度);超過 10 秒換成「仍在連線…」與「再試一次」。
struct HostLoadStatusRow: View {
    let status: HostLoadStatus
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HostIconBadge(status.icon, diameter: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: status.name)
                Text(stateText)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("agentList.host.\(status.host.storedValue)")
            Spacer(minLength: 8)
            switch status.state {
            case .connecting:
                ProgressView()
                    .accessibilityHidden(true)
            case .stillConnecting:
                Button("Try Again", action: retry)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("agentList.host.\(status.host.storedValue).retry")
            }
        }
    }

    private var stateText: LocalizedStringKey {
        switch status.state {
        case .connecting: "Connecting…"
        case .stillConnecting: "Still connecting…"
        }
    }
}

/// Agent 狀態同時用文字、符號形狀與顏色表示，不只靠顏色(DESIGN.md)。
/// 顏色只上在符號(`StatusTone`);文字用主要色或次要文字色，不上狀態色(#237)。
struct StatusLabel: View {
    let status: AgentStatus

    var body: some View {
        // 不用 `Label`:在 List 列裡 Label 套的是列表樣式(圖示固定欄寬、標題對齊列文字),放進 `fixedSize` 的右側欄
        // 算不出理想寬度，標題被擠成極窄、一字一行，整列被撐高(#35)。
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: status.symbol)
                .foregroundStyle(status.tone.style)
            Text(status.title)
                .foregroundStyle(status.textEmphasis.style)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// section 標題：組名 + 數量(#37 故事 18)。一般大小寫，不全大寫(HIG 20.2)。
struct AgentSectionHeader: View {
    let group: AgentGroup
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(group.title)
            // 不再疊一層 `.secondary`:section 標題本身已是次要色，再疊一次對比只剩約 2:1(#35)。
            Text(count, format: .number)
                .monospacedDigit()
        }
        .textCase(nil)
        .foregroundStyle(.palette(.inkSecondary))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agentList.section.\(group)")
    }
}

extension AgentGroup {
    var title: LocalizedStringKey {
        switch self {
        case .pinned: "Pinned"
        case .needsYou: "Needs You"
        case .working: "Working"
        case .idle: "Idle"
        }
    }
}

extension AgentStatus {
    /// 「需要你」一律有 `!` 符號(DESIGN.md 顏色一節)。每個狀態的形狀都不同。
    var symbol: String {
        switch self {
        case .blocked: "exclamationmark.circle.fill"
        case .working: "ellipsis.circle.fill"
        // 實心圓 = 有未讀的回覆、空心圓 = 已讀(行為規格 F2.5;列表會把未讀折算成 done、已讀折算成 idle)。
        case .done: "circle.fill"
        case .idle: "circle"
        case .unknown: "questionmark.circle"
        }
    }
}

extension EnvironmentValues {
    /// 列以導覽路徑推入(窄視窗的 `NavigationStack(path:)`);`false` 時列是 split view 的選取。
    @Entry var pushesChatsByPath = false
    /// iPad split view 列表目前選取的聊天(`selectionFill(for:)` 用);獨立的 NavigationStack 沒有選取。
    @Entry var selectedChatRoute: ChatRoute?
    /// 列是寬視窗列表欄的系統選取(值是 `SidebarSelection`);`false` 是窄視窗的推入或沒有視窗狀態的列表。
    @Entry var usesSidebarSelection = false
}

extension View {
    /// 聊天列表的列底(#1558):選取列(iPad)換一個底,文字不換色(#238)。
    func selectionFill(for route: ChatRoute) -> some View {
        modifier(SelectionFillModifier(route: route))
    }
}

private struct SelectionFillModifier: ViewModifier {
    let route: ChatRoute
    @Environment(\.selectedChatRoute) private var selectedChatRoute

    // 不用 if/else 分支：選取切換時列的 identity 不變(滑動與選單狀態不重建)。
    func body(content: Content) -> some View {
        let isSelected = selectedChatRoute == route
        content
            .foregroundStyle(.palette(.ink))
            .listRow(selected: isSelected)
    }
}

private struct AwayTransitionKey: Equatable {
    var active: Bool
    var at: Date?
}
