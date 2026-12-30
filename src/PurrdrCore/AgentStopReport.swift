import Foundation

/// `agent.stop` 要停哪一種(purrdr.ios#1577):主回合,或背景子代理(使用者確認後)。背景 shell 指令主機停不掉。
public enum AgentStopTarget: Sendable, Equatable {
    case turn
    case background
    /// 只停一個背景子代理(purrdr.ios#1722):`id` 是 `agent.background` 給的 `agent_id`。
    case subagent(id: String)

    private static let subagentPrefix = "subagent:"

    /// 共用案例與紀錄用的字串。
    public var rawValue: String {
        switch self {
        case .turn: "turn"
        case .background: "background"
        case .subagent(let id): Self.subagentPrefix + id
        }
    }

    public init?(rawValue: String) {
        switch rawValue {
        case "turn": self = .turn
        case "background": self = .background
        default:
            guard rawValue.hasPrefix(Self.subagentPrefix) else { return nil }
            self = .subagent(id: String(rawValue.dropFirst(Self.subagentPrefix.count)))
        }
    }
}

/// 只停一個背景子代理的結果(purrdr.ios#1722):只照主機回報,app 不自己判斷、不自動再送。
public enum SubagentStopOutcome: Sendable, Equatable {
    case hostServiceOutdated, readOnly
    /// 那一個已確認停下。
    case stopped
    /// 那一個已經不在:什麼都沒停。
    case alreadyEnded
    /// 主機分不出是哪一個:什麼都沒停。
    case ambiguous
    /// 電腦上的輸入框有還沒送出的字:什麼都沒停。
    case inputNotEmpty
    /// 讀不到清單,沒辦法確認是哪一個:什麼都沒送。
    case listUnavailable
    /// 這個 Agent 或這台主機不能只停一個:什麼都沒停。
    case unsupported
    /// 不知道停了沒(沒有確認停下,或送出後沒有回覆)。
    case unconfirmed
    /// Agent 在等你回覆:什麼都沒送。
    case needsAnswer
    /// 主機讀不出畫面:什麼都沒送。
    case unreadable
    /// 對話已換成別的:什麼都沒送。
    case conversationChanged
    /// 主機或對話來源不允許:什麼都沒停。
    case refused
    /// 根本沒送出。
    case failed
}

/// 停掉的那一個開的背景指令沒有跟著停(`leaves_shells`)。
public enum LeftCommands: Sendable, Equatable {
    case count(Int)
    /// 主機沒回報個數。
    case unknown
}

/// 只停一個之後,主機另外回報、使用者要知道的事。
public struct StopLeftovers: Sendable, Equatable {
    /// 停掉的那一個留下、還在跑的背景指令。
    public var commands: LeftCommands?
    /// 主機切到它的對話去停它,沒能確認切回原本的對話。
    public var isLeftOnAgent: Bool

    public init(commands: LeftCommands? = nil, isLeftOnAgent: Bool = false) {
        self.commands = commands
        self.isLeftOnAgent = isLeftOnAgent
    }
}

/// 只停一個的完整回報。
public struct SubagentStopResult: Sendable, Equatable {
    public var outcome: SubagentStopOutcome
    public var leftovers: StopLeftovers

    public init(outcome: SubagentStopOutcome, leftovers: StopLeftovers = .init()) {
        self.outcome = outcome
        self.leftovers = leftovers
    }
}

/// 主機回報的停止結果(`agent.stop.result`,purrdr.host ADR-0037):app 不自己送 Esc 判斷,只依這個結果顯示。
public struct AgentStopReport: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        /// 要停的對象已確認停下。
        case stopped
        /// 要停主回合,但只剩背景子代理在跑;什麼都沒送。
        case backgroundOnly
        /// 沒有可停的東西;什麼都沒送。
        case nothingRunning
        /// Agent 在等回覆;什麼都沒送。
        case blocked
        /// 送了鍵但沒確認停下(含協定新增、app 還不認得的結果)。
        case notStopped
        /// 主機讀不出畫面;什麼都沒送。
        case unreadable
        /// 這個 Agent 不由主機停;什麼都沒送,app 照舊送 Esc。
        case unsupported
        /// 主機收下了停止要求,還不知道停了沒(其他來源的對話)。
        case accepted
        // 以下兩個只有「只停一個」會回(purrdr.ios#1722)。
        /// 指定的那一個已經不在;什麼都沒停。
        case alreadyEnded
        /// 分不出是哪一個;什麼都沒停。
        case ambiguous
        /// 輸入框裡有還沒送出的字;什麼都沒停。
        case inputNotEmpty
    }

    public var outcome: Outcome
    /// 結束時還在跑的背景子代理個數(主機沒回報是 0)。
    public var backgroundAgents: Int
    /// 還在跑的背景 shell 指令個數;主機停不掉,只能告知。
    public var backgroundShells: Int
    /// 只停一個才有。
    public var leftovers: StopLeftovers

    public init(outcome: Outcome, backgroundAgents: Int = 0, backgroundShells: Int = 0, leftovers: StopLeftovers = .init()) {
        self.leftovers = leftovers
        self.outcome = outcome
        self.backgroundAgents = backgroundAgents
        self.backgroundShells = backgroundShells
    }

    public init(_ wire: HostServiceProtocol.AgentStopResult) {
        outcome = switch wire.outcome {
        case .stopped: .stopped
        case .backgroundOnly: .backgroundOnly
        case .nothingRunning: .nothingRunning
        case .blocked: .blocked
        case .accepted: .accepted
        case .gone: .alreadyEnded
        case .ambiguous: .ambiguous
        case .inputNotEmpty: .inputNotEmpty
        case .notStopped, .unrecognized: .notStopped
        case .unreadable: .unreadable
        case .unsupported: .unsupported
        }
        backgroundAgents = wire.backgroundAgents.map { Int($0) } ?? 0
        backgroundShells = wire.backgroundShells.map { Int($0) } ?? 0
        var commands: LeftCommands?
        if wire.leavesShells == true {
            if let count = wire.backgroundShells {
                if count > 0 { commands = .count(Int(count)) }
            } else {
                commands = .unknown
            }
        }
        leftovers = .init(commands: commands, isLeftOnAgent: wire.isLeftOnAgent == true)
    }
}

/// 請求根本沒送出(撥號或握手就失敗):主機一定沒做事,可以直接再試;與「送出後沒有回覆」分開。
public struct RequestNotSentError: Error, Sendable {
    public let underlying: any Error

    public init(_ underlying: any Error) {
        self.underlying = underlying
    }
}
