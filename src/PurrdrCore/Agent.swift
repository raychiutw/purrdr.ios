import Foundation
import PurrdrNotificationContent

/// Bot 分頁的對話種類。
public enum BotChatKind: Hashable, Sendable {
    case bot
    case botGroup
}

/// 在某個 Pane 裡被 herdr 偵測到的 coding agent 程序(GLOSSARY「Agent」)。
public struct Agent: Sendable, Equatable, Identifiable {
    /// Pane id(例如 `w1:pA`)。同一台主機內唯一。
    public var paneID: String
    /// 所在的 Workspace;`nil` 是沒有 Workspace 也沒有 Tab(其他來源的對話,自成一列)。分組與找兄弟用 `placement`。
    public var workspaceID: String?
    /// agent 種類(`claude`、`codex`…),herdr 回報的原文。
    public var kind: String
    public var status: AgentStatus
    /// `herdr agent rename` 設的名稱。
    public var name: String?
    /// 終端機標題(已去掉狀態符號,`terminal_title_stripped`)。
    public var terminalTitle: String?
    /// `title` 是不是沒有使用者取的名字(主機判斷,`title_is_default`;舊版主機沒帶是 `nil`,app 不比對標題字串)。
    public var titleIsDefault: Bool?
    /// 使用者取的 session 標題(主機的 `session_title`,`titleIsDefault` 為 false 才有)。
    public var userTitle: String?
    /// pane 上有選單在等按鍵，但 herdr 回報的狀態仍是 `idle`(行為規格 §3.5)。herdr 0.9.5 不會送這個欄位。
    public var inputPending: Bool
    /// 所在 Workspace 的名稱。
    public var workspaceLabel: String?
    /// 工作目錄。
    public var cwd: String?
    /// herdr integration 回報的 session 參照(snapshot 的 `agent_session`)。聊天的身分是它，不是 pane(行為規格 F5.1)。
    public var session: AgentSessionReference?
    /// 所在的 Tab。
    public var tabID: String?
    /// 主機給的不透明對話參照(其他 Agent 來源,`agents.list` 的 `conversation`);herdr 的 Agent 沒有。見 `ConversationLocation`。
    public var conversationReference: String?
    /// 不經 herdr 的對話來源;herdr 的 Agent 沒有(能做什麼照舊判斷)。
    public var source: ConversationSource?
    /// 主機回報的對話種類(`agents.list` 的 `chat_kind`);沒帶或不認得是 `nil`,一般聊天。app 不用名稱、標題或群組名推測。
    public var botKind: BotChatKind?

    /// 與誰算同一個 Workspace。沒有 Workspace 的自己一個,不和其他沒有 Workspace 的算兄弟。
    public var placement: AgentPlacement {
        workspaceID.map(AgentPlacement.workspace) ?? .tabless(paneID: paneID)
    }

    /// session 的值：本機的釘選、靜音以它為 key。沒有 session 時為 `nil`。
    public var sessionID: String? { session?.value }

    public var id: String { paneID }

    public init(
        paneID: String, workspaceID: String?, kind: String, status: AgentStatus,
        name: String? = nil, terminalTitle: String? = nil, titleIsDefault: Bool? = nil, userTitle: String? = nil, inputPending: Bool = false,
        workspaceLabel: String? = nil, cwd: String? = nil, session: AgentSessionReference? = nil, tabID: String? = nil,
        conversationReference: String? = nil, source: ConversationSource? = nil, botKind: BotChatKind? = nil
    ) {
        self.botKind = botKind
        self.paneID = paneID
        self.workspaceID = workspaceID
        self.kind = kind
        self.status = status
        self.name = name
        self.terminalTitle = terminalTitle
        self.titleIsDefault = titleIsDefault
        self.userTitle = userTitle
        self.inputPending = inputPending
        self.workspaceLabel = workspaceLabel
        self.cwd = cwd
        self.session = session
        self.tabID = tabID
        self.conversationReference = conversationReference
        self.source = source
    }
}

/// 主機回報的對話來源(不經 herdr)。app 不認識各來源怎麼運作:`name` 只用來顯示,能做什麼只看 `capabilities`。
public struct ConversationSource: Sendable, Equatable, Hashable, Codable {
    /// 主機給的識別碼:只用來對上快照裡的來源狀態,不依它分支。
    public var id: String
    public var name: String
    /// 現在做得到什麼(來源不能用時是空的)。
    public var capabilities: Set<ConversationCapability>
    /// 這段對話所屬群組的名稱。能不能在群組發言只看 `capabilities` 的 `postToGroup`。
    public var groupName: String?

    public init(id: String, name: String, capabilities: Set<ConversationCapability>, groupName: String? = nil) {
        self.id = id
        self.name = name
        self.capabilities = capabilities
        self.groupName = groupName
    }
}

public enum ConversationCapability: String, Sendable, Hashable, Codable {
    case read, send, answer, stop, terminal
    /// 送出的訊息貼到所屬的群組,整個群組都看得到;與 `send` 不會同時出現。
    case postToGroup = "post_to_group"
}

/// Agent 在列表上和誰一組。
public enum AgentPlacement: Sendable, Hashable {
    case workspace(String)
    case tabless(paneID: String)
}

/// herdr 回報的 agent session 參照(`agent_session`)。`kind` 為 `id` 時 `value` 是 agent 原生的 session id;
/// 為 `path` 時是對話紀錄的絕對路徑(行為規格 §4.0)。
public struct AgentSessionReference: Sendable, Equatable, Hashable, Codable {
    public var kind: String
    public var value: String

    public init(kind: String, value: String) {
        self.kind = kind
        self.value = value
    }
}

/// herdr 回報的 Agent 狀態(GLOSSARY「Agent 狀態」)。不認得的值一律當 `unknown`。
public enum AgentStatus: String, Sendable, Equatable, CaseIterable {
    /// UI 上稱「需要你」。
    case blocked
    case working
    case done
    case idle
    case unknown

    /// 工作中或需要你:這一輪還沒結束。
    public var isBusy: Bool { self == .working || self == .blocked }
}

/// herdr 的 Workspace(GLOSSARY)。
public struct Workspace: Sendable, Equatable, Identifiable {
    /// Workspace id(例如 `w1`)。
    public var id: String
    /// 在主機上的順序(herdr 側欄由上而下)。
    public var number: Int
    public var label: String?
    /// 作用中的 Tab。
    public var activeTabID: String?

    public init(id: String, number: Int, label: String?, activeTabID: String? = nil) {
        self.id = id
        self.number = number
        self.label = label
        self.activeTabID = activeTabID
    }
}

/// 一個已設定的對話來源目前的狀態。名稱與識別碼都由主機給,app 只拿來顯示與帶進指令,不依它分支。
public struct AgentSourceStatus: Sendable, Equatable, Hashable, Identifiable {
    public enum State: Sendable, Equatable, Hashable {
        case available
        case notRunning
        case reconnectRequired
        case unsupportedVersion
        /// 不認得的值(較新的主機服務)。
        case unknown
    }

    public var id: String
    public var name: String
    public var state: State

    public init(id: String, name: String, state: State) {
        self.id = id
        self.name = name
        self.state = state
    }
}

/// 一次 `session.snapshot` 的結果(目前只取 Agent 列表與 Spaces 版面圖需要的部分)。
public struct HostSnapshot: Sendable, Equatable {
    /// herdr 伺服器版本。
    public var version: String
    public var workspaces: [Workspace]
    public var agents: [Agent]
    public var tabs: [Tab]
    /// 所有 pane,含 agent 以外的終端機。
    public var panes: [Pane]
    /// 各 tab 的版面。herdr 沒回報(欄位缺席)時為 `nil`,與「真的沒有」的空陣列不同。
    public var layouts: [TabLayout]?
    /// 有其他來源可列、但 herdr 還沒準備好時的原因(沒有 herdr 事件可訂閱);herdr 正常是 `nil`。
    public var herdrUnreadiness: HerdrUnreadiness?
    /// 主機上已設定的其他對話來源與目前狀態(herdr 以外);沒設定是空陣列。
    public var agentSources: [AgentSourceStatus] = []

    /// herdr 沒好、而且沒有任何東西可看(沒有聊天、沒有可用的來源)時的原因:這時整台主機要先準備 herdr。
    public var blockingHerdrUnreadiness: HerdrUnreadiness? {
        guard agents.isEmpty, !agentSources.contains(where: { $0.state == .available }) else { return nil }
        return herdrUnreadiness
    }

    /// 能確定這台主機上已經沒有 `paneID` 的對話。只在主機還列其他來源時才算(只用 herdr 的主機維持原本的畫面)。
    public func conversationIsGone(paneID: String) -> Bool {
        !agentSources.isEmpty && !panes.contains(where: { $0.id == paneID }) && hasNoChat(paneID: paneID)
    }

    /// 能確定 `paneID` 上沒有聊天(Pane 還在、只剩終端機也算;#1707 重開 app 回到的聊天是不是已經關閉)。
    /// 來源的對話看它自己的來源可不可用;其他 pane 要 herdr 在跑、每個來源都可用(清單才完整)。
    public func hasNoChat(paneID: String) -> Bool {
        guard !agents.contains(where: { $0.paneID == paneID }) else { return false }
        if let owner = PaneSources.owner(of: paneID, among: agentSources.map(\.id)) {
            return agentSources.contains { $0.id == owner && $0.state == .available }
        }
        return herdrUnreadiness == nil && agentSources.allSatisfy { $0.state == .available }
    }

    /// 與 `agent` 同一個 Workspace 的 Agent(含自己);沒有 Workspace 的只有自己。
    public func siblings(of agent: Agent) -> [Agent] {
        agents.filter { $0.placement == agent.placement }
    }

    public init(
        version: String, workspaces: [Workspace] = [], agents: [Agent],
        tabs: [Tab] = [], panes: [Pane] = [], layouts: [TabLayout]? = nil
    ) {
        self.version = version
        self.workspaces = workspaces
        self.agents = agents
        self.tabs = tabs
        self.panes = panes
        self.layouts = layouts
    }

    /// Agent 以外的 pane(終端機列、版面圖的終端機方塊)。
    public var terminalPanes: [Pane] {
        let agentPanes = Set(agents.map(\.paneID))
        return panes.filter { !agentPanes.contains($0.id) }
    }
}

/// 一個 Agent 對話中最後一則訊息的摘要(列表的預覽行與時間)。來源是對話紀錄。
public struct MessagePreview: Sendable, Equatable {
    public var text: String
    /// 訊息時間。對話紀錄沒有時間時為 `nil`。
    public var date: Date?
    /// 是使用者自己送出的訊息。
    public var isFromUser: Bool
    /// context 百分比與待辦進度(#307);對話紀錄讀不出時為 `nil`。
    public var progress: AgentProgress?

    public init(text: String, date: Date?, isFromUser: Bool, progress: AgentProgress? = nil) {
        self.text = text
        self.date = date
        self.isFromUser = isFromUser
        self.progress = progress
    }
}

/// 在既有 workspace 新建的 tab(#537)。
public struct CreatedTab: Sendable, Equatable {
    public var workspaceID: String
    public var tabID: String
    public var rootPaneID: String

    public init(workspaceID: String, tabID: String, rootPaneID: String) {
        self.workspaceID = workspaceID
        self.tabID = tabID
        self.rootPaneID = rootPaneID
    }
}

/// 新建的 workspace(`worktree.create` 的結果):之後在它的 root pane 開聊天或終端機。
public struct CreatedWorkspace: Sendable, Equatable {
    public var workspaceID: String
    public var rootPaneID: String

    public init(workspaceID: String, rootPaneID: String) {
        self.workspaceID = workspaceID
        self.rootPaneID = rootPaneID
    }
}
