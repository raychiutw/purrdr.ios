/// 一台主機上有哪些工具(ADE)、有沒有能用的、每個怎麼設定、能新增什麼(#1716)。
///
/// 畫面與 model 只讀這個值,**只有這個檔案可以認得工具的識別碼**(ADR-0037、`NoAgentTextParsingGuardTests` 守門)。
/// 主機之後會回報每個工具的能力(purrdr.host#544);在那之前由 `Tool(_:)` 依識別碼推出來。
public struct HostADEs: Sendable, Equatable {
    /// 主機連線上看得到的、與工具有關的狀態。
    public struct Link: Sendable, Equatable {
        public var herdrUnreadiness: HerdrUnreadiness?
        public var herdrVersion: String?
        public var sources: [AgentSourceStatus]

        public init(herdrUnreadiness: HerdrUnreadiness? = nil, herdrVersion: String? = nil, sources: [AgentSourceStatus] = []) {
            self.herdrUnreadiness = herdrUnreadiness
            self.herdrVersion = herdrVersion
            self.sources = sources
        }
    }

    /// 這個工具怎麼設定。
    public enum Setup: Sendable, Equatable {
        /// Purrdr 可以代為安裝、啟動與更新;自己做時只要執行 `command`。可以在上面開新的聊天。
        case byPurrdr(command: String)
        /// 在主機上自己安裝,再以配對連結交給主機服務。
        case byLink(installPage: String, pairProgram: String, linuxPairProgram: String, connectCommand: String)
        /// app 不知道怎麼設定。
        case unknown
    }

    public struct Tool: Sendable, Equatable, Identifiable {
        public var status: ADEStatus
        public var setup: Setup
        /// 版本太舊、要更新才能用。
        public var needsUpdate: Bool

        public init(status: ADEStatus, setup: Setup, needsUpdate: Bool = false) {
            self.status = status
            self.setup = setup
            self.needsUpdate = needsUpdate
        }

        /// 查到或推出來的一個工具:能力依識別碼決定。
        public init(_ status: ADEStatus, needsUpdate: Bool = false) {
            self.init(status: status, setup: HostADEs.setup(for: status.id), needsUpdate: needsUpdate)
        }

        public var id: String { status.id }
        public var name: String { status.name }
        public var isUsable: Bool { status.state == .available && !needsUpdate }
        /// app 能不能在這個工具上開新的聊天。
        public var startsChats: Bool { if case .byPurrdr = setup { true } else { false } }
    }

    /// 沒有能用的工具時的下一步。
    public enum NextStep: Sendable, Equatable {
        case none
        case setUp(Tool)
        case choose([Tool])
    }

    /// 能不能新增聊天。
    public enum NewChat: Sendable, Equatable {
        case available
        /// 有能用的工具,但它只能在主機上開新的對話。
        case onHost([Tool])
        case setUp(NextStep)
    }

    public var tools: [Tool]

    public init(tools: [Tool]) {
        self.tools = tools
    }

    /// `reported` 是主機回報的工具清單;主機不能查詢(或還沒讀到)是 `nil`,照 `link` 推出來。
    /// 連線上看到的比查到的新:herdr 沒好或太舊、來源可用,都以 `link` 為準。
    /// `setup` 是依識別碼推出設定方式的規則;代為安裝的那個(`byPurrdr`)才看連線的 herdr 狀態與版本。
    public init(reported: [ADEStatus]?, link: Link, setup: (String) -> Setup = HostADEs.setup(for:)) {
        let linkState: ADEStatus.State? = switch link.herdrUnreadiness {
        case .notInstalled: .notInstalled
        case .notRunning: .notRunning
        case .undetermined: .unknown
        case nil: nil
        }
        var statuses = reported
            ?? [ADEStatus(id: Self.herdrID, name: Self.herdrID, state: linkState ?? .available, version: link.herdrVersion)]
                + link.sources.map { ADEStatus($0) }
        for index in statuses.indices {
            if case .byPurrdr = setup(statuses[index].id) {
                if let linkState, statuses[index].state == .available { statuses[index].state = linkState }
            } else if link.sources.contains(where: { $0.id == statuses[index].id && $0.state == .available }) {
                statuses[index].state = .available
            }
        }
        let version = link.herdrVersion ?? statuses.first { $0.id == Self.herdrID }?.version
        let isTooOld = version.flatMap(HerdrVersion.init).map { $0 < .minimumSupported } ?? false
        self.init(
            tools: statuses.map { status in
                var tool = Tool(status: status, setup: setup(status.id))
                if case .byPurrdr = tool.setup { tool.needsUpdate = isTooOld }
                return tool
            })
    }

    private static let herdrID = "herdr"

    /// herdr 自己的列(聊天列表沒有主機給的來源名稱)要標什麼。
    public static let herdrLabel = herdrID

    /// 主機回報能力(purrdr.host#544)之前的推導;以 `purrdr orca connect` 與 Orca、herdr 自己的指令為準。
    public static func setup(for id: String) -> Setup {
        switch id {
        case herdrID: .byPurrdr(command: HerdrInstallCommand.start)
        case "orca":
            // Linux 的 `orca` 是系統的螢幕報讀器。
            .byLink(
                installPage: "https://github.com/stablyai/orca/releases/latest", pairProgram: "orca", linuxPairProgram: "orca-ide",
                connectCommand: "purrdr orca connect")
        default: .unknown
        }
    }

    public var hasUsableTool: Bool { tools.contains(where: \.isUsable) }

    /// 裝著的工具只有一個就直接設定它;一個都沒有(或裝了好幾個都不能用)請使用者選,地位相同。
    public var nextStep: NextStep {
        if hasUsableTool { return .none }
        let installed = tools.filter { $0.status.state != .notInstalled }
        let candidates = installed.isEmpty ? tools : installed
        if candidates.count == 1, let only = candidates.first { return .setUp(only) }
        return candidates.isEmpty ? .none : .choose(candidates)
    }

    public var newChat: NewChat {
        if tools.contains(where: { $0.isUsable && $0.startsChats }) { return .available }
        return hasUsableTool ? .onHost(tools.filter(\.isUsable)) : .setUp(nextStep)
    }

    /// 對話來源的工具(在主機上自己安裝、以配對連結連接):Bot 由它提供。
    public var sourceTool: Tool? {
        tools.first { if case .byLink = $0.setup { true } else { false } }
    }

    /// Purrdr 代為安裝、啟動與更新的那個工具。
    public var purrdrManaged: Tool? { tools.first(where: \.startsChats) }
}
