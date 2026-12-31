import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent

/// 一個視窗的導覽狀態(#37 故事 21、#31):Agent 列表之上以 sheet 開啟的畫面、兩欄的選取、鍵盤快捷鍵。
///
/// 頂層是 5 個 tab(聊天、Bot、檔案、流量、設定,#376、#848、#1739);付費牆與歡迎頁是 sheet,一次只開一個;帳號頁在設定 tab 的堆疊裡(#852)。
/// iPad 多視窗時每個視窗各一份(由 `TopNavigationView` 持有);主機清單與選取中主機(`HostsModel`)是全 app 共用的。
/// 聊天 tab 導覽堆疊的目的地(#641):整個堆疊只註冊這一個型別的 `navigationDestination(for:)`。
package enum ChatsDestination: Hashable {
    case chat(ChatRoute)
    case layout(SpacesLayoutRoute)

    package var chatRoute: ChatRoute? {
        if case .chat(let route) = self { route } else { nil }
    }
}

extension ChatsDestination: HidesTabBarOnPush {
    /// 聊天(對話或 Pane 終端機)隱藏;版面圖保留 tab bar。
    /// 從聊天再推入的頁面(「⋯」的 Pane 終端機、Git 變更、顯示版面、Subagent)不在路徑上,靠路徑上的聊天一起隱藏。
    var hidesTabBar: Bool { chatRoute != nil }
}

/// 寬視窗列表欄的選取(`List(selection:)` 的值):聊天,或多 Pane Tab 的版面圖。兩者都顯示在對話欄。
enum SidebarSelection: Hashable {
    case chat(ChatRoute)
    case layout(SpacesLayoutRoute)
}

@MainActor
@Observable
public final class TopNavigationModel {
    /// 目前選的 tab。
    public var tab = TopLevelTab.chats {
        didSet {
            guard tab != oldValue else { return }
            if let kind = tab.chatListKind { chatKind = kind }
            paneNavigated()
            visibleChatMayHaveChanged()
        }
    }
    /// 目前(或最後一次)在哪個聊天分頁;下面沒指明分頁的屬性都是它的。
    public private(set) var chatKind = ChatListKind.chats
    /// 目前開著的 sheet;`nil` 表示沒有 sheet。
    public var sheet: TopLevelSheet?
    /// 這個 build 有提供 Purrdr Plus 嗎(#676)。`false` 時 `purrdr://plus` 不動作。
    public var offersPlus = true
    /// 等著匯入的主機配對連結(`purrdr://pair?…`)。設定 tab 出現時帶入新增主機編輯器，之後清掉。
    public var pendingHostImport: URL?
    /// 等著開「主機服務」子頁的主機(點了主機服務通知,#293、#1146)。設定 tab 出現時推入[主機詳細頁, 主機服務]，之後清掉。
    public var pendingHostService: UUID?
    /// 要檔案 tab 開到哪個資料夾(聊天檔案卡片的「在檔案中顯示」,#1142);檔案 tab 套用後清掉。
    package var pendingFilesReveal: FilesRevealRequest?
    private var filesRevealSerial = 0
    /// 要開某台主機的 Agent 頁(聊天用量面板的「開啟用量讀取」,#1267);設定 tab 開啟後清掉。
    public var pendingAgentSettings: UUID?
    /// 要開所有主機用量頁(點了方案用量通知或聊天面板的入口);設定 tab 開啟後清掉。
    public var pendingAllUsage = false
    /// 點了新裝置核准通知(#1016):核准提示看到它變動,就讓那台主機按過「稍後」的請求重新出現。`count` 讓連點同一台也算變動。
    public private(set) var deviceApprovalReopen = DeviceApprovalReopen(host: nil, count: 0)
    public let interruptions = InterruptionCenter()
    /// 等著開新增主機引導(Agent 列表沒有主機時的「新增主機」,#332)。設定 tab 出現時推入，之後清掉。
    public var pendingAddHost = false
    /// 等著開詳細頁的主機(`purrdr://settings/host/<id>`,#851)。設定 tab 出現時推入，之後清掉。
    public var pendingSettingsHost: UUID?
    /// 要開帳號頁(點了每日上限通知、`purrdr://` 之外的入口,#852)。設定 tab 出現時推入，之後清掉。
    public var pendingAccount = false
    /// 要開 Purrdr Plus 頁(`purrdr://plus`,ADR-0030)。設定 tab 出現時推入，之後清掉。
    public var pendingPlus = false

    // MARK: - 兩個聊天分頁

    @ObservationIgnored private var chatsPane: ChatPane?
    @ObservationIgnored private var botsPane: ChatPane?

    /// 一個聊天分頁的狀態(第一次用到時建立)。
    package func pane(_ kind: ChatListKind) -> ChatPane {
        if let pane = kind == .chats ? chatsPane : botsPane { return pane }
        let pane = ChatPane(kind: kind, navigation: self)
        pane.pushesChatsOnPath = pushesChatsOnPath
        if kind == .chats { chatsPane = pane } else { botsPane = pane }
        return pane
    }

    private var current: ChatPane { pane(chatKind) }

    /// 目前聊天分頁開著的聊天。
    public var selectedChat: ChatRoute? {
        get { current.selectedChat }
        set { current.selectedChat = newValue }
    }

    package var chatsPath: [ChatsDestination] {
        get { current.chatsPath }
        set { current.chatsPath = newValue }
    }

    /// 由畫面依 size class 設定,兩個分頁一起。
    package var pushesChatsOnPath = false {
        didSet {
            chatsPane?.pushesChatsOnPath = pushesChatsOnPath
            botsPane?.pushesChatsOnPath = pushesChatsOnPath
        }
    }

    // MARK: - 正開著的聊天

    /// 畫面上看得到的那個聊天:選中的分頁開著的那一個。不在聊天分頁、或被新增頁蓋住時沒有。
    /// 「正開著」只由這裡決定,畫面不各自回報。
    package var visibleChat: ChatRoute? {
        guard let kind = tab.chatListKind else { return nil }
        let pane = pane(kind)
        return pane.isNewItemOpen ? nil : pane.selectedChat
    }

    /// 這個視窗已經回報給列表「開著」的聊天:換了才記上一個離開、新的出現,同一個聊天只計一次(#641)。
    @ObservationIgnored private var reportedChat: ChatRoute?

    /// 分頁、選取或新增頁變了就呼叫。
    func visibleChatMayHaveChanged() {
        guard !isMovingChat, let list = hosts?.agentList else { return }
        let chat = visibleChat
        guard chat != reportedChat else { return }
        if let reportedChat { list.chatDisappeared(reportedChat) }
        if let chat { list.chatAppeared(chat) }
        reportedChat = chat
    }

    // MARK: - 導覽動作(#685)

    /// 開聊天:落在它種類的分頁(窄視窗放進路徑,寬視窗顯示在對話欄);列表還沒讀到就用目前的聊天分頁。
    /// 在聊天分頁上而種類在另一個分頁時一起切過去。新增聊天、橫幅、版面圖選 Pane 都走這裡。
    public func openChat(_ route: ChatRoute) {
        let kind = listKind(of: route) ?? chatKind
        if kind != chatKind {
            if tab.chatListKind != nil { tab = kind.tab } else { chatKind = kind }
        }
        pane(kind).selectedChat = route
    }

    /// 新增頁建好的聊天(新增頁已收掉)。還在那個分頁就打開;使用者切走了就只放在它的分頁準備好:
    /// 不切分頁、不蓋掉那裡開著的別的聊天,也不記成上次開的聊天。
    package func showStartedChat(_ route: ChatRoute, from origin: ChatListKind) {
        if tab.chatListKind == origin { return openChat(route) }
        let target = pane(listKind(of: route) ?? origin)
        guard target.selectedChat == nil else { return }
        isMovingChat = true
        target.selectedChat = route
        isMovingChat = false
    }

    /// 從外部開啟(通知、即時動態、小工具、連結):一律切到它的分頁;還不知道種類先落在聊天。
    private func showChat(_ route: ChatRoute) {
        let kind = listKind(of: route) ?? .chats
        tab = kind.tab
        pane(kind).selectedChat = route
    }

    /// 返回:窄視窗從路徑退一層(選取跟著對齊);寬視窗清掉對話欄的選取。
    public func back() {
        current.back()
    }

    private func listKind(of route: ChatRoute) -> ChatListKind? {
        hosts?.agentList.listKind(of: route)
    }

    private func pane(showing chat: ChatRoute) -> ChatPane? {
        ChatListKind.allCases.map { pane($0) }.first { $0.selectedChat == chat }
    }

    /// 開著的聊天裡,讀到列表才知道放錯分頁的那一個。畫面看到它就呼叫 `placeSelectedChats()`。
    package var misplacedChat: ChatRoute? {
        for kind in ChatListKind.allCases {
            if let chat = pane(kind).selectedChat, let actual = listKind(of: chat), actual != kind { return chat }
        }
        return nil
    }

    /// 冷啟動的通知、還原上次的聊天:打開時還不知道種類,知道了就移到它的分頁。這不算使用者導覽。
    /// 不換掉使用者正在看的:那個聊天沒在看,而目標分頁正顯示中或已經開著別的聊天時,只把它從原分頁收掉。
    package func placeSelectedChats() {
        guard let chat = misplacedChat, let source = pane(showing: chat), let kind = listKind(of: chat) else { return }
        let target = pane(kind)
        let isShown = tab.chatListKind == source.kind
        if !isShown, tab == kind.tab || (target.selectedChat != nil && target.selectedChat != chat) {
            isMovingChat = true
            source.selectedChat = nil
            isMovingChat = false
            hosts?.recordOpenChat(from: chat, to: nil)
        } else {
            let terminal = source.openedTerminal
            isMovingChat = true
            // 先開在目標分頁、切過去,最後才清原分頁:畫面上的聊天不會先退回列表。
            target.selectedChat = chat
            target.openedTerminal = terminal
            if isShown { tab = kind.tab } else if chatKind == source.kind, tab.chatListKind == nil { chatKind = kind }
            source.selectedChat = nil
            isMovingChat = false
        }
        visibleChatMayHaveChanged()
    }

    @ObservationIgnored private var isMovingChat = false

    func paneNavigated() {
        if !isMovingChat { restoration.navigated() }
    }

    /// App 鎖:從 app 外部來的導航(深層連結、推播)鎖定中等解鎖後才執行,只留最後一個。
    private let appLock: AppLock?

    private func whenUnlocked(_ navigation: @escaping @MainActor () -> Void) {
        guard let appLock else { return navigation() }
        appLock.whenUnlocked(navigation)
    }

    /// 外部開啟的網址(冷啟動與背景都走這裡):鎖定中延後。
    public func openExternal(_ url: URL) {
        // 連結的目的地優先;要不要收起剛還原的聊天以連結到達的當下為準,鎖定中也一樣。
        let wantsChatList = url.scheme?.lowercased() == Self.urlScheme && url.host()?.lowercased() == "chats"
        let closesRestoredChat = restoration.openedExternally(wantsChatList: wantsChatList)
        whenUnlocked { [self] in
            open(url)
            if closesRestoredChat { selectedChat = nil }
        }
    }

    /// 點了推播通知:鎖定中延後;解鎖後收起 sheet,依主機 model 轉出的目的地開聊天或主機編輯頁。
    public func openPush(_ route: PushRoute, hosts: HostsModel) {
        _ = restoration.openedExternally(wantsChatList: false)
        whenUnlocked { [self] in
            let destination = hosts.open(route)
            openPushDestination(destination)
            // 先開對話(冷啟動、離線都看得到),再向主機確認它還在不在。
            guard case .chat(let chat) = destination else { return }
            pushedChatCheck = Task { await returnToListIfGone(chat, hosts: hosts) }
        }
    }

    /// 點通知開出的聊天已經不在:回聊天列表並說明。使用者已經開了別的就不動。
    private func returnToListIfGone(_ chat: ChatRoute, hosts: HostsModel) async {
        guard await hosts.conversationIsGone(chat), let pane = pane(showing: chat) else { return }
        tab = pane.kind.tab
        pane.clear()
        pushedChatIsGone = true
    }

    /// 測試接點:最近一次點通知後的確認。
    @ObservationIgnored package private(set) var pushedChatCheck: Task<Void, Never>?
    /// 要說明「通知指的聊天已經不在」(打斷仲裁呈現,按下後清掉)。
    package var pushedChatIsGone = false

    /// UI 測試用:是否處理 `purrdr://testing-…` 測試連結。只有 `-uiTesting` 啟動時由 composition root 開啟,正式 app 一律忽略。
    public var allowsTestingLinks = false
    /// 測試連結指定的字級類別名稱(`UICTContentSizeCategory…`);`nil` 是系統字級。畫面把它套到視窗,讓 UI 測試不重啟就能換字級。
    public private(set) var testingContentSizeCategory: String?
    /// 測試連結指定的外觀(`light`／`dark`);`nil` 跟隨系統。
    public private(set) var testingAppearance: String?

    public init(appLock: AppLock? = nil, hosts: HostsModel? = nil) {
        self.appLock = appLock
        self.hosts = hosts
    }

    // MARK: - 回到上次開著的聊天(#1707)

    /// 記下與讀回上次開著的聊天;沒給就不記、不還原。
    @ObservationIgnored private weak var hosts: HostsModel?
    @ObservationIgnored private var restoration = ChatRestoration()
    /// 測試接點:還原的聊天還在不在的確認。
    package var restoredChatCheck: Task<Void, Never>? { restoration.check }

    /// 視窗出現後回到上次開著的聊天:不等主機連上就開,之後確認它已經關閉才回列表。
    public func restoreLastChat() {
        guard let hosts, let chat = hosts.takeChatToRestore(), restoration.restore(chat) else { return }
        selectedChat = chat
        restoration.checking(Task { await returnToListIfClosed(chat, hosts: hosts) })
    }

    /// app 進背景:啟動階段結束(`ChatRestoration`)。
    public func enteredBackground() {
        restoration.enteredBackground()
    }

    func chatSelectionChanged(from old: ChatRoute?, to new: ChatRoute?) {
        if !isMovingChat {
            hosts?.recordOpenChat(from: old, to: new)
            restoration.selectionChanged(to: new)
        }
        visibleChatMayHaveChanged()
    }

    /// 快照能下結論(聊天在,或清單完整而確定不在)才停;herdr 或來源還沒就緒、主機連不上就跟著即時更新繼續看,
    /// 使用者離開這個聊天就取消。不顯示任何說明。
    private func returnToListIfClosed(_ chat: ChatRoute, hosts: HostsModel) async {
        let updates = hosts.member(for: chat.host).list.updates
        let reads = updates.snapshotReads()
        func isClosed(_ snapshot: HostSnapshot?) -> Bool? {
            guard let snapshot else { return nil }
            if snapshot.agents.contains(where: { $0.paneID == chat.paneID }) { return false }
            return snapshot.hasNoChat(paneID: chat.paneID) ? true : nil
        }
        var closed = isClosed(await updates.readNow())
        if closed == nil, !Task.isCancelled {
            let watching = Task { await updates.liveUpdates.attach() }
            defer { watching.cancel() }
            for await _ in reads {
                closed = isClosed(updates.snapshot)
                if closed != nil { break }
            }
        }
        guard !Task.isCancelled, closed == true else { return }
        pane(showing: chat)?.selectedChat = nil
    }

    /// 列表看得到的 Agent,依 Spaces 的畫面順序(段落、Tab)。鍵盤切換 Agent 用:只含單一 Pane 的 Agent Tab
    /// (終端機與多個 Pane 的 Tab 要先開版面圖選 Pane,沒有單一對話可選)。列表合併了所有主機(#39),所以含所有主機的 Agent。
    public func visibleAgents(_ sections: [SpacesSection]) -> [ChatRoute] {
        sections.flatMap(\.tabs).compactMap { tab in
            guard case .agent = tab.avatar, case .pane(let route) = tab.target else { return nil }
            return route
        }
    }

    /// 視窗出現了：第一次開啟 app 時開出歡迎頁(#34)。已經有 sheet(例如冷啟動的深層連結)時不蓋掉它。
    public func launched(welcome: WelcomeModel) {
        guard sheet == nil, welcome.takeFirstLaunch() else { return }
        sheet = .welcome
    }

    /// 從設定再看一次歡迎頁(同一時間只開一個 sheet)。
    public func showWelcome() {
        sheet = .welcome
    }

    /// 開啟 Demo 模式(歡迎頁的「Start Demo Mode」、帳號與設定的開關確認後):只剩範例主機,回到聊天列表。
    public func startDemoMode(hosts: HostsModel) {
        hosts.enterDemoMode()
        resetChats()
        sheet = nil
    }

    /// 結束 Demo 模式(確認後):有已存主機回聊天列表,沒有回首次導覽頁。
    public func endDemoMode(hosts: HostsModel) {
        switch hosts.exitDemoMode() {
        case .chats:
            resetChats()
            sheet = nil
        case .welcome:
            resetChats()
            showWelcome()
        }
    }

    /// 結束 Demo 的所有路徑(退出膠囊、帳號開關、Demo 中儲存自己的主機)都要清聊天選取與路徑(不換 tab,見下):
    /// 訂閱主機的結束事件,不依賴呼叫端記得走 `endDemoMode`。
    public func observeDemoExit(of hosts: HostsModel) {
        // 只清聊天選取與路徑,不換 tab:Demo 中在新增主機引導存了自己的主機時,使用者還在引導最後一頁(通知開關、完成鈕)。
        // 要回聊天列表的出口(退出膠囊、帳號開關)由 `endDemoMode` 自己換 tab。
        hosts.addDemoExitObserver(owner: self) { [weak self] in self?.clearChatSelection() }
    }

    /// 回到聊天 tab 的列表(關掉範例或真實主機的聊天,選取清掉)。
    private func resetChats() {
        tab = .chats
        clearChatSelection()
    }

    private func clearChatSelection() {
        for kind in ChatListKind.allCases { pane(kind).clear() }
    }

    /// 歡迎頁的「新增主機」:收起歡迎頁、選設定 tab 並直接進新增主機引導(#332:各入口都走引導)。
    public func welcomeAddHost() {
        openAddHost()
    }

    /// 主機選單的「新增主機…」、Agent 列表空狀態的「新增主機」:選設定 tab 並直接進新增主機引導。
    public func openAddHost() {
        pendingAddHost = true
        tab = .settings
        sheet = nil
    }

    /// 點了主機服務通知:選設定 tab 並推入那台主機的「主機服務」子頁(版本與更新在那裡,#1146、ADR-0029)。
    public func openHostService(_ id: UUID) {
        pendingHostService = id
        tab = .settings
        sheet = nil
    }

    /// 點了主機離線／已恢復通知:選設定 tab 並推入那台主機的詳細頁(狀態在那裡,#1146、ADR-0029)。
    public func openHostPage(_ id: UUID) {
        pendingSettingsHost = id
        tab = .settings
        sheet = nil
    }

    /// 開帳號頁:切到設定 tab,由設定 tab 在它的堆疊推入帳號頁(#852)。
    public func openAccount() {
        pendingAccount = true
        tab = .settings
        sheet = nil
    }

    /// 開 Purrdr Plus 頁:切到設定 tab,由設定 tab 在它的堆疊推入 `.plus` 路由(ADR-0030)。
    public func openPlus() {
        pendingPlus = true
        tab = .settings
        sheet = nil
    }

    /// 在檔案中顯示(#1142、ADR-0029):選取那台主機、切到檔案 tab,資料夾路徑鏈整條換掉(返回一層一層退回)。
    /// 跨 tab 入口不記來源 tab,要回聊天就點聊天 tab。
    package func revealInFiles(host: HostSelection, routes: [String], hosts: HostsModel) {
        sheet = nil
        if hosts.selection != host { hosts.select(host) }
        filesRevealSerial += 1
        pendingFilesReveal = FilesRevealRequest(host: host, routes: routes, serial: filesRevealSerial)
        tab = .files
    }

    /// 開某台主機的 Agent 頁(聊天用量面板的「開啟用量讀取」,#1267):切到設定 tab,路徑 [主機詳細頁, Agent]。
    public func openAgentSettings(of id: UUID) {
        pendingAgentSettings = id
        tab = .settings
        sheet = nil
    }

    /// 要直接開某台主機的 herdr 頁(聊天列表的「完成設定」,#1580);設定 tab 開啟後清掉。
    public var pendingHerdrSetup: UUID?

    /// 開某台主機的 herdr 頁:切到設定 tab,路徑 [主機詳細頁, herdr]。
    public func openHerdrSetup(of id: UUID) {
        pendingHerdrSetup = id
        tab = .settings
        sheet = nil
    }

    public var pendingADEPage: ADEPageRequest?

    /// 到那台主機設定這個工具的頁面。範例主機也有工具的步驟頁(只有 Bot 分頁的提示會走到);herdr 那一頁只給已存主機。
    package func openToolSetup(_ tool: HostADEs.Tool, on host: HostSelection) {
        if tool.startsChats, case .host(let id) = host { return openHerdrSetup(of: id) }
        pendingADEPage = ADEPageRequest(host: host, ade: tool.id)
        tab = .settings
        sheet = nil
    }

    /// 要直接開某台主機的連線方式頁;設定 tab 開啟後清掉。
    public var pendingConnections: UUID?

    /// 開某台主機的連線方式頁:切到設定 tab,路徑 [主機詳細頁, 連線方式](ADR-0029)。
    public func openConnections(of id: UUID) {
        pendingConnections = id
        tab = .settings
        sheet = nil
    }

    /// 主機還不能用時的下一步:知道要設定哪一個工具就開它的頁;還沒讀到工具清單、要使用者選、或沒有明確的一個,開主機頁。
    package func continueSetup(_ next: HostADEs.NextStep?, of id: UUID) {
        if case .setUp(let tool) = next { openToolSetup(tool, on: .host(id)) } else { openHostPage(id) }
    }

    /// 開所有主機用量頁:切到設定 tab。
    public func openAllUsage() {
        pendingAllUsage = true
        tab = .settings
        sheet = nil
    }

    /// 點了通知(#668):收起 sheet;聊天類通知(已開出聊天)一律切回聊天 tab,不論目前在哪個 tab;
    /// 主機服務通知開那台主機的主機服務子頁、主機離線／恢復開主機詳細頁;每日上限通知切到設定 tab 開帳號頁;測試通知(`nil`)只收起 sheet、不換 tab。
    public func openPushDestination(_ destination: PushDestination?) {
        sheet = nil
        switch destination {
        case .chat(let route): showChat(route)
        case .hostService(let id): openHostService(id)
        case .accountNotifications: openAccount()
        case .hostPage(let id): openHostPage(id)
        case .allUsage: openAllUsage()
        case .deviceApproval(let id):
            tab = .chats
            deviceApprovalReopen = DeviceApprovalReopen(host: .host(id), count: deviceApprovalReopen.count + 1)
        case nil: break
        }
    }

    /// 「＋」與快捷鍵:切到那一種的聊天分頁,把新增頁推進來(#621)。沒指定種類時照目前的聊天分頁。
    public func openNewItem(_ choice: NewItemKind? = nil) {
        let kind = choice?.listKind ?? tab.chatListKind ?? .chats
        // Bot 分頁上沒有任何主機能新增時,快捷鍵不做事(那裡也沒有「＋」)。
        if choice == nil, hosts?.newItemKinds(in: kind).isEmpty == true, hosts?.isReadingNewItemKinds(in: kind) == false { return }
        tab = kind.tab
        current.newItemChoice = choice
        current.isNewItemOpen = true
    }

    /// 列長按選單的「在此新增聊天」:推入新增聊天,預選那台主機與 Workspace。
    public func startNewChat(inWorkspace workspaceID: String, on host: HostSelection) {
        openNewItem(.chat)
        current.newItemPreselection = NewChatPreselection(host: host, workspaceID: workspaceID)
    }

    /// 執行鍵盤快捷鍵。`visibleAgents` 是列表目前看得到的 Agent,依畫面順序。
    public func perform(_ command: KeyboardCommand, visibleAgents: [ChatRoute]) {
        switch command {
        case .nextAgent: selectAdjacentAgent(offset: 1, in: visibleAgents)
        case .previousAgent: selectAdjacentAgent(offset: -1, in: visibleAgents)
        case .search: current.isSearchFocused = true
        case .openTerminal: if let selectedChat { current.openedTerminal = selectedChat }
        case .newChat: openNewItem()
        case .settings:
            // 設定 tab(#852):帳號與 App 設定都在裡面。
            tab = .settings
            sheet = nil
        case .showChats, .showBots, .showFiles, .showTraffic, .showSettingsTab:
            if let tab = command.tab { self.tab = tab }
        case .toggleConversationPanel: current.toggleConversationPanel()
        case .openInNewWindow:
            // 開視窗要 `openWindow`(畫面的環境值),由 `TopNavigationView` 的 `WindowCommands` 處理。
            break
        }
    }

    /// 依列表順序選上／下一個 Agent;到頭或到底就停住(不繞回)。選取的 Agent 不在列表上時，從頭(或尾)開始。
    private func selectAdjacentAgent(offset: Int, in agents: [ChatRoute]) {
        guard !agents.isEmpty else { return }
        guard let current = selectedChat.flatMap(agents.firstIndex(of:)) else {
            selectedChat = offset > 0 ? agents.first : agents.last
            return
        }
        selectedChat = agents[min(max(current + offset, 0), agents.count - 1)]
    }

    /// 處理深層連結。認得就開對應畫面並回傳 `true`;不認得的連結不改變畫面。
    @discardableResult
    public func open(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == Self.urlScheme else { return false }
        switch url.host()?.lowercased() {
        case "settings":
            // `purrdr://settings/host/<id>`:切到設定 tab 開那台主機的詳細頁(#851)。
            // `purrdr://settings`(不帶路徑)只切到設定 tab(#852)。
            if url.pathComponents.count > 1 {
                guard let hostID = Self.settingsHostID(in: url) else { return false }
                pendingSettingsHost = hostID
            }
            sheet = nil
            tab = .settings
        case "chats":
            // 桌面小工具沒有 Agent 時的連結(#763):只開聊天列表。
            sheet = nil
            tab = .chats
        case "plus":
            // 付費牆(#246):未加入會員也能從連結看方案。Plus 關閉(#676)時什麼都不做。
            // 只有一種呈現(ADR-0030):切到設定 tab 推入 Purrdr Plus 頁,不再開 sheet。
            guard offersPlus else { return false }
            openPlus()
        case "testing-content-size":
            // UI 測試不重啟換 Dynamic Type:`purrdr://testing-content-size?category=<類別>`,沒帶就回到系統字級。
            guard allowsTestingLinks else { return false }
            testingContentSizeCategory = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "category" }?.value
        case "testing-appearance":
            guard allowsTestingLinks else { return false }
            testingAppearance = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "style" }?.value
        case "testing-chat":
            // UI 測試直接開聊天:`purrdr://testing-chat?host=<主機身分>&pane=<pane id>`(省下從列表逐步點進去)。
            // 只在 `-uiTesting`(`allowsTestingLinks`)接受;缺參數或主機看不懂就不動作。
            guard allowsTestingLinks else { return false }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let hostValue = items.first(where: { $0.name == "host" })?.value,
                  let host = HostSelection(storedValue: hostValue),
                  let paneID = items.first(where: { $0.name == "pane" })?.value, !paneID.isEmpty
            else { return false }
            sheet = nil
            showChat(ChatRoute(host: host, paneID: paneID))
        case "pair":
            // 系統相機掃 QR code(主機配對指令的 `purrdr://pair?…`)或點連結都會走到這裡;
            // 內容在設定 tab 裡解析與說明。
            pendingHostImport = url
            sheet = nil
            tab = .settings
        default:
            return false
        }
        return true
    }

    /// 那台主機詳細頁的深層連結(`open(_:)` 認得的 `purrdr://settings/host/<id>`);Demo 主機沒有詳細頁,回 `nil`。
    package static func settingsURL(for host: HostSelection) -> URL? {
        guard case .host(let id) = host else { return nil }
        return URL(string: "\(urlScheme)://settings/host/\(id.uuidString)")
    }

    /// `purrdr://settings/host/<id>` 的主機 id;格式不符是 `nil`。
    private static func settingsHostID(in url: URL) -> UUID? {
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 2, components[0] == "host" else { return nil }
        return UUID(uuidString: components[1])
    }

    /// app 註冊的 URL scheme(app 的 Info.plist `CFBundleURLTypes` 要一致)。
    public static var urlScheme: String { AppIdentity.current.urlScheme }
}

/// 頂層 tab(#376、#848、#1739):聊天、Bot、檔案、流量、設定。
public enum TopLevelTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case chats, bots, files, traffic, settings

    public var id: String { rawValue }

    /// 聊天列表的兩個 tab 是哪一份清單;其他 tab 是 `nil`。
    public var chatListKind: ChatListKind? {
        switch self {
        case .chats: .chats
        case .bots: .bots
        case .files, .traffic, .settings: nil
        }
    }

    /// `TabView` 的選取一律要是可見的 tab(iOS 27 SDK 起選到不可見的 tab 可能 crash,#519):不在可見清單時退回第一個可見的,都沒有就是聊天。
    public static func visibleSelection(_ tab: TopLevelTab, visible: [TopLevelTab]) -> TopLevelTab {
        visible.contains(tab) ? tab : (visible.first ?? .chats)
    }
}

/// 以 sheet 開啟的畫面(不是 tab)。
public enum TopLevelSheet: String, Identifiable, Sendable {
    /// 第一次開啟的歡迎頁(#34)。
    case welcome

    public var id: String { rawValue }
}

/// 新增聊天預先選好的主機與既有 Workspace(#537)。
public struct NewChatPreselection: Equatable, Sendable {
    public var host: HostSelection
    public var workspaceID: String

    public init(host: HostSelection, workspaceID: String) {
        self.host = host
        self.workspaceID = workspaceID
    }
}

/// 點新裝置核准通知的信號(#1016):哪一台、第幾次。
public struct DeviceApprovalReopen: Equatable, Sendable {
    public var host: HostSelection?
    public var count: Int
}

extension TopNavigationModel {
    public struct ADEPageRequest: Equatable, Sendable {
        public var host: HostSelection
        public var ade: String
    }
}
