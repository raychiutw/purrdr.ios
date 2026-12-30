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

    public init(state: State, value: String? = nil, display: String? = nil) {
        self.state = state
        self.value = value
        self.display = display
    }

    package init(_ wire: HostServiceProtocol.AgentControlValue) {
        // 未知的 state 一律當 unknown(協定只增不改)。
        switch wire.state {
        case "known": state = .known
        case "unsupported": state = .unsupported
        default: state = .unknown
        }
        value = wire.value
        display = wire.display
    }

    /// 讀到的值;不是 known(或沒有值)是 `nil`。
    public var knownValue: String? { state == .known ? value.flatMap { $0.isEmpty ? nil : $0 } : nil }
}

/// 來源回報的一個可選模型(`controls.model_options`,raychiutw/purrdr.host#523)。
public struct ReportedModelOption: Equatable, Sendable {
    public var value: String
    public var display: String

    public init(value: String, display: String) {
        self.value = value
        self.display = display
    }
}

/// 一個 Pane 的 Agent 控制狀態(`agent.controls.result`):目前值與主機確定的可選項。
public struct ReportedAgentControls: Equatable, Sendable {
    public var model: ReportedControl
    public var effort: ReportedControl
    public var permissionMode: ReportedControl
    /// Codex 的核准政策原文(只顯示)。
    public var approvalPolicy: String?
    /// **可切換**的權限模式(依輪替順序),app 不再過濾。
    public var permissionModeOptions: [String]
    public var effortOptions: [String]
    /// Ultracode(Claude Code 的 `/effort ultracode`,值是 `on`／`off`);`nil` 是主機沒回這欄(舊版主機服務),app 當不支援、不顯示。
    public var ultracode: ReportedControl?
    /// `catalog`:模型目錄確定;`default`:預設五級,不是確定的。
    public var effortOptionsSource: String?
    /// 其他對話來源可選的模型;`nil` 是主機沒給,只顯示目前的模型、不能切換(不拿內建模型目錄代替)。
    public var modelOptions: [ReportedModelOption]?

    public init(
        model: ReportedControl, effort: ReportedControl,
        permissionMode: ReportedControl, approvalPolicy: String? = nil, permissionModeOptions: [String] = [],
        effortOptions: [String] = [], effortOptionsSource: String? = nil, ultracode: ReportedControl? = nil,
        modelOptions: [ReportedModelOption]? = nil
    ) {
        self.model = model
        self.effort = effort
        self.permissionMode = permissionMode
        self.approvalPolicy = approvalPolicy
        self.permissionModeOptions = permissionModeOptions
        self.effortOptions = effortOptions
        self.effortOptionsSource = effortOptionsSource
        self.ultracode = ultracode
        self.modelOptions = modelOptions
    }

    public init(_ result: HostServiceProtocol.AgentControlsResult) {
        self.init(
            model: ReportedControl(result.model),
            effort: ReportedControl(result.effort), permissionMode: ReportedControl(result.permissionMode),
            approvalPolicy: result.approvalPolicy, permissionModeOptions: result.permissionModeOptions,
            effortOptions: result.effortOptions, effortOptionsSource: result.effortOptionsSource,
            ultracode: result.ultracode.map(ReportedControl.init),
            modelOptions: result.modelOptions?.map { ReportedModelOption(value: $0.value, display: $0.display) })
    }

    /// 切換結果內嵌的控制狀態(欄位與 `agent.controls.result` 相同)。
    public init(_ state: HostServiceProtocol.AgentControlsState) {
        self.init(
            model: ReportedControl(state.model),
            effort: ReportedControl(state.effort), permissionMode: ReportedControl(state.permissionMode),
            approvalPolicy: state.approvalPolicy, permissionModeOptions: state.permissionModeOptions,
            effortOptions: state.effortOptions, effortOptionsSource: state.effortOptionsSource,
            ultracode: state.ultracode.map(ReportedControl.init),
            modelOptions: state.modelOptions?.map { ReportedModelOption(value: $0.value, display: $0.display) })
    }

    /// 某一項控制目前讀到的值。
    public func value(of control: AgentControlKind) -> String? {
        switch control {
        case .model: model.knownValue
        case .effort: effort.knownValue
        case .permissionMode: permissionMode.knownValue
        case .ultracode: ultracode?.knownValue
        }
    }

    /// 三項控制裡有沒有主機讀不出來的(`unknown`):app 收到時記診斷類別事件。
    public var unknownControls: [String] {
        var controls = [("model", model), ("effort", effort), ("permission_mode", permissionMode)]
        if let ultracode { controls.append(("ultracode", ultracode)) }
        return controls.compactMap { $0.1.state == .unknown ? $0.0 : nil }
    }
}
