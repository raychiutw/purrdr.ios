import Foundation

/// 從手機在主機的某個對話來源新增東西(purrdr.ios#1712、purrdr.host#524、#544)。
///
/// 能新增什麼、有哪些選項、結果如何都由主機回報;app 只看這些值,不認來源名稱。
public protocol SourceCreating: Sendable {
    /// 這台主機各來源能新增什麼;主機沒有這項能力時回 `nil`。
    func creationCatalog() async throws -> CreationCatalog?
    /// 一個來源在這台主機上的專案與工作區。
    func creationProjects(sourceID: String) async throws -> [CreationProject]
    /// 新增前要選的項目;依種類、Agent、工作區分次問。
    func creationOptions(_ query: CreationOptionsQuery) async throws -> CreationOptions
    /// 把主機上的資料夾加入成專案。已經是專案時回原本的那個,所以可以安全重送。
    func addCreationProject(sourceID: String, path: String) async throws -> CreationProjectAddition
    /// 建立。同一個 `requestID` 加相同內容重送不會建立兩份,會得到第一次的結果。
    ///
    /// 只有確定沒建立(連線前就失敗、主機明確拒收)才丟 `CreationNotSent`;送出去之後沒收到回覆就丟其他錯誤,
    /// app 當成不知道有沒有建立。唯讀裝置丟 `HostServiceError.readOnlyDevice`。
    func create(_ request: CreationRequest) async throws -> CreationResult
}

/// 確定沒有建立任何東西。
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

/// 一個種類現在不能新增的原因。
public enum CreationUnavailableReason: Sendable, Equatable {
    case featureDisabled
    /// 主機上的那個工具版本太舊。
    case outdated
    /// 這次問不到,或不認得的原因。
    case other
}

/// 主機回報的一個種類;`unavailable` 有值就是現在不能新增。
public struct CreationOffer: Sendable, Equatable {
    public var kind: CreationKind
    public var unavailable: CreationUnavailableReason?

    public init(kind: CreationKind, unavailable: CreationUnavailableReason? = nil) {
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
    /// 主機上的資料夾。
    public var path: String
    /// 可以在這個專案建立新的工作區。
    public var canAddWorkspace: Bool
    public var workspaces: [CreationChoice]

    public init(id: String, name: String, path: String = "", canAddWorkspace: Bool = true, workspaces: [CreationChoice] = []) {
        self.id = id
        self.name = name
        self.path = path
        self.canAddWorkspace = canAddWorkspace
        self.workspaces = workspaces
    }
}

/// 打開方式。
public enum CreationOpening: String, Sendable, CaseIterable {
    case chat
    case terminal
}

public struct CreationAgent: Sendable, Equatable, Identifiable {
    /// 來源的 Agent 名稱,原樣送回。
    public var id: String
    public var opens: [CreationOpening]

    public init(id: String, opens: [CreationOpening] = [.chat]) {
        self.id = id
        self.opens = opens
    }
}

public struct CreationModel: Sendable, Equatable {
    public var value: String
    public var display: String
    public var isDefault: Bool
    public var defaultEffort: String?
    public var efforts: [String]
    /// 聊天方式與 Bot 另外可以選的推理強度,命令列不行。
    public var chatEfforts: [String]
    public var unavailablePermissionModes: [String]

    public init(
        value: String, display: String, isDefault: Bool = false, defaultEffort: String? = nil, efforts: [String] = [],
        chatEfforts: [String] = [], unavailablePermissionModes: [String] = []
    ) {
        self.value = value
        self.display = display
        self.isDefault = isDefault
        self.defaultEffort = defaultEffort
        self.efforts = efforts
        self.chatEfforts = chatEfforts
        self.unavailablePermissionModes = unavailablePermissionModes
    }
}

/// 一種 Agent 的選項。
public struct CreationAgentChoices: Sendable, Equatable {
    /// `nil` 是來源這次不知道,可以再問一次。
    public var models: [CreationModel]?
    public var permissionModes: [String]

    public init(models: [CreationModel]? = nil, permissionModes: [String] = []) {
        self.models = models
        self.permissionModes = permissionModes
    }

    /// 可以選的模型與推理強度,換成和新增聊天同一個形狀。`opening` 是聊天時才含聊天畫面另外能選的推理強度。
    public func launchOptions(agent: String, opening: CreationOpening) -> AgentLaunchOptions {
        AgentLaunchOptions(
            kind: agent,
            models: (models ?? []).map { model in
                .init(
                    value: model.value, display: model.display, defaultEffort: model.defaultEffort,
                    efforts: (model.efforts + (opening == .chat ? model.chatEfforts : [])).map { .init(value: $0, display: $0) })
            },
            defaultModel: models?.first(where: \.isDefault)?.value)
    }

    /// 選了(或預設的)模型不能用的權限模式。
    public func unavailablePermissionModes(model: String?) -> Set<String> {
        let chosen = model.map { value in models?.first { $0.value == value } } ?? models?.first(where: \.isDefault)
        return Set(chosen?.unavailablePermissionModes ?? [])
    }
}

public struct CreationOptionsQuery: Sendable, Equatable, Hashable {
    public var sourceID: String
    public var kind: CreationKind
    public var agent: String?
    /// 要在哪個現有的工作區開;模型清單可能因工作區而不同。
    public var workspaceID: String?

    public init(sourceID: String, kind: CreationKind, agent: String? = nil, workspaceID: String? = nil) {
        self.sourceID = sourceID
        self.kind = kind
        self.agent = agent
        self.workspaceID = workspaceID
    }
}

/// 和這個種類無關、或沒有問到的部分是空的。
public struct CreationOptions: Sendable, Equatable {
    public var agents: [CreationAgent]
    public var defaultAgent: String?
    /// 問了 `agent` 才有。
    public var choices: CreationAgentChoices?
    /// 可以加進群組的 Bot。
    public var bots: [CreationChoice]

    public init(
        agents: [CreationAgent] = [], defaultAgent: String? = nil, choices: CreationAgentChoices? = nil, bots: [CreationChoice] = []
    ) {
        self.agents = agents
        self.defaultAgent = defaultAgent
        self.choices = choices
        self.bots = bots
    }
}

/// 一個對話來源能新增的東西。
public struct CreationSource: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// 照主機建議的顯示順序。
    public var offers: [CreationOffer]

    public init(id: String, name: String, offers: [CreationOffer]) {
        self.id = id
        self.name = name
        self.offers = offers
    }
}

public struct CreationCatalog: Sendable, Equatable {
    public var sources: [CreationSource]

    public init(sources: [CreationSource]) {
        self.sources = sources
    }
}

public struct CreationRequest: Sendable, Equatable {
    public enum Workspace: Sendable, Equatable, Hashable {
        /// 先建立一個這個名稱的工作區。
        case new(name: String)
        case existing(id: String)
    }

    public struct Project: Sendable, Equatable {
        public var projectID: String
        public var workspace: Workspace
        public var agent: String
        public var opening: CreationOpening
        /// `nil` 不送,用來源的預設。
        public var model: String?
        public var effort: String?
        public var firstMessage: String?

        public init(
            projectID: String, workspace: Workspace, agent: String, opening: CreationOpening = .chat, model: String? = nil,
            effort: String? = nil, firstMessage: String? = nil
        ) {
            self.projectID = projectID
            self.workspace = workspace
            self.agent = agent
            self.opening = opening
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

/// 主機不照做的原因。
public enum CreationRefusal: String, Sendable, Equatable, CaseIterable {
    case nameTaken
    case invalidName
    case turnedOff
    case agentNotInstalled
    case chatUnavailable
    case optionUnavailable
    case projectNotFound
    case workspaceNotFound
    case botNotFound
    case workspaceNameTaken
    case folderNotAllowed
    case folderNotFound
    case setupChoiceRequired
    /// 沒有更多說明,或不認得的原因。
    case refused
}

/// 第一則訊息有沒有送到。
public enum CreationFirstMessage: Sendable, Equatable {
    case delivered
    case notDelivered
    /// 不知道;不要自動重送。
    case unknown
}

public enum CreationResult: Sendable, Equatable {
    /// `paneID` 是新對話在 Agent 列表上的識別;`nil` 是建好了但還沒出現在清單上,或(`chatNotOpened`)Bot 的聊天沒有打開、不用等。
    /// `firstMessage` 只有請求帶了第一則訊息才有值。
    case created(paneID: String?, firstMessage: CreationFirstMessage? = nil, chatNotOpened: Bool = false)
    /// 新的工作區建好了但 Agent 沒啟動:再試要沿用這個工作區,不能另建一個。
    case workspaceOnly(workspaceID: String, reason: CreationRefusal)
    /// 什麼都沒建立。
    case refused(CreationRefusal)
    /// 主機送出了但不知道結果。不要自動用新的識別碼重試。
    case unconfirmed
}

public enum CreationProjectAddition: Sendable, Equatable {
    case added(projectID: String)
    case refused(CreationRefusal)
    case unconfirmed
}
