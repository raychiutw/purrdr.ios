import Foundation
import PurrdrCore

/// 假的主機 Agent 控制狀態來源(`agent.controls`,#1406):model 測試只用它送結構化欄位,不出現任何 Agent 原文。
public actor FakeAgentControlsReader: AgentControlsReading {
    public enum Reply: Sendable {
        case controls(ReportedAgentControls)
        /// 主機沒宣告 `agent_controls`。
        case updateRequired
        case failure
    }

    public struct ReadFailure: Error {}

    public private(set) var reads: [String] = []
    private var reply: Reply

    public init(_ reply: Reply) { self.reply = reply }

    public init(_ controls: ReportedAgentControls) { reply = .controls(controls) }

    public func set(_ reply: Reply) { self.reply = reply }

    public func set(_ controls: ReportedAgentControls) { reply = .controls(controls) }

    public func agentControls(paneID: String) async throws -> ReportedAgentControls {
        reads.append(paneID)
        switch reply {
        case .controls(let controls): return controls
        case .updateRequired: throw HostServiceError.hostServiceUpdateRequired(.agentControls, installedVersion: "0.24.0")
        case .failure: throw ReadFailure()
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
            agent: "claude", model: .value(model, source: "transcript"), effort: .value(effort, source: "transcript"),
            permissionMode: .value(mode, source: "transcript"), permissionModeOptions: options,
            effortOptions: ["low", "medium", "high", "xhigh", "max"], effortOptionsSource: "default")
    }

    /// Antigravity:狀態列給的模式、模型與 effort;模式輪替四種。
    public static func antigravity(
        model: String? = "Gemini 4 Neon", effort: String? = "medium", mode: String? = "acceptEdits"
    ) -> ReportedAgentControls {
        ReportedAgentControls(
            agent: "agy", model: .value(model, display: model, source: "status_line"), effort: .value(effort, source: "status_line"),
            permissionMode: .value(mode, source: "status_line"), permissionModeOptions: ["normal", "acceptEdits", "plan", "auto"],
            effortOptions: ["low", "medium", "high", "xhigh", "max"], effortOptionsSource: "default")
    }

    /// Codex:模型與 effort、核准政策,沒有權限模式。
    public static func codex(model: String? = "gpt-5.5", effort: String? = "high", approvalPolicy: String? = "on-request") -> ReportedAgentControls {
        ReportedAgentControls(
            agent: "codex", model: .value(model, source: "transcript"), effort: .value(effort, source: "transcript"),
            permissionMode: ReportedControl(state: .unsupported), approvalPolicy: approvalPolicy)
    }
}

extension ReportedControl {
    /// 有值是 known,沒有值是 unknown(主機讀不出來)。
    public static func value(_ value: String?, display: String? = nil, source: String? = nil) -> ReportedControl {
        guard let value else { return ReportedControl(state: .unknown) }
        return ReportedControl(state: .known, value: value, display: display, source: source)
    }
}
