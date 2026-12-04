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

    private let folders: any NewChatFolderBrowsing
    /// 正在讀或上次讀失敗的資料夾(重試讀它)。
    private var requested: String?
    /// 家目錄(從家目錄開始時第一次列出的資料夾):麵包屑以「~」代表。
    private var home: String?

    public init(folders: any NewChatFolderBrowsing, start: String?) {
        self.folders = folders
        startPath = start
        requested = start
    }

    private init(folders: any NewChatFolderBrowsing, start: String, home: String?) {
        self.folders = folders
        startPath = start
        requested = start
        self.home = home
    }

    /// 這個資料夾底下 `name` 的路徑(往下一層 push 用);名稱不合法時為 `nil`。
    public func childPath(_ name: String) -> String? { navigation.child(name) }

    /// 往下一層 push 的資料夾瀏覽:從 `path` 開始,家目錄沿用(麵包屑仍以「~」起頭)。
    public func child(at path: String) -> FolderPickerModel {
        FolderPickerModel(folders: folders, start: path, home: home)
    }

    /// 「使用這個資料夾」的值：目前列出的資料夾;還沒讀到或讀失敗時為 `nil`。
    public var chosenPath: String? {
        if case .loaded(let listing) = state { return listing.path }
        return nil
    }

    /// 在根目錄(`/`、`C:\`)或還沒讀到時不能往上。
    public var canGoUp: Bool { navigation.canGoUp }

    private var navigation: FolderNavigation { FolderNavigation(current: chosenPath) }

    /// 讀 `requested`(第一次或重試)。
    public func load() async {
        await list(requested)
    }

    public func open(_ name: String) async {
        guard let child = navigation.child(name) else { return }
        await list(child)
    }

    public func goUp() async {
        guard let parent = navigation.parent else { return }
        await list(parent)
    }

    /// 路徑麵包屑(比照檔案頁，實機回報 2026-11-20)。
    public var breadcrumbs: [FolderBreadcrumb] { FolderBreadcrumb.trail(to: chosenPath, home: home) }

    /// 點麵包屑的一段：打開那一層。
    public func go(to crumb: FolderBreadcrumb) async {
        guard crumb.path != chosenPath else { return }
        await list(crumb.path)
    }

    private func list(_ path: String?) async {
        requested = path
        state = .loading
        do {
            let listing = try await folders.list(path)
            if path == nil || path?.isEmpty == true, home == nil { home = listing.path }
            state = .loaded(listing)
        } catch {
            state = .failed(DisplayedError(Self.message(for: error), error: error))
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
            choice = .new
            permissionMode = .agentDefault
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
                startsShell = false
                agent = selected
            case .shell:
                guard !startsShell else { return }
                startsShell = true
                sessions = .idle
                choice = .new
                permissionMode = .agentDefault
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

    /// 清單的選擇(#309):只有一個勾號，第一列是全新的聊天，其餘是過去的 session。
    public enum Choice: Hashable, Sendable {
        case new
        case resume(String)
        /// 接續最近一次對話:列不出過去的對話時的退路(Antigravity)。
        case continueLast
    }

    /// 這個資料夾過去的 session 清單狀態。
    public enum SessionsState: Equatable {
        /// 還沒有資料夾、這個 agent 不能續接，或還沒讀。
        case idle
        case loading
        /// 新到舊;空陣列表示沒有過去的 session(清單只有「新的聊天」)。
        case loaded([ResumableSession])
        /// 主機服務版本不足:畫面附更新指令。
        case updateRequired(HostServiceUpdateCommands)
        case failed(DisplayedError)
    }

    public var choice: Choice = .new
    /// 這個 Agent 在這台主機能接續最近一次對話(`refreshSessions()` 判斷)。
    public private(set) var canContinueLast = false

    /// 放在哪裡(#537):新的 Workspace(預設)或既有的。
    public enum Placement: Hashable, Sendable {
        case newWorkspace
        case existing(String)
    }

    public var placement: Placement = .newWorkspace {
        didSet { if placement != oldValue { choice = .new } }
    }

    /// 這台主機目前開著的 Workspace(`loadWorkspaces()` 讀到的)。
    public private(set) var workspaces: [ExistingWorkspace] = []
    /// 這台主機能不能在既有 Workspace 新增 Tab(HTTPS 主機服務要 0.15.0 起才有 `tab.create`;`HostsModel.supportsNewChatInWorkspace` 判斷)。
    private let supportsExistingWorkspaces: Bool
    public private(set) var sessions: SessionsState = .idle

    private let launcher: NewChatLauncher
    private let folders: any NewChatFolderBrowsing
    /// 讀過的續接支援(整個表單只問一次)。
    private var resumeSupport: ResumeSupport?

    /// 新增聊天選單要列的 Agent:只有這台主機啟用的(#477,`HostAgentSettings`)。
    public let availableAgents: [AgentID]

    /// 這台主機的 Agent 整合(#828 動線 B):按開始時整合沒裝就先問,同意並裝好才啟動 Agent。
    public let integration: AgentIntegrationModel?
    /// 開始被整合擋住了(還在等同意、安裝失敗、使用者按了「之後再說」):畫面說明並提供「安裝」,裝好後自動接著開始。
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

    /// 有東西可選時畫面才出現「放在哪裡」的選擇。
    public var canChooseExistingWorkspace: Bool { supportsExistingWorkspaces && !workspaces.isEmpty }

    /// 讀這台主機的 Workspace 清單(畫面出現時)。讀不到就沒有選擇,維持新的 Workspace。
    public func loadWorkspaces() async {
        guard supportsExistingWorkspaces else { return }
        workspaces = (try? await launcher.existingWorkspaces()) ?? []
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
    public var isResuming: Bool {
        if startsShell { return false }
        return switch choice {
        case .new: false
        case .resume, .continueLast: true
        }
    }

    /// 只有 Claude Code 有權限模式。
    public var supportsPermissionMode: Bool { !startsShell && AgentCatalog.profile(for: agent).session.permissionModeFlag != nil }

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

    /// 續接時第一則訊息可以留空;全新的聊天一定要有。
    public var canStart: Bool {
        (startsShell || !availableAgents.isEmpty) && (selectedWorkspace != nil || !trimmedFolder.isEmpty) && (startsShell || isResuming || !trimmedMessage.isEmpty) && !isStarting && readOnlyReason == nil
    }

    /// 讀清單的條件變了(資料夾或 agent)就重讀;畫面以它當 `.task(id:)`。
    public var sessionsKey: String { "\(startsShell ? "shell" : agent.canonicalName)|\(trimmedFolder)" }

    /// 讀的途中資料夾、agent 或 Shell 選擇變了,結果就過期。
    private func isCurrent(folder: String, agent: AgentID) -> Bool {
        !startsShell && folder == trimmedFolder && agent == self.agent
    }

    /// 讀這個資料夾過去的 session(#309)。換了資料夾或 agent 時選擇回到「新的聊天」。
    public func refreshSessions() async {
        choice = .new
        canContinueLast = false
        guard !startsShell else {
            sessions = .idle
            return
        }
        let flagOnly = AgentCatalog.profile(for: agent).session
        guard agent.supportsResume || flagOnly.continueFlag != nil, !trimmedFolder.isEmpty else {
            sessions = .idle
            return
        }
        if !agent.supportsResume {
            await refreshFlagOnlyResume()
            return
        }
        let folder = trimmedFolder
        let agent = agent
        let support: ResumeSupport
        if let resumeSupport {
            support = resumeSupport
        } else {
            do {
                support = try await launcher.resumeSupport()
            } catch is CancellationError {
                return
            } catch {
                // 連不上不等於「需要主機服務」:說明原因、不記住,按「再試一次」或換資料夾時重讀。
                guard isCurrent(folder: folder, agent: agent) else { return }
                sessions = .failed(DisplayedError(Self.message(for: error), error: error))
                return
            }
            // 只記住不會變的結果(能續接);版本太舊時使用者更新後要能立刻再讀到。
            if support == .available { resumeSupport = support }
        }
        guard isCurrent(folder: folder, agent: agent) else { return }
        switch support {
        case .updateRequired(let installed):
            sessions = .updateRequired(HostServiceUpdates.commands(installed: installed ?? "0.0.0"))
        case .available:
            sessions = .loading
            do {
                let found = try await launcher.resumableSessions(folder: folder, agent: agent)
                // 讀的途中資料夾或 agent 又換了:丟掉這份舊結果。
                guard isCurrent(folder: folder, agent: agent) else { return }
                sessions = .loaded(found)
            } catch is CancellationError {
                return
            } catch {
                guard isCurrent(folder: folder, agent: agent) else { return }
                sessions = .failed(DisplayedError(Self.message(for: error), error: error))
            }
        }
    }

    /// 列不出過去對話的 Agent(Antigravity):只問主機收不收啟動參數;收就提供「接續最近一次」,不收附更新指令。
    private func refreshFlagOnlyResume() async {
        let agent = agent
        let folder = trimmedFolder
        do {
            let support = try await launcher.startArgumentsSupport()
            guard isCurrent(folder: folder, agent: agent) else { return }
            switch support {
            case .available:
                canContinueLast = true
                sessions = .loaded([])
            case .updateRequired(let installed):
                sessions = .updateRequired(HostServiceUpdates.commands(installed: installed ?? "0.0.0"))
            }
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(folder: folder, agent: agent) else { return }
            sessions = .failed(DisplayedError(Self.message(for: error), error: error))
        }
    }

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

    /// 資料夾瀏覽，從表單目前的資料夾開始(空白 = 家目錄)。
    public func makeFolderPicker() -> FolderPickerModel {
        FolderPickerModel(folders: folders, start: trimmedFolder.isEmpty ? nil : trimmedFolder)
    }

    /// 資料夾瀏覽按了「使用這個資料夾」。
    public func choose(_ path: String) {
        folder = path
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
        var resumeSession: String?
        var continuesLast = false
        switch choice {
        case .new: break
        case .resume(let id): resumeSession = id
        case .continueLast: continuesLast = true
        }
        let request = NewChatRequest(
            folder: trimmedFolder, label: selectedWorkspace == nil ? Self.optional(workspaceName) : nil, tabLabel: Self.optional(tabName), agent: agent,
            permissionMode: supportsPermissionMode ? permissionMode : .agentDefault,
            message: startsShell ? "" : trimmedMessage, resumeSession: resumeSession, continuesLastSession: continuesLast,
            target: selectedWorkspace.map { .existingWorkspace(id: $0.id) } ?? .newWorkspace, launchesShell: startsShell)
        isStarting = true
        failure = nil
        unsentMessage = nil
        defer { isStarting = false }
        do {
            let started = try await launcher.start(request)
            // 續接時訊息可以留空:沒有訊息就沒有「沒送出的訊息」。
            if !startsShell, !started.sentMessage, !trimmedMessage.isEmpty { unsentMessage = trimmedMessage }
            return started.workspace
        } catch {
            failure = DisplayedError(Self.message(for: error), error: error)
            return nil
        }
    }

    /// 啟動前的 Agent 整合(#828):沒裝就先問、裝好才往下;預設先擋住(不先啟動)。
    /// 讀不到整合狀態(主機服務太舊、連不上)或這種 Agent 沒有整合、這支裝置不能寫主機時不擋。
    private func integrationIsReady() async -> Bool {
        guard let integration, AgentIntegrationCatalog.isInstallable(agent), integration.canInstall else {
            integrationBlocked = false
            return true
        }
        await integration.refreshIfNeeded()
        if integration.needsInstall(agent) {
            // 同意過就直接安裝;還沒同意只先打開同意畫面,什麼都不寫。
            await integration.requestInstall(agent)
        }
        if integration.needsInstall(agent) || integration.pendingConsent != nil || integration.status(for: agent) == .installing {
            integrationBlocked = true
            return false
        }
        integrationBlocked = false
        return true
    }

    /// 開始被整合擋住時的「安裝」:再問一次(同意畫面或直接安裝)。裝好後畫面接著呼叫 `start`。
    public func installIntegration() async {
        await integration?.requestInstall(agent)
    }

    /// 要不要顯示整合說明卡:開始被擋住、而且目前選的 Agent 仍需要處理(換了 Agent 或已裝好就收起來)。
    public var showsIntegrationNotice: Bool {
        guard integrationBlocked, let integration else { return false }
        return integration.needsInstall(agent) || integration.status(for: agent) == .installing
    }

    /// 這個 Agent 的整合狀態(沒有接整合時為 `nil`)。
    public var integrationStatus: AgentIntegrationStatus? { integration?.status(for: agent) }

    /// 放棄新增聊天(取消或關掉畫面):主機上建了一半、agent 沒啟動的 Workspace 或 Tab 關掉，不留只有 shell 的 Tab。
    public func discardUnstarted() async {
        await launcher.discardUnstarted()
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
        case HerdrError.herdr(_, let message):
            message
        case HerdrError.noResponse, HerdrError.malformedResponse, HerdrError.deadlineExceeded:
            String(localized: "Couldn’t reach your agents on this host. Make sure herdr is running there.")
        default:
            HostErrorText.message(for: error)
        }
    }
}
