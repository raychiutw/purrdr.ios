import Foundation

/// 主機解讀 Agent 輸出後,app 看不懂(`unknown`)的判讀類別。
/// **app 端唯一的入口**(spec #1401):之後各判讀(提問、核准、狀態…)的 unknown 都在 `kinds(in:)` 加一條,
/// 診斷只記類別與 Agent 種類,不記內容。
public enum InterpretationKind: String, Sendable, Equatable, CaseIterable {
    /// 提問(AskUserQuestion)的結果,`outcome` 是 `unknown`。
    case questionResult = "question_result"
    /// 沒有 hook 時主機判讀不出「需要你」的畫面(畫面來源的提問帶 `terminal_only`)。
    case screenRequest = "screen_request"
    /// 委派工具(Agent／Task／Workflow、SendMessage)的結果,`outcome` 是 `unknown`。
    case delegationResult = "delegation_result"
    /// Agent 控制(模型、effort、權限模式)主機讀不出來(`agent.controls` 的 state 是 `unknown`)。
    case agentControls = "agent_controls"
    /// Pane 終端機結束原因主機認不得(`pane.terminal.closed` 的 `code` 是 `unknown`)。
    case paneTerminalClose = "pane_terminal_close"
    /// 使用者訊息的上傳清單,`state` 是 `unknown`(看起來有上傳卻抽不出路徑)。
    case uploadList = "upload_list"
    /// 核准預覽,`state` 是 `unknown`(主機看不懂工具輸入,預覽是備援)。
    case approvalPreview = "approval_preview"
    /// 核准內容的完整程度(`permission.completeness`)是這版 app 不認得的值。
    case approvalCompleteness = "approval_completeness"
    /// 即時預覽:畫面有內容但主機看不懂(`pane.screen_state` 的 live_preview 是 `unknown`)。
    case livePreview = "live_preview"
    /// 建議提示詞:畫面有內容但主機看不懂(`pane.screen_state` 的 suggestion 是 `unknown`)。
    case suggestion = "suggestion"
    /// 背景 agents 窗格:畫面有內容但主機看不懂(`pane.screen_state` 的 agents_pane 是 `unknown`)。
    case agentsPane = "agents_pane"
    /// 狀態列:畫面有內容但主機看不懂(`pane.screen_state` 的 status_bar 是 `unknown`)。
    case statusBar = "status_bar"
    /// `slash.list` 依 Agent 分開列時,主機回的 Agent 不是這個聊天的(或沒說是哪個)。
    case slashListAgent = "slash_list_agent"
    /// 啟用 Agent 的狀態裡有認不得的項目、狀態或原因碼(`agent_activation.*`)。
    case agentActivation = "agent_activation"
    /// herdr 準備的狀態、進度、失敗原因或作業系統有認不得的值(`herdr.setup*`、`welcome.host_os`)。
    case herdrSetup = "herdr_setup"
    /// herdr 更新方式、進度或失敗原因有認不得的值,或主機判斷不出更新方式(`herdr.update*`)。
    case herdrUpdate = "herdr_update"
    /// ADE 的狀態或作業系統有認不得的值(`ade.status`、`welcome.host_os`)。
    case adeStatus = "ade_status"
}

public enum UnknownInterpretation {
    /// 這批訊息裡含有哪些「判讀為 unknown」的類別。
    public static func kinds(in messages: [TranscriptMessage]) -> Set<InterpretationKind> {
        var found: Set<InterpretationKind> = []
        for message in messages {
            if message.uploads?.state == .unknown { found.insert(.uploadList) }
            for part in message.parts {
                guard case .toolResult(_, _, _, _, let question, let delegation) = part else { continue }
                if question?.outcome == .unknown { found.insert(.questionResult) }
                if delegation?.outcome == .unknown { found.insert(.delegationResult) }
            }
        }
        return found
    }

    /// 核准請求的預覽主機看不懂(`preview.state` 是 `unknown`,顯示的是備援);完整程度是這版 app 不認得的值另記一類。
    public static func kinds(in permission: HostServiceProtocol.PermissionContent) -> Set<InterpretationKind> {
        let unreadPreview = permission.preview.map { $0.state == .unknown || $0.state == .unrecognized } == true
        var found: Set<InterpretationKind> = []
        if unreadPreview { found.insert(.approvalPreview) }
        if permission.completeness == .unrecognized { found.insert(.approvalCompleteness) }
        return found
    }

    /// 這批 Agent 請求裡含有哪些「判讀為 unknown」的類別。
    /// 主機讀不懂畫面時,以 `terminal_only` 的提問送來(畫面來源);hook 來源的 `terminal_only`(選項太多等)不是判讀失敗。
    public static func kinds(in requests: [HostServiceProtocol.AgentRequest]) -> Set<InterpretationKind> {
        var found: Set<InterpretationKind> = []
        for request in requests where request.source == .screen && request.question?.terminalOnly == true {
            found.insert(.screenRequest)
        }
        return found
    }

    /// 主機回報的 Agent 控制裡有沒有 `unknown`(任何一項讀不出來就算這一類;只記類別,不記是哪個值)。
    public static func kinds(in controls: ReportedAgentControls) -> Set<InterpretationKind> {
        controls.unknownControls.isEmpty ? [] : [.agentControls]
    }

    /// 主機回報的畫面判讀裡有沒有 `unknown`(只記是哪一類,不記內容)。
    public static func kinds(in state: ReportedScreenState) -> Set<InterpretationKind> {
        var found: Set<InterpretationKind> = []
        if state.livePreview == .unknown { found.insert(.livePreview) }
        if state.suggestion == .unknown { found.insert(.suggestion) }
        if state.agentsPane == .unknown { found.insert(.agentsPane) }
        if state.statusBar == .unknown { found.insert(.statusBar) }
        return found
    }

    /// `slash.list` 依 Agent 分開列:主機回的 Agent 不是這個聊天的(或沒說是哪個)時。
    /// 比對經 `AgentID` 解析別名與底線寫法(`claude_code`、`antigravity`)。
    public static func kinds(slashListAgent reported: String?, expected kind: String) -> Set<InterpretationKind> {
        guard let reported,
              AgentID(herdrName: reported.replacingOccurrences(of: "_", with: "-")) == AgentID(herdrName: kind)
        else { return [.slashListAgent] }
        return []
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
