import Foundation

/// 主機回報的一個控制值(模型、effort、權限模式):讀到、讀不出、或這個 Agent 沒有這項控制。
/// 解析與來源優先序全在主機服務(ADR-0037),app 只讀欄位、不比對任何 Agent 文字。
public struct ReportedControl: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case known
        /// 這個 Agent 有這項控制,但主機讀不出來(不猜)。
        case unknown
        /// 這個 Agent 沒有這項控制(例如 Codex 沒有權限模式)。
        case unsupported
    }

    public var state: State
    public var value: String?
    /// 給人看的名稱(只有模型會有);沒有就用 `value`。
    public var display: String?
    /// 這個值從哪來(診斷用)。
    public var source: String?

    public init(state: State, value: String? = nil, display: String? = nil, source: String? = nil) {
        self.state = state
        self.value = value
        self.display = display
        self.source = source
    }

    init(_ wire: HostServiceProtocol.AgentControlValue) {
        // 未知的 state 一律當 unknown(協定只增不改)。
        switch wire.state {
        case "known": state = .known
        case "unsupported": state = .unsupported
        default: state = .unknown
        }
        value = wire.value
        display = wire.display
        source = wire.source
    }

    /// 讀到的值;不是 known(或沒有值)是 `nil`。
    public var knownValue: String? { state == .known ? value.flatMap { $0.isEmpty ? nil : $0 } : nil }
}

/// 一個 Pane 的 Agent 控制狀態(`agent.controls.result`):目前值與主機確定的可選項。
public struct ReportedAgentControls: Equatable, Sendable {
    public var agent: String?
    public var agentVersion: String?
    public var model: ReportedControl
    public var effort: ReportedControl
    public var permissionMode: ReportedControl
    /// Codex 的核准政策原文(只顯示)。
    public var approvalPolicy: String?
    /// **可切換**的權限模式(依輪替順序),app 不再過濾。
    public var permissionModeOptions: [String]
    public var effortOptions: [String]
    /// `catalog`:模型目錄確定;`default`:預設五級,不是確定的。
    public var effortOptionsSource: String?

    public init(
        agent: String? = nil, agentVersion: String? = nil, model: ReportedControl, effort: ReportedControl,
        permissionMode: ReportedControl, approvalPolicy: String? = nil, permissionModeOptions: [String] = [],
        effortOptions: [String] = [], effortOptionsSource: String? = nil
    ) {
        self.agent = agent
        self.agentVersion = agentVersion
        self.model = model
        self.effort = effort
        self.permissionMode = permissionMode
        self.approvalPolicy = approvalPolicy
        self.permissionModeOptions = permissionModeOptions
        self.effortOptions = effortOptions
        self.effortOptionsSource = effortOptionsSource
    }

    public init(_ result: HostServiceProtocol.AgentControlsResult) {
        self.init(
            agent: result.agent, agentVersion: result.agentVersion, model: ReportedControl(result.model),
            effort: ReportedControl(result.effort), permissionMode: ReportedControl(result.permissionMode),
            approvalPolicy: result.approvalPolicy, permissionModeOptions: result.permissionModeOptions,
            effortOptions: result.effortOptions, effortOptionsSource: result.effortOptionsSource)
    }

    /// 三項控制裡有沒有主機讀不出來的(`unknown`):app 收到時記診斷類別事件。
    public var unknownControls: [String] {
        [("model", model), ("effort", effort), ("permission_mode", permissionMode)].compactMap { $0.1.state == .unknown ? $0.0 : nil }
    }
}

/// 讀一個 Pane 目前的 Agent 控制狀態(主機服務的 `agent.controls`)。
/// 主機服務沒宣告 `agent_controls` 時丟 `HostServiceError.hostServiceUpdateRequired(.agentControls, …)`,
/// 呼叫端顯示「需要更新主機服務」,**不退回解析畫面或對話紀錄**(ADR-0037)。
public protocol AgentControlsReading: Sendable {
    func agentControls(paneID: String) async throws -> ReportedAgentControls
}
