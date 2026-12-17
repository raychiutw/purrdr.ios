import Foundation

/// 主機解讀 Agent 輸出後,app 看不懂(`unknown`)的判讀類別。
/// **app 端唯一的入口**(spec #1401):之後各判讀(提問、核准、狀態…)的 unknown 都在 `kinds(in:)` 加一條,
/// 診斷只記類別與 Agent 種類,不記內容。
public enum InterpretationKind: String, Sendable, Equatable, CaseIterable {
    /// 提問(AskUserQuestion)的結果,`outcome` 是 `unknown`。
    case questionResult = "question_result"
    /// 委派工具(Agent／Task／Workflow、SendMessage)的結果,`outcome` 是 `unknown`。
    case delegationResult = "delegation_result"
    /// Agent 控制(模型、effort、權限模式)主機讀不出來(`agent.controls` 的 state 是 `unknown`)。
    case agentControls = "agent_controls"
    /// 切換權限模式後,主機連續幾次回報的仍是舊值(切換沒反映出來,過渡機制 `SwitchedMode` 作廢)。
    case permissionModeSwitch = "permission_mode_switch"
    /// Pane 終端機結束原因主機認不得(`pane.terminal.closed` 的 `code` 是 `unknown`)。
    case paneTerminalClose = "pane_terminal_close"
}

public enum UnknownInterpretation {
    /// 這批訊息裡含有哪些「判讀為 unknown」的類別。
    public static func kinds(in messages: [TranscriptMessage]) -> Set<InterpretationKind> {
        var found: Set<InterpretationKind> = []
        for message in messages {
            for part in message.parts {
                guard case .toolResult(_, _, _, _, let question, let delegation) = part else { continue }
                if question?.outcome == .unknown { found.insert(.questionResult) }
                if delegation?.outcome == .unknown { found.insert(.delegationResult) }
            }
        }
        return found
    }

    /// 主機回報的 Agent 控制裡有沒有 `unknown`(任何一項讀不出來就算這一類;只記類別,不記是哪個值)。
    public static func kinds(in controls: ReportedAgentControls) -> Set<InterpretationKind> {
        controls.unknownControls.isEmpty ? [] : [.agentControls]
    }

    /// 切換權限模式後主機連續回報舊值、`SwitchedMode` 作廢時。
    public static func kinds(switchedModeExpired: Bool) -> Set<InterpretationKind> {
        switchedModeExpired ? [.permissionModeSwitch] : []
    }

    /// Pane 終端機結束的原因是 unknown 時。
    public static func kinds(closing reason: TerminalCloseReason) -> Set<InterpretationKind> {
        reason == .unknown ? [.paneTerminalClose] : []
    }

    /// Pane 終端機沒跑起來的原因是 unknown 時。
    public static func kinds(failure reason: TerminalFailureReason) -> Set<InterpretationKind> {
        reason == .unknown ? [.paneTerminalClose] : []
    }
}
