import Foundation

/// 從手機在主機的某個對話來源新增東西(purrdr.ios#1712、purrdr.host#524、#544)。
///
/// 能新增什麼、有哪些選項、結果如何都由主機回報;app 只看這些值,不認來源名稱。
public protocol SourceCreating: Sendable {
    /// 這台主機各來源能新增什麼;主機還沒有這項能力時回 `nil`。
    func creationCatalog() async throws -> CreationCatalog?
    /// 建立。同一個 `requestID` 重送不會建立兩份。
    ///
    /// 只有確定沒送出去(例如連線前就失敗)才丟 `CreationNotSent`;送出去之後沒收到回覆回 `.unknown`。
    /// 唯讀裝置丟 `HostServiceError.readOnlyDevice`。其他錯誤 app 一律當成不知道有沒有建立。
    func create(_ request: CreationRequest) async throws -> CreationResult
}

/// 確定沒送到主機,什麼都沒有建立。
public struct CreationNotSent: Error, Sendable {
    public var cause: HostServiceError

    public init(_ cause: HostServiceError) {
        self.cause = cause
    }
}

/// app 認得的種類。主機回報了其他值就略過。
public enum CreationKind: String, CaseIterable, Sendable {
    case project
    case bot
    case botGroup = "bot_group"
}

/// 用不了的原因。
public enum CreationUnavailableReason: Sendable, Equatable {
    case featureDisabled
    case agentNotInstalled
    /// 不認得的原因碼。
    case other
}

/// 主機回報的一個種類:`kind` 照原文,`unavailable` 有值就是現在不能新增。
public struct CreationOffer: Sendable, Equatable {
    public var kind: String
    public var unavailable: CreationUnavailableReason?

    public init(kind: String, unavailable: CreationUnavailableReason? = nil) {
        self.kind = kind
        self.unavailable = unavailable
    }
}

public struct CreationChoice: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct CreationProject: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// 可以沿用的現有工作區;另外一律可以開新的工作區。
    public var workspaces: [CreationChoice]

    public init(id: String, name: String, workspaces: [CreationChoice] = []) {
        self.id = id
        self.name = name
        self.workspaces = workspaces
    }
}

public struct CreationAgent: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// 模型與推理強度;`nil` 不提供選擇。
    public var options: AgentLaunchOptions?
    public var unavailable: CreationUnavailableReason?

    public init(id: String, name: String, options: AgentLaunchOptions? = nil, unavailable: CreationUnavailableReason? = nil) {
        self.id = id
        self.name = name
        self.options = options
        self.unavailable = unavailable
    }
}

/// 一個對話來源能新增的東西與表單要的選項。
public struct CreationSource: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var offers: [CreationOffer]
    public var projects: [CreationProject]
    public var agents: [CreationAgent]
    /// 可以加進群組的既有 Bot。
    public var bots: [CreationChoice]
    public var permissionModes: [CreationChoice]
    /// 專案可以用哪些方式打開;空陣列由主機決定。
    public var openModes: [CreationOpenMode]

    public init(
        id: String, name: String, offers: [CreationOffer], projects: [CreationProject] = [], agents: [CreationAgent] = [],
        bots: [CreationChoice] = [], permissionModes: [CreationChoice] = [], openModes: [CreationOpenMode] = []
    ) {
        self.id = id
        self.name = name
        self.offers = offers
        self.projects = projects
        self.agents = agents
        self.bots = bots
        self.permissionModes = permissionModes
        self.openModes = openModes
    }
}

public struct CreationCatalog: Sendable, Equatable {
    public var sources: [CreationSource]

    public init(sources: [CreationSource]) {
        self.sources = sources
    }
}

public enum CreationOpenMode: String, Sendable, CaseIterable {
    case chat
    case terminal
}

public struct CreationRequest: Sendable, Equatable {
    public enum ProjectLocation: Sendable, Equatable, Hashable {
        case project(id: String)
        /// 主機上的資料夾:加入成專案後開 Agent。
        case folder(path: String)
    }

    public enum Workspace: Sendable, Equatable, Hashable {
        case new
        case existing(id: String)
    }

    public struct Project: Sendable, Equatable {
        public var location: ProjectLocation
        /// 資料夾還沒有工作區可選時是 `nil`。
        public var workspace: Workspace?
        public var agent: String
        public var openMode: CreationOpenMode?
        /// `nil` 不送,用主機的預設。
        public var model: String?
        public var effort: String?
        public var firstMessage: String?

        public init(
            location: ProjectLocation, workspace: Workspace?, agent: String, openMode: CreationOpenMode? = nil,
            model: String? = nil, effort: String? = nil, firstMessage: String? = nil
        ) {
            self.location = location
            self.workspace = workspace
            self.agent = agent
            self.openMode = openMode
            self.model = model
            self.effort = effort
            self.firstMessage = firstMessage
        }
    }

    public struct Bot: Sendable, Equatable {
        public var name: String
        /// `nil` 在 Bot 自己的資料夾工作。
        public var projectID: String?
        public var agent: String
        public var model: String?
        public var effort: String?
        public var permissionMode: String?

        public init(name: String, projectID: String? = nil, agent: String, model: String? = nil, effort: String? = nil, permissionMode: String? = nil) {
            self.name = name
            self.projectID = projectID
            self.agent = agent
            self.model = model
            self.effort = effort
            self.permissionMode = permissionMode
        }
    }

    public struct BotGroup: Sendable, Equatable {
        public var name: String
        public var botIDs: [String]

        public init(name: String, botIDs: [String]) {
            self.name = name
            self.botIDs = botIDs
        }
    }

    public enum Item: Sendable, Equatable {
        case project(Project)
        case bot(Bot)
        case botGroup(BotGroup)
    }

    /// 冪等識別碼。
    public var requestID: String
    public var sourceID: String
    public var item: Item

    public init(requestID: String, sourceID: String, item: Item) {
        self.requestID = requestID
        self.sourceID = sourceID
        self.item = item
    }
}

public enum CreationResult: Sendable, Equatable {
    /// `paneID` 是新對話在 Agent 列表上的識別,可以直接打開。
    case created(paneID: String, firstMessageDelivered: Bool)
    case nameTaken
    case invalidName
    case featureDisabled
    case agentNotInstalled
    case folderNotAllowed
    /// 工作區建好了但 Agent 沒啟動:再試要沿用這個工作區,不能另建一個。
    case agentNotStarted(project: CreationProject, workspace: CreationChoice)
    /// 不知道有沒有建立。
    case unknown
}
