import Foundation
import PurrdrCore

/// 假主機的 `agent.controls` 回應(#1406):**測試替身只有這一套規則**——回覆型別(`AgentControlsReply`)與讀取紀錄(`reads`)
/// 兩個假主機共用,model 測試只用它送結構化欄位,不出現任何 Agent 原文。
///
/// - `FakeHostConnection`(型別化操作的假連線)持有一個,另可用 `stub(.agentControls, …)` 依序消耗單次回應。
/// - `RoutingHost`(假主機通道)持有一個,經 `HerdrChannelConnection` 當作 `HostConnection.agentControls` 回出去。
///   聊天 model 的既有測試(`ConversationSetup` 等)用 `HerdrClient(channel: RoutingHost)`:它同時要回放錄製的 herdr 回應
///   與在本機跑對話紀錄腳本,這些只有 `RoutingHost` 提供,所以控制狀態也掛在它上面、轉進同一個設定,不另做一套。
public actor AgentControlsStub {
    /// 一個 pane 的控制狀態回應設定。
    public enum Reply: Sendable {
        case controls(ReportedAgentControls)
        /// 主機沒宣告 `agent_controls`。
        case updateRequired
        case failure
    }

    public struct ReadFailure: Error {}

    /// `agent.controls.switch` 的回應設定。
    public enum SwitchReply: Sendable {
        /// 主機回報的結果;`switched` 時之後的 `agent.controls` 讀取也回結果內嵌的狀態(同真主機:切完再讀看到新值)。
        case result(AgentControlSwitchResult)
        /// 主機沒宣告 `agent_controls_switch`。
        case updateRequired
        case failure(HostServiceError)
    }

    public struct SwitchCall: Sendable, Equatable {
        public var paneID: String
        public var control: AgentControlKind
        public var value: String
        public var session: String?
    }

    /// 送出的切換請求(依序)。
    public private(set) var switches: [SwitchCall] = []
    private var switchReply: SwitchReply?
    /// 主機有沒有宣告 `agent_controls_switch`(預設有;`.updateRequired` 時自動為沒有)。
    public private(set) var advertisesSwitch = true

    public func setSwitch(_ reply: SwitchReply) {
        switchReply = reply
        if case .updateRequired = reply { advertisesSwitch = false }
    }

    public func setAdvertisesSwitch(_ value: Bool) { advertisesSwitch = value }

    /// 主機有沒有宣告 `agent_controls_ultracode`(預設不知道 `nil`:不擋也不提示)。
    public private(set) var advertisesUltracode: Bool?

    public func setAdvertisesUltracode(_ value: Bool?) { advertisesUltracode = value }

    /// 主機有沒有宣告 `agent_controls_switch_working`(預設不知道 `nil`:工作中維持停用)。
    public private(set) var advertisesSwitchWorking: Bool?

    public func setAdvertisesSwitchWorking(_ value: Bool?) { advertisesSwitchWorking = value }

    public func respondSwitch(paneID: String, control: AgentControlKind, value: String, session: String?) throws -> AgentControlSwitchResult {
        switches.append(SwitchCall(paneID: paneID, control: control, value: value, session: session))
        guard let switchReply else { throw HostServiceError.unsupported("agent.controls.switch") }
        switch switchReply {
        case .result(let result):
            if result.outcome == .switched || result.outcome == .notApplied { reply = .controls(result.controls) }
            return result
        case .updateRequired: throw HostServiceError.hostServiceUpdateRequired(.agentControlsSwitch, installedVersion: "0.25.0")
        case .failure(let error): throw error
        }
    }

    /// 被問過的 pane id(依序)。
    public private(set) var reads: [String] = []
    private var reply: Reply?

    public init() {}

    public func set(_ reply: Reply) { self.reply = reply }

    public func set(_ controls: ReportedAgentControls) { reply = .controls(controls) }

    /// 還沒設定回應時丟 `unsupported`(同沒有 stub 的其他操作)。
    public func respond(paneID: String) throws -> ReportedAgentControls {
        reads.append(paneID)
        guard let reply else { throw HostServiceError.unsupported("agent.controls") }
        switch reply {
        case .controls(let controls): return controls
        case .updateRequired: throw HostServiceError.hostServiceUpdateRequired(.agentControls, installedVersion: "0.24.0")
        case .failure: throw ReadFailure()
        }
    }

    var isConfigured: Bool { reply != nil }
}

/// 有 `AgentControlsStub` 的假主機(給 `HerdrChannelConnection` 取用)。
public protocol AgentControlsStubbing: Sendable {
    var agentControlsStub: AgentControlsStub { get }
}

extension AgentControlSwitchResult {
    /// 測試用的簡寫:一次切換的主機結果(`controls` 是切換後主機重讀的狀態)。
    public static func result(
        _ control: AgentControlKind, requested: String, _ outcome: Outcome, reason: Reason? = nil, controls: ReportedAgentControls
    ) -> AgentControlSwitchResult {
        AgentControlSwitchResult(control: control, requested: requested, outcome: outcome, reason: reason, controls: controls)
    }
}

extension ReportedAgentControls {
    /// 測試用的簡寫:Claude 的控制狀態(預設選項是輪替的三種)。
    public static func claude(
        model: String? = "claude-opus-4-7", effort: String? = "medium", mode: String? = "normal",
        options: [String] = ["normal", "acceptEdits", "plan"], ultracode: ReportedControl? = nil
    ) -> ReportedAgentControls {
        ReportedAgentControls(
            model: .value(model, display: model.map(HostSideDisplayFields.displayName(ofModel:))), effort: .value(effort),
            permissionMode: .value(mode), permissionModeOptions: options,
            effortOptions: ["low", "medium", "high", "xhigh", "max"], effortOptionsSource: "default", ultracode: ultracode)
    }

    /// Antigravity:狀態列給的模式、模型與 effort;模式輪替四種。
    public static func antigravity(
        model: String? = "Gemini 4 Neon", effort: String? = "medium", mode: String? = "acceptEdits"
    ) -> ReportedAgentControls {
        ReportedAgentControls(
            model: .value(model, display: model), effort: .value(effort),
            permissionMode: .value(mode), permissionModeOptions: ["normal", "acceptEdits", "plan", "auto"],
            effortOptions: ["low", "medium", "high", "xhigh", "max"], effortOptionsSource: "default")
    }

    /// Codex:模型與 effort、核准政策,沒有權限模式。
    public static func codex(model: String? = "gpt-5.5", effort: String? = "high", approvalPolicy: String? = "on-request") -> ReportedAgentControls {
        ReportedAgentControls(
            model: .value(model), effort: .value(effort),
            permissionMode: ReportedControl(state: .unsupported), approvalPolicy: approvalPolicy)
    }
}

extension ReportedControl {
    /// 有值是 known,沒有值是 unknown(主機讀不出來)。
    public static func value(_ value: String?, display: String? = nil) -> ReportedControl {
        guard let value else { return ReportedControl(state: .unknown) }
        return ReportedControl(state: .known, value: value, display: display)
    }
}
