import Foundation

/// 委派工具(Agent／Task／Workflow、SendMessage)的結構化結果(purrdr.host#343、spec #1401)。
/// 由主機解析好送來(`toolResult` 片段的 `delegation`);app 不比對結果文字。
public struct DelegationResult: Sendable, Equatable, Codable {
    public enum Outcome: String, Sendable, Equatable, Codable {
        case asyncLaunched = "async_launched"
        case workflowLaunched = "workflow_launched"
        case completed
        case resumed
        case unknown
    }

    public var outcome: Outcome
    public var agentID: String?
    public var runID: String?
    public var resumedAgentID: String?
    public var tokens: Int?
    public var toolUses: Int?
    public var durationMs: Int?
    public var report: String?

    public init(
        outcome: Outcome, agentID: String? = nil, runID: String? = nil, resumedAgentID: String? = nil,
        tokens: Int? = nil, toolUses: Int? = nil, durationMs: Int? = nil, report: String? = nil
    ) {
        self.outcome = outcome
        self.agentID = agentID
        self.runID = runID
        self.resumedAgentID = resumedAgentID
        self.tokens = tokens
        self.toolUses = toolUses
        self.durationMs = durationMs
        self.report = report
    }

    /// 主機的片段物件的 `delegation` 欄位換成結果;沒有欄位(舊版主機、不是委派工具)為 `nil`。
    /// 認不得的 outcome 值當作 `unknown`。
    public static func decode(from object: [String: Any]) -> DelegationResult? {
        guard let fields = object["delegation"] as? [String: Any], let name = fields["outcome"] as? String else { return nil }
        func number(_ key: String) -> Int? { (fields[key] as? NSNumber)?.intValue }
        return DelegationResult(
            outcome: Outcome(rawValue: name) ?? .unknown,
            agentID: fields["agentId"] as? String, runID: fields["runId"] as? String,
            resumedAgentID: fields["resumedAgentId"] as? String,
            tokens: number("tokens"), toolUses: number("toolUses"), durationMs: number("durationMs"),
            report: fields["report"] as? String
        )
    }

    /// 主機格式的 `delegation` 物件(Demo 主機把結構化結果編成 `conversation.*` 的訊息用)。
    var wireObject: [String: Any] {
        var object: [String: Any] = ["outcome": outcome.rawValue]
        object["agentId"] = agentID
        object["runId"] = runID
        object["resumedAgentId"] = resumedAgentID
        object["tokens"] = tokens
        object["toolUses"] = toolUses
        object["durationMs"] = durationMs
        object["report"] = report
        return object
    }
}
