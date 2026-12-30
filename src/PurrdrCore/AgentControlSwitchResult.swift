import Foundation

/// 可由主機切換的控制(`agent.controls.switch` 的 `control`,purrdr.ios#1407)。
public enum AgentControlKind: String, Sendable, Equatable, CaseIterable {
    case model
    case effort
    case permissionMode = "permission_mode"
    /// Ultracode 開關(`on`／`off`,只用在這個 session,purrdr.ios#1448)。
    case ultracode
}

/// 主機回報的切換結果(`agent.controls.switch.result`,ADR-0037):app 不送按鍵、不讀畫面驗證,只依這個結果顯示。
/// `switched` 一律已由主機確認;`controls` 是切換後主機重讀的狀態,app 直接拿來更新顯示。
public struct AgentControlSwitchResult: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        /// 已確認切到目標。
        case switched
        /// 主機已確認設定改好,下一輪才生效;`controls` 仍是目前的實際值(其他對話來源,raychiutw/purrdr.host#523)。
        case nextTurn
        /// 這個 Agent 不能切這一項,或目標不在可選項;什麼都沒改。
        case unsupported
        /// Agent 現在不能切(等你回覆或工作中);什麼都沒送。
        case busy
        /// 按鍵送了但沒確認生效(含協定新增、app 還不認得的結果)。
        case notApplied
    }

    public enum Reason: String, Sendable, Equatable, CaseIterable {
        case agentUnsupported
        case valueNotOffered
        case waitingForAnswer
        case working
        case screenUnreadable
        case panelNotFound
        case notReached
        case modeNotInCycle
        /// 電腦上的輸入框有使用者的草稿,主機沒有送出。
        case inputNotEmpty
        /// 面板只能存成預設值,沒有「只用在這個 session」的確認鍵,主機沒有按確認。
        case confirmNotSessionOnly
        /// 對話來源拒絕了這次切換,設定沒有改(其他對話來源,raychiutw/purrdr.host#523)。
        case refused
        /// 要求已送到對話來源但沒有得到結果,可能已經改了,不自動重送(其他對話來源)。
        case unconfirmed
    }

    public var control: AgentControlKind
    public var requested: String
    public var outcome: Outcome
    /// `switched` 以外才有;主機給了 app 不認得的原因時是 `nil`(照 outcome 處理)。
    public var reason: Reason?
    public var controls: ReportedAgentControls

    public init(control: AgentControlKind, requested: String, outcome: Outcome, reason: Reason? = nil, controls: ReportedAgentControls) {
        self.control = control
        self.requested = requested
        self.outcome = outcome
        self.reason = reason
        self.controls = controls
    }

    public init(_ wire: HostServiceProtocol.AgentControlsSwitchResult) {
        control = switch wire.control {
        case .model: .model
        case .effort: .effort
        case .ultracode: .ultracode
        case .permissionMode, .unrecognized: .permissionMode
        }
        requested = wire.requested
        outcome = switch wire.outcome {
        case .switched: .switched
        case .nextTurn: .nextTurn
        case .unsupported: .unsupported
        case .busy: .busy
        case .notApplied, .unrecognized: .notApplied
        }
        reason = wire.reason.flatMap { reason -> Reason? in
            switch reason {
            case .agentUnsupported: .agentUnsupported
            case .valueNotOffered: .valueNotOffered
            case .waitingForAnswer: .waitingForAnswer
            case .working: .working
            case .screenUnreadable: .screenUnreadable
            case .panelNotFound: .panelNotFound
            case .notReached: .notReached
            case .modeNotInCycle: .modeNotInCycle
            case .inputNotEmpty: .inputNotEmpty
            case .confirmNotSessionOnly: .confirmNotSessionOnly
            case .refused: .refused
            case .unconfirmed: .unconfirmed
            case .unrecognized: nil
            }
        }
        controls = ReportedAgentControls(wire.controls)
    }
}
