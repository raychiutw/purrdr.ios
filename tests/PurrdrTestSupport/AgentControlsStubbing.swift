import Foundation
import PurrdrCore

/// 假主機的 `agent.controls` 回應(#1406):model 測試只用它送結構化欄位,不出現任何 Agent 原文。
/// 掛在假主機通道(`RoutingHost`)上,經測試的 herdr 連線(`HerdrChannelConnection`)當作 `HostConnection.agentControls` 回出去;
/// 直接用 `FakeHostConnection` 的測試改用它的 `stub(.agentControls, …)`。
public protocol AgentControlsProviding: Sendable {
    func agentControls(paneID: String) async throws -> ReportedAgentControls
}

/// 一個 pane 的控制狀態回應設定。
public enum AgentControlsReply: Sendable {
    case controls(ReportedAgentControls)
    /// 主機沒宣告 `agent_controls`。
    case updateRequired
    case failure
}

public struct AgentControlsReadFailure: Error {}

extension AgentControlsReply {
    func resolve() throws -> ReportedAgentControls {
        switch self {
        case .controls(let controls): return controls
        case .updateRequired: throw HostServiceError.hostServiceUpdateRequired(.agentControls, installedVersion: "0.24.0")
        case .failure: throw AgentControlsReadFailure()
        }
    }
}

extension ReportedAgentControls {
    /// 測試用的簡寫:Claude 的控制狀態(預設選項是輪替的三種)。
    public static func claude(
        model: String? = "claude-opus-4-7", effort: String? = "medium", mode: String? = "normal",
        options: [String] = ["normal", "acceptEdits", "plan"]
    ) -> ReportedAgentControls {
        ReportedAgentControls(
            model: .value(model), effort: .value(effort),
            permissionMode: .value(mode), permissionModeOptions: options,
            effortOptions: ["low", "medium", "high", "xhigh", "max"], effortOptionsSource: "default")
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
