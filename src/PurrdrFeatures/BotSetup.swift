import PurrdrAgentFeatures
import PurrdrCore

/// 判斷 Bot 分頁提示要看的一台主機。
public struct BotSetupHost: Equatable, Sendable {
    public var host: HostOption
    public var facts: NewItemHostFacts
    public var isReadOnly: Bool
    /// 還留著結果不明的 Bot 或 Bot 群組。
    public var keepsDraft: Bool

    public init(host: HostOption, facts: NewItemHostFacts, isReadOnly: Bool = false, keepsDraft: Bool = false) {
        self.host = host
        self.facts = facts
        self.isReadOnly = isReadOnly
        self.keepsDraft = keepsDraft
    }
}

/// 提示的按鈕要去哪裡。
public enum BotSetupAction: Equatable, Sendable {
    /// 主機頁那個工具的安裝或連接步驟。
    case toolSetup(HostADEs.Tool)
    case hostService
    case connection
}

/// 那台主機為什麼現在不能選。
public enum BotSetupReason: Equatable, Sendable {
    case readOnly
    case notInstalled(name: String)
    case notConnected(name: String)
    case host(NewItemHostReason)
}

/// Bot 分頁沒有任何主機能用 Bot 時的一則提示。
public struct BotSetupPrompt: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case install(name: String)
        case connect(name: String)
        case updateHostService
        case pair
        case offline
    }

    /// 能做的帶 `action`,其餘帶 `reason`。
    public struct Row: Equatable, Sendable, Identifiable {
        public var host: HostOption
        public var action: BotSetupAction?
        public var reason: BotSetupReason?
        public var id: HostSelection { host.id }

        public init(_ host: HostOption, action: BotSetupAction? = nil, reason: BotSetupReason? = nil) {
            self.host = host
            self.action = action
            self.reason = reason
        }
    }

    public var kind: Kind
    public var rows: [Row]

    public init(kind: Kind, rows: [Row]) {
        self.kind = kind
        self.rows = rows
    }
}

public enum BotSetup: Equatable, Sendable {
    /// 不提示:分頁照原本的內容。
    case none
    /// 還在讀:畫骨架,不先下結論。
    case reading
    case prompt(BotSetupPrompt)

    /// 有一台能用就不提示;有一台還在讀就先不下結論;其餘挑能讓使用者往前走最多的一種:
    /// 連接、安裝、更新主機服務、配對、離線。唯讀裝置不能做前三種,能做的那一種優先。
    public static func of(_ hosts: [BotSetupHost]) -> BotSetup {
        let states = hosts.map { (host: $0, state: HostState($0.facts)) }
        if states.contains(where: { $0.state == .usable || $0.host.keepsDraft }) { return .none }
        if states.contains(where: { $0.state == .reading }) { return .reading }
        let candidates = states.compactMap { entry in entry.state.kind.map { (kind: $0, host: entry.host, state: entry.state) } }
        let actionable = candidates.filter { $0.state.action(isReadOnly: $0.host.isReadOnly) != nil }
        guard let kind = (actionable.isEmpty ? candidates : actionable).map(\.kind).min(by: { $0.priority < $1.priority }) else {
            return .none
        }
        let rows = states.map { entry in
            let action = entry.state.kind == kind ? entry.state.action(isReadOnly: entry.host.isReadOnly) : nil
            // 唯讀裝置在那台本來就動不了:原因一律寫唯讀。
            let reason = action != nil ? nil : entry.state.isBlockedByReadOnly && entry.host.isReadOnly ? .readOnly : entry.state.reason
            return BotSetupPrompt.Row(entry.host.host, action: action, reason: reason)
        }
        return .prompt(BotSetupPrompt(kind: kind, rows: rows))
    }
}

extension BotSetup {
    /// 一台主機對 Bot 的狀態。
    fileprivate enum HostState: Equatable {
        case usable
        case reading
        case install(HostADEs.Tool)
        case connect(HostADEs.Tool)
        case updateHostService
        case pairing(NewItemHostReason)
        case offline
        /// 工具好好的,但現在就是不能新增(來源關掉這一項):沒有要使用者做的事,帶著來源給的原因。
        case unavailable(NewItemHostReason)

        init(_ facts: NewItemHostFacts) {
            switch facts.link {
            case .needsPairing: self = .pairing(.notPaired)
            case .needsReconfirmation: self = .pairing(.needsCheck)
            case .offline: self = .offline
            case .connecting: self = .reading
            case .connected: self = Self.connected(facts)
            }
        }

        private static func connected(_ facts: NewItemHostFacts) -> HostState {
            if facts.needsHostServiceUpdate { return .updateHostService }
            let supports = [NewItemKind.bot, .botGroup].map { NewItemSupport.of($0, facts) }
            if supports.contains(.available) { return .usable }
            guard let ades = facts.ades else { return .reading }
            let tool = ades.sourceTool
            if let tool, tool.status.state != .available {
                return tool.status.state == .notInstalled ? .install(tool) : .connect(tool)
            }
            if facts.creation == .reading { return .reading }
            // 主機服務太舊:不能新增,或連工具清單都不能查。
            if supports.contains(.unavailable(.hostServiceUpdate)) || (tool == nil && facts.creation == .unsupported) {
                return .updateHostService
            }
            let given = supports.lazy.compactMap { if case .unavailable(let reason) = $0 { reason } else { nil } }.first
            return .unavailable(given ?? .toolMissing)
        }

        var kind: BotSetupPrompt.Kind? {
            switch self {
            case .install(let tool): .install(name: tool.name)
            case .connect(let tool): .connect(name: tool.name)
            case .updateHostService: .updateHostService
            case .pairing: .pair
            case .offline: .offline
            case .usable, .reading, .unavailable: nil
            }
        }

        func action(isReadOnly: Bool) -> BotSetupAction? {
            switch self {
            case .install(let tool), .connect(let tool): isReadOnly ? nil : .toolSetup(tool)
            case .updateHostService: isReadOnly ? nil : .hostService
            case .pairing, .offline: .connection
            case .usable, .reading, .unavailable: nil
            }
        }

        var isBlockedByReadOnly: Bool { action(isReadOnly: false) != nil && action(isReadOnly: true) == nil }

        /// 不是這次提示要做的事:那一列寫什麼。
        var reason: BotSetupReason? {
            switch self {
            case .install(let tool): .notInstalled(name: tool.name)
            case .connect(let tool): .notConnected(name: tool.name)
            case .updateHostService: .host(.hostServiceUpdate)
            case .pairing(let reason): .host(reason)
            case .offline: .host(.offline)
            case .unavailable(let reason): .host(reason)
            // 有一台是這兩種就不會提示。
            case .usable, .reading: nil
            }
        }
    }
}

extension BotSetupPrompt.Kind {
    /// 數字小的先提示。
    fileprivate var priority: Int {
        switch self {
        case .connect: 0
        case .install: 1
        case .updateHostService: 2
        case .pair: 3
        case .offline: 4
        }
    }
}
