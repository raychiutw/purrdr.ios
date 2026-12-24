import Foundation

/// `agent.stop` 要停哪一種(purrdr.ios#1577):主回合,或背景子代理(使用者確認後)。背景 shell 指令主機停不掉。
public enum AgentStopTarget: String, Sendable, Equatable {
    case turn
    case background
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
    }

    public var outcome: Outcome
    /// 結束時還在跑的背景子代理個數(主機沒回報是 0)。
    public var backgroundAgents: Int
    /// 還在跑的背景 shell 指令個數;主機停不掉,只能告知。
    public var backgroundShells: Int

    public init(outcome: Outcome, backgroundAgents: Int = 0, backgroundShells: Int = 0) {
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
        case .notStopped, .unrecognized: .notStopped
        case .unreadable: .unreadable
        case .unsupported: .unsupported
        }
        backgroundAgents = wire.backgroundAgents.map { Int($0) } ?? 0
        backgroundShells = wire.backgroundShells.map { Int($0) } ?? 0
    }
}

/// 請求根本沒送出(撥號或握手就失敗):主機一定沒做事,可以直接再試;與「送出後沒有回覆」分開。
public struct RequestNotSentError: Error, Sendable {
    public let underlying: any Error

    public init(_ underlying: any Error) {
        self.underlying = underlying
    }
}
