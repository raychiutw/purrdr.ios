import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH

/// 新增對話的資料夾瀏覽(行為規格 F3.3):在主機上一層層挑資料夾。
///
/// 讀取錯誤與空資料夾是不同狀態(舊版把每個失敗都顯示成「沒有子資料夾」):錯誤有說明與重試，空資料夾是正常的清單。
@MainActor
@Observable
public final class FolderPickerModel {
    public enum State: Equatable {
        case loading
        case loaded(NewChatFolderListing)
        case failed(DisplayedError)
    }

    public private(set) var state: State = .loading
    /// 一開始要列的資料夾(`nil` = 家目錄)。
    public let startPath: String?

    /// 正在讀別的資料夾:`state` 留著目前的內容,結果到了才換。
    public var isLoading: Bool { reading.isLoading }

    private let folders: any NewChatFolderBrowsing
    private let reading = FolderReading()
    /// 目前這一頁的資料夾:列出來的,或打不開的那個(重試讀它)。
    private var location: String?
    /// 家目錄(從家目錄開始時第一次列出的資料夾):麵包屑以「~」代表。
    private var home: String?

    /// 在主機上新增資料夾(只有其他來源的「加入其他資料夾…」給,#1712);`nil` 不提供。
    private let makeFolder: (@Sendable (String) async throws -> Void)?
    /// 新增資料夾失敗的原因。
    public private(set) var createFailure: DisplayedError?

    public var canCreateFolders: Bool { makeFolder != nil }

    public init(
        folders: any NewChatFolderBrowsing, start: String?, makeFolder: (@Sendable (String) async throws -> Void)? = nil
    ) {
        self.makeFolder = makeFolder
        self.folders = folders
        startPath = start
        location = start
    }

    /// 「使用這個資料夾」的值：目前列出的資料夾;還沒讀到或讀失敗時為 `nil`。
    public var chosenPath: String? {
        if case .loaded(let listing) = state { return listing.path }
        return nil
    }

    /// ✓ 可以選的資料夾:正在換到別的資料夾時沒有,讀完才有(選的一定是畫面上的那個)。
    public var confirmablePath: String? { isLoading ? nil : chosenPath }

    /// 在根目錄(`/`、`C:\`)或還沒讀到時不能往上;打不開的資料夾可以往上離開。
    public var canGoUp: Bool { navigation.canGoUp }

    private var navigation: FolderNavigation { FolderNavigation(current: shownPath) }

    /// 路徑列顯示的資料夾:第一次還在讀時沒有;主機的絕對路徑才能切段(`~/…` 要主機解析過)。
    private var shownPath: String? {
        if case .loading = state { return nil }
        return location.flatMap { HostPathSyntax.isAbsolute($0) ? $0 : nil }
    }

    /// 讀目前這一頁(第一次或重試)。
    public func load() async {
        await list(location)
    }

    public func open(_ name: String) async {
        guard let child = navigation.child(name) else { return }
        await list(child)
    }

    public func goUp() async {
        guard let parent = navigation.parent else { return }
        await list(parent)
    }

    /// 能新增這個名稱的資料夾:單一名稱、目前的資料夾已列出而且沒有同名的。
    public func canCreateFolder(named name: String) -> Bool {
        guard canCreateFolders, !isLoading, case .loaded(let listing) = state else { return false }
        return HostFileName.problem(with: name) == nil && !listing.folders.contains(HostFileName.cleaned(name))
    }

    /// 在目前的資料夾新增,成功後打開它。回傳有沒有成功。
    public func createFolder(named name: String) async -> Bool {
        guard canCreateFolder(named: name), let makeFolder, let child = navigation.child(HostFileName.cleaned(name)) else { return false }
        createFailure = nil
        do {
            try await makeFolder(child)
        } catch {
            createFailure = DisplayedError(FolderBrowserModel.message(for: error), error: error)
            return false
        }
        await list(child)
        return true
    }

    /// 路徑麵包屑(比照檔案頁，實機回報 2026-11-20)。
    public var breadcrumbs: [FolderBreadcrumb] { FolderBreadcrumb.trail(to: shownPath, home: home) }

    /// 標題:目前資料夾的名稱(根目錄是路徑本身);還沒讀到時是 `nil`。
    public var title: String? {
        shownPath.map { HostPathSyntax.isRoot($0) ? $0 : (HostPathSyntax.lastComponent($0).map(String.init) ?? $0) }
    }

    /// 點麵包屑的一段：打開那一層。
    public func go(to crumb: FolderBreadcrumb) async {
        guard crumb.path != chosenPath else { return }
        await list(crumb.path)
    }

    private func list(_ path: String?) async {
        let folders = folders
        await reading.read { try await folders.list(path) } apply: { [self] result in
            switch result {
            case .success(let listing):
                if path == nil || path?.isEmpty == true, home == nil { home = listing.path }
                location = listing.path
                state = .loaded(listing)
            case .failure(let error):
                location = path
                state = .failed(DisplayedError(Self.message(for: error), error: error))
            }
        }
    }

    package static func message(for error: any Error) -> String {
        switch error {
        case NewChatFolderError.notFound:
            String(localized: "This folder isn’t on the host, or you can’t open it.")
        case NewChatFolderError.unexpectedResponse:
            String(localized: "The host didn’t answer with a list of folders.")
        case NewChatFolderError.failed, DirectoryListError.unreadable:
            String(localized: "Couldn’t read this folder on the host.")
        case DirectoryListError.notFound:
            String(localized: "This folder isn’t on the host, or you can’t open it.")
        case DirectoryListError.notAllowed:
            String(localized: "Purrdr can’t open this folder on the host. Choose another one.")
        case NewChatFolderError.homeUnavailable:
            String(localized: "Couldn’t find the home folder on the host. Type the folder’s location instead.")
        default:
            HostErrorText.message(for: error)
        }
    }
}

/// 新增對話的表單(#272,原型 purrdr-screens 定案版):主機(畫面的標題列)、agent、資料夾、第一則訊息。
///
/// 名稱由 herdr 用資料夾名;權限模式沿用 agent 自己的設定，不預設成完全不詢問(`bypassPermissions`)。
@MainActor
@Observable
public final class NewChatModel {
    /// 主機上的資料夾(可以打 `~/…`,或從資料夾瀏覽挑)。
    public var folder = ""
    /// 選填:workspace 與第一個 tab 的名稱(#532);留空沿用資料夾名與預設。
    public var workspaceName = ""
    public var tabName = ""
    public var agent: AgentID = .claude {
        didSet {
            guard agent != oldValue else { return }
            permissionMode = .agentDefault
            resetLaunchChoices()
        }
    }

    /// 第一步:開新的聊天,或續接舊的 session(spec #1555)。
    public enum Mode: Hashable, Sendable {
        case newChat
        case oldSession
    }

    public var mode: Mode = .newChat {
        didSet {
            guard mode != oldValue else { return }
            failure = nil
            if mode == .oldSession { startsShell = false }
            resetLaunchChoices()
        }
    }
    /// 「要開什麼」:某個 Agent 或 Shell(#845)。
    public enum Selection: Hashable, Sendable {
        case agent(AgentID)
        case shell
    }

    /// 選的是 Shell:不啟動 Agent,不受主機的 Agent 開關影響。
    public private(set) var startsShell = false

    public var selection: Selection {
        get { startsShell ? .shell : .agent(agent) }
        set {
            switch newValue {
            case .agent(let selected):
                let wasShell = startsShell
                startsShell = false
                agent = selected
                if wasShell { resetLaunchChoices() }
            case .shell:
                guard !startsShell else { return }
                mode = .newChat
                startsShell = true
                permissionMode = .agentDefault
                resetLaunchChoices()
            }
        }
    }

    /// Claude Code 的權限模式(只有 Claude 看得到這個選擇);預設沿用主機上的設定。
    public var permissionMode: ClaudePermissionMode = .agentDefault
    /// agent 就緒後送出的第一則訊息。
    public var message = ""
    /// agent 停在啟動問題時沒送出的第一則訊息(開聊天時放進輸入框)。
    public private(set) var unsentMessage: String?
    public private(set) var isStarting = false
    /// 開始失敗的原因(顯示在表單裡)。
    public private(set) var failure: DisplayedError?
    /// `failure` 的說明文字。
    public var error: String? { failure?.text }
    /// 唯讀裝置不能新增聊天的說明(`loadAccess()` 讀到唯讀時才有)。
    public private(set) var readOnlyReason: String?

    /// 舊的 session 清單的狀態(整台主機,不依資料夾)。
    public enum OldSessionsState: Equatable {
        case idle
        case loading
        /// 新到舊;空陣列表示主機上沒有可續接的 session。
        case loaded([ResumableSession])
        /// 主機服務沒宣告 `sessions_list_all`:畫面附更新指令,不退回逐資料夾查。
        case updateRequired(HostServiceUpdateCommands)
        case failed(DisplayedError)
    }

    public private(set) var oldSessions: OldSessionsState = .idle
    /// herdr 暫時讀不到開著的 session:清單裡可能含有正在跑的。
    public private(set) var mayListRunningSessions = false
    /// 舊的 session 路上選的那一個。
    public var selectedSessionID: String? {
        didSet { if selectedSessionID != oldValue { resetLaunchChoices() } }
    }

    /// 放在哪裡(#537):新的 Workspace(預設)或既有的。
    public enum Placement: Hashable, Sendable {
        case newWorkspace
        case existing(String)
    }

    public var placement: Placement = .newWorkspace

    /// 這台主機目前開著的 Workspace(`loadWorkspaces()` 讀到的)。
    public private(set) var workspaces: [ExistingWorkspace] = []
    /// 這台主機能不能在既有 Workspace 新增 Tab(HTTPS 主機服務要 0.15.0 起才有 `tab.create`;`HostsModel.supportsNewChatInWorkspace` 判斷)。
    private let supportsExistingWorkspaces: Bool
    private var workspacesLoaded = false

    private let launcher: NewChatLauncher
    private let folders: any NewChatFolderBrowsing
    /// 讀過的啟動選項(依 Agent 種類;只記有答案的,讀不到不記)。
    private var launchOptionsCache: [AgentID: AgentLaunchOptions] = [:]

    /// 新增聊天選單要列的 Agent:只有這台主機啟用的(#477,`HostAgentSettings`)。
    public let availableAgents: [AgentID]

    /// 這台主機的 Agent 整合(#828 動線 B):按開始時整合沒裝就先問,同意並裝好才啟動 Agent。
    public let integration: AgentIntegrationModel?
    /// 開始被整合擋住了(安裝失敗):畫面說明並提供「安裝」,裝好後自動接著開始。
    public private(set) var integrationBlocked = false

    public init(
        launcher: NewChatLauncher, folders: any NewChatFolderBrowsing,
        agents: [AgentID] = HostAgentSettings.newChatAgents(enabled: HostAgentSettings.previouslyShownUsage),
        supportsExistingWorkspaces: Bool = true, integration: AgentIntegrationModel? = nil
    ) {
        self.integration = integration
        self.supportsExistingWorkspaces = supportsExistingWorkspaces
        self.launcher = launcher
        self.folders = folders
        canBrowseFolders = folders.canBrowse
        availableAgents = agents
        agent = agents.first ?? .claude
    }

    /// 有沒有使用者打了、還沒送出的輸入(資料夾、名稱、第一則訊息):離開新增聊天前要先確認。只有空白不算。
    public var hasUnsentInput: Bool {
        [folder, workspaceName, tabName, message].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var draft: NewItemDraft {
        NewItemDraft(message: message)
    }

    func apply(_ draft: NewItemDraft) {
        message = draft.message ?? message
    }

    private var trimmedFolder: String {
        // 既有 Workspace:沿用它的工作目錄(續接過去的聊天要用它)。
        if let selectedWorkspace { return selectedWorkspace.folder ?? "" }
        return folder.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 選了的既有 Workspace;`placement` 是新的 Workspace 時為 `nil`。
    public var selectedWorkspace: ExistingWorkspace? {
        guard case .existing(let id) = placement else { return nil }
        return workspaces.first { $0.id == id }
    }

    /// 選過「其他資料夾」(資料夾瀏覽選定、或手動輸入)而且目前選的是新的 Workspace。
    public var hasChosenOtherFolder: Bool {
        placement == .newWorkspace && !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 有東西可選時畫面才出現「放在哪裡」的選擇。
    public var canChooseExistingWorkspace: Bool { supportsExistingWorkspaces && !workspaces.isEmpty }

    /// 讀這台主機的 Workspace 清單(畫面出現時)。讀不到就沒有選擇,維持新的 Workspace。
    public func loadWorkspaces() async {
        guard supportsExistingWorkspaces else { return }
        workspaces = (try? await launcher.existingWorkspaces()) ?? []
        workspacesLoaded = true
        if let id = preselectedWorkspaceID {
            preselectedWorkspaceID = nil
            selectWorkspace(id)
        }
        // 選的那個已經不在了:回到新的 Workspace。
        if case .existing(let id) = placement, !workspaces.contains(where: { $0.id == id }) { placement = .newWorkspace }
    }

    /// 預選既有 Workspace(Spaces 的「在此新增聊天」);不在清單裡就維持新的 Workspace。
    public func selectWorkspace(_ id: String) {
        guard workspaces.contains(where: { $0.id == id }) else { return }
        placement = .existing(id)
        failure = nil
    }

    /// 開啟前就指定要放在哪個既有 Workspace(清單還沒讀到時先記著,`loadWorkspaces()` 後套用)。
    public func preselectWorkspace(_ id: String) { preselectedWorkspaceID = id }
    private var preselectedWorkspaceID: String?

    private var trimmedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 選了續接(挑過去的對話,或接續最近一次)。
    public var isResuming: Bool { mode == .oldSession }

    /// 舊的 session 路上選中的 session(清單載入後才有)。
    public var selectedSession: ResumableSession? {
        guard mode == .oldSession, case .loaded(let sessions) = oldSessions else { return nil }
        return sessions.first { $0.id == selectedSessionID }
    }

    /// 實際要開的 Agent:舊的 session 是那個 session 的 Agent,新的聊天是選的 Agent。
    public var effectiveAgent: AgentID {
        if mode == .oldSession, let kind = selectedSession?.agentKind { return AgentID(herdrName: kind) }
        return agent
    }

    /// 只有 Claude Code 有權限模式。
    public var supportsPermissionMode: Bool {
        if mode == .oldSession, selectedSession == nil { return false }
        return !startsShell && AgentCatalog.profile(for: effectiveAgent).session.permissionModeFlag != nil
    }

    /// 目前的權限模式開始前要不要先確認;每次都問,不記住。
    public var permissionConfirmation: ClaudePermissionMode.Confirmation? { supportsPermissionMode ? permissionMode.confirmation : nil }

    /// 確認視窗的文字:略過權限說 Agent 不會再詢問,自動模式另外說明。
    public var permissionConfirmationMessage: String? {
        switch permissionConfirmation {
        case .neverAsks:
            String(localized: "The agent won’t ask before it edits files or runs commands. Only use this in a folder you trust.")
        case .classifierDecides:
            String(localized: "Auto mode lets Claude decide when to ask you. It may still run some commands without asking.")
        case nil:
            nil
        }
    }

    /// 選好的主機現在能用(新增頁依 `NewItemHostList` 給)。
    var hostAllowsSubmit = true

    /// 有地方可以開就能開始;第一則訊息都可以留空(進到聊天再打)。
    public var canStart: Bool {
        guard hostAllowsSubmit, !isStarting, readOnlyReason == nil else { return false }
        if mode == .oldSession { return selectedSession != nil }
        return (startsShell || !availableAgents.isEmpty) && (selectedWorkspace != nil || !trimmedFolder.isEmpty)
    }

    /// 讀整台主機最近、沒開著的 session(切到「舊的 session」時)。
    public func loadOldSessions() async {
        oldSessions = .loading
        do {
            switch try await launcher.allSessions() {
            case .updateRequired(let installed):
                oldSessions = .updateRequired(HostServiceUpdates.commands(installed: installed ?? "0.0.0"))
            case .loaded(let listing):
                // 只留能續接的 Agent、而且知道工作資料夾的(主機也不列讀不到資料夾的)。
                // 也只列這台主機啟用的 Agent(同新的聊天的 Agent 選單,`availableAgents`)。
                let resumable = listing.sessions.filter { session in
                    guard session.cwd?.isEmpty == false, let kind = session.agentKind else { return false }
                    let agent = AgentID(herdrName: kind)
                    return agent.supportsResume && availableAgents.contains(agent)
                }
                mayListRunningSessions = listing.runningUnknown
                oldSessions = .loaded(resumable)
                if let selectedSessionID, !resumable.contains(where: { $0.id == selectedSessionID }) { self.selectedSessionID = nil }
            }
        } catch is CancellationError {
            return
        } catch {
            oldSessions = .failed(DisplayedError(Self.message(for: error), error: error))
        }
    }

    // MARK: 模型與推理強度(選填,清單與預設只來自主機)

    /// 選的模型(`agent.launch_options` 的 `models[].value`);`nil` = 不指定。
    public var selectedModel: String? {
        didSet {
            guard selectedModel != oldValue else { return }
            // 推理強度只能是目前模型清單裡有的。
            if let selectedEffort, !effortChoices.contains(where: { $0.value == selectedEffort }) { self.selectedEffort = nil }
        }
    }
    /// 選的推理強度;`nil` = 不指定。
    public var selectedEffort: String?

    private func resetLaunchChoices() {
        selectedModel = nil
        selectedEffort = nil
    }

    /// 讀啟動選項的條件變了(Agent、Shell、舊的 session)就重讀;畫面以它當 `.task(id:)`。
    public var launchOptionsKey: LaunchOptionsKey {
        if startsShell { return .shell }
        if mode == .oldSession { return .oldSession(agent: selectedSession?.agentKind.map { AgentID(herdrName: $0) }) }
        return .newChat(agent: agent)
    }

    /// 要不要重讀啟動選項的依據(型別化,不拼字串)。
    public enum LaunchOptionsKey: Hashable, Sendable {
        case shell
        case newChat(agent: AgentID)
        case oldSession(agent: AgentID?)
    }

    /// 讀目前 Agent 的啟動選項(沒有 Agent 可問、Shell、還沒選 session 時不讀)。
    public func loadLaunchOptions() async {
        guard !startsShell, !(mode == .oldSession && selectedSession == nil) else { return }
        let agent = effectiveAgent
        guard launchOptionsCache[agent] == nil else { return }
        // `load()` 與畫面的重讀同時問同一個 Agent 時只送一次。
        await launchRequests.run(agent) {
            guard let options = await self.launcher.launchOptions(for: agent) else { return }
            self.launchOptionsCache[agent] = options
        }
    }

    @ObservationIgnored private let launchRequests = SharedRequests<AgentID>()

    private var currentLaunchOptions: AgentLaunchOptions? {
        guard !startsShell, !(mode == .oldSession && selectedSession == nil) else { return nil }
        guard let options = launchOptionsCache[effectiveAgent], options.isSupported, !options.models.isEmpty else { return nil }
        return options
    }

    package var launchChoices: LaunchChoices {
        let options = currentLaunchOptions
        return LaunchChoices(
            options: options, model: selectedModel,
            allowsModel: mode == .newChat || options?.resumeAllowsModel == true,
            allowsEffort: mode == .newChat || options?.resumeAllowsEffort == true)
    }

    public var showsModelRow: Bool { launchChoices.showsModelRow }
    public var modelChoices: [AgentLaunchOptions.Model] { launchChoices.modelChoices }
    public var defaultModelDisplay: String? { launchChoices.defaultModelDisplay }
    public var effortChoices: [AgentLaunchOptions.Effort] { launchChoices.effortChoices }
    public var showsEffortRow: Bool { launchChoices.showsEffortRow }
    public var defaultEffortDisplay: String? { launchChoices.defaultEffortDisplay }
    public var effortMayBeIgnored: Bool { launchChoices.effortMayBeIgnored }

    /// 能不能在主機上瀏覽資料夾:SSH 一開始就可以;HTTPS 要主機服務 0.12.0 以上,`loadAccess()` 查過才開(之前與不夠新時要輸入完整路徑)。
    public private(set) var canBrowseFolders: Bool
    /// HTTPS 主機的主機服務太舊、不能瀏覽資料夾:畫面說明要更新主機服務(#731)。
    public private(set) var folderBrowsingNeedsUpdate = false

    /// 讀這支裝置是否唯讀(HTTPS 主機握手時回報)。
    public func loadAccess() async {
        readOnlyReason = await launcher.isReadOnlyDevice() ? HostErrorText.message(for: HostServiceError.readOnlyDevice) : nil
        switch await folders.browsingAvailability() {
        case .available:
            canBrowseFolders = true
            folderBrowsingNeedsUpdate = false
        case .hostServiceUpdateRequired:
            canBrowseFolders = false
            folderBrowsingNeedsUpdate = true
        case .unknown:
            canBrowseFolders = false
        }
    }

    /// 清單與選項讀到過了(#1749);讀完之前整張表單是骨架。
    public private(set) var hasLoaded = false
    private(set) var hasAttemptedLoad = false
    public var isLoading: Bool { loadsInFlight > 0 }
    private var loadsInFlight = 0

    /// 畫面要的一次讀完;主機不能用時讀到的不算數,恢復後再讀。
    public func load() async {
        hasAttemptedLoad = true
        loadsInFlight += 1
        defer { loadsInFlight -= 1 }
        async let access: Void = loadAccess()
        async let open: Void = loadWorkspaces()
        async let options: Void = loadLaunchOptions()
        _ = await (access, open, options)
        if hostAllowsSubmit, !Task.isCancelled { hasLoaded = true }
    }

    /// 資料夾瀏覽，從表單目前的資料夾開始(空白 = 家目錄)。
    public func makeFolderPicker() -> FolderPickerModel {
        FolderPickerModel(folders: folders, start: trimmedFolder.isEmpty ? nil : trimmedFolder)
    }

    /// 資料夾瀏覽按了「使用這個資料夾」。
    public func choose(_ path: String) {
        folder = path
        placement = .newWorkspace
        failure = nil
    }

    /// 開始。成功回傳新 workspace(聊天開在它的 root pane);失敗時原因放在 `error`。
    /// 權限模式要確認時,畫面先問過使用者再以 `confirmedPermission: true` 呼叫;沒確認就不開始。
    public func start(confirmedPermission: Bool = false) async -> CreatedWorkspace? {
        guard canStart else { return nil }
        guard permissionConfirmation == nil || confirmedPermission else { return nil }
        if !startsShell {
            guard await integrationIsReady() else { return nil }
        }
        let request: NewChatRequest
        if mode == .oldSession {
            guard let session = selectedSession, let cwd = session.cwd else { return nil }
            // 續接位置自動決定:資料夾有開著的 Workspace 就在裡面新增 Tab,否則開新的 Workspace。
            if !workspacesLoaded { await loadWorkspaces() }
            let open = supportsExistingWorkspaces ? workspaces.first { Self.sameFolder($0.folder, cwd) } : nil
            request = NewChatRequest(
                folder: cwd, agent: effectiveAgent, permissionMode: supportsPermissionMode ? permissionMode : .agentDefault,
                message: trimmedMessage, resumeSession: session.id, model: showsModelRow ? selectedModel : nil,
                effort: showsEffortRow ? selectedEffort : nil, target: open.map { .existingWorkspace(id: $0.id) } ?? .newWorkspace)
        } else {
            request = NewChatRequest(
                folder: trimmedFolder, label: selectedWorkspace == nil ? Self.optional(workspaceName) : nil, tabLabel: Self.optional(tabName), agent: agent,
                permissionMode: supportsPermissionMode ? permissionMode : .agentDefault,
                message: startsShell ? "" : trimmedMessage, model: showsModelRow ? selectedModel : nil, effort: showsEffortRow ? selectedEffort : nil,
                target: selectedWorkspace.map { .existingWorkspace(id: $0.id) } ?? .newWorkspace, launchesShell: startsShell)
        }
        isStarting = true
        failure = nil
        unsentMessage = nil
        defer { isStarting = false }
        do {
            let started = try await launcher.start(request)
            // 訊息可以留空:沒有訊息就沒有「沒送出的訊息」。
            if !startsShell, !started.sentMessage, !trimmedMessage.isEmpty { unsentMessage = trimmedMessage }
            return started.workspace
        } catch {
            failure = DisplayedError(Self.message(for: error), error: error)
            return nil
        }
    }

    /// 啟動前的 Agent 設定(#828、#1487):沒設定好就直接送啟用(沒有同意畫面)、好了才往下;預設先擋住(不先啟動)。
    /// 讀不到整合狀態(主機服務太舊、連不上)或這種 Agent 沒有整合、這支裝置不能寫主機時不擋。
    private func integrationIsReady() async -> Bool {
        guard let integration, AgentIntegrationCatalog.isInstallable(effectiveAgent), integration.canInstall else {
            integrationBlocked = false
            return true
        }
        await integration.refreshIfNeeded()
        let agent = effectiveAgent
        if integration.needsInstall(agent) {
            await integration.enable(agent)
        }
        if integration.needsInstall(agent) || integration.status(for: agent) == .installing {
            integrationBlocked = true
            return false
        }
        integrationBlocked = false
        return true
    }

    /// 開始被整合擋住時的「再試一次」:再送一次啟用。好了之後畫面接著呼叫 `start`。
    public func installIntegration() async {
        await integration?.enable(effectiveAgent)
    }

    /// 要不要顯示整合說明卡:開始被擋住、而且目前選的 Agent 仍需要處理(換了 Agent 或已裝好就收起來)。
    public var showsIntegrationNotice: Bool {
        guard integrationBlocked, let integration else { return false }
        return integration.needsInstall(effectiveAgent) || integration.status(for: effectiveAgent) == .installing
    }

    /// 這個 Agent 的整合狀態(沒有接整合時為 `nil`)。
    public var integrationStatus: AgentIntegrationStatus? { integration?.status(for: effectiveAgent) }

    /// 放棄新增聊天(取消或關掉畫面):主機上建了一半、agent 沒啟動的 Workspace 或 Tab 關掉，不留只有 shell 的 Tab。
    public func discardUnstarted() async {
        await launcher.discardUnstarted()
    }

    /// 兩個資料夾路徑是同一個(主機路徑規則,見 `HostPathSyntax.isSameFolder`);任一邊不知道就不算。
    private static func sameFolder(_ lhs: String?, _ rhs: String) -> Bool {
        guard let lhs else { return false }
        return HostPathSyntax.isSameFolder(lhs, rhs)
    }

    private static func optional(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 啟動失敗時附上的畫面行數：錯誤訊息通常在最後幾行，表單放不下整個畫面。
    private static let exitedScreenLines = 6

    private static func lastLines(of screen: String) -> String {
        screen.split(separator: "\n", omittingEmptySubsequences: false).suffix(exitedScreenLines).joined(separator: "\n")
    }

    package static func message(for error: any Error) -> String {
        switch error {
        case NewChatFolderError.notFound, HerdrError.herdr(code: "folder_not_found", _):
            String(localized: "There’s no such folder on the host. Check the location, or choose a folder on the host.")
        case NewChatFolderError.absolutePathRequired:
            String(localized: "Type the folder’s location on the host, like /Users/you/project. This host can’t show a folder list.")
        case DirectoryListError.notFound:
            String(localized: "There’s no such folder on the host. Check the location, or choose a folder on the host.")
        case NewChatFolderError.unexpectedResponse, NewChatFolderError.failed, NewChatFolderError.homeUnavailable,
            DirectoryListError.notAllowed, DirectoryListError.unreadable:
            FolderPickerModel.message(for: error)
        case TranscriptReadError.absent:
            String(localized: "That chat’s record is no longer on the host, so it can’t be resumed. Pick another chat, or start a new one.")
        case HerdrError.herdr(code: "workspace_not_found", _):
            String(localized: "That Workspace was closed on the host. Choose another one, or start a new Workspace.")
        case NewChatLaunchError.agentExited(let screen) where screen.isEmpty:
            String(localized: "The agent quit before it was ready. Try again, or check the host’s terminal.")
        case NewChatLaunchError.agentExited(let screen):
            String(localized: "The agent quit before it was ready. Try again, or check the host’s terminal. It shows:\n\(Self.lastLines(of: screen))")
        case HerdrError.herdr(code: "demo_unsupported", _):
            String(localized: "The Demo host can’t start new chats. Add your own host to try this.")
        case HerdrError.herdr(code: "agent_name_taken", _):
            String(localized: "Another agent on the host is using the same name. Try again.")
        case HerdrError.herdr(_, let message):
            String(localized: "Couldn’t start this on the host. It says:\n\(message)")
        case HerdrError.noResponse, HerdrError.malformedResponse, HerdrError.deadlineExceeded:
            String(localized: "Couldn’t reach your agents on this host. Make sure herdr is running there.")
        default:
            HostErrorText.message(for: error)
        }
    }
}
