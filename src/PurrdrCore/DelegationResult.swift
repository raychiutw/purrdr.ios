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

    /// 主機訊息裡的欄位名(wire 格式);編碼與解碼共用這一份。
    enum CodingKeys: String, CodingKey {
        case outcome
        case agentID = "agentId"
        case runID = "runId"
        case resumedAgentID = "resumedAgentId"
        case tokens, toolUses, durationMs, report
    }

    /// 認不得的 outcome 值(較新版主機)當作 `unknown`。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        outcome = Outcome(rawValue: try container.decode(String.self, forKey: .outcome)) ?? .unknown
        agentID = try container.decodeIfPresent(String.self, forKey: .agentID)
        runID = try container.decodeIfPresent(String.self, forKey: .runID)
        resumedAgentID = try container.decodeIfPresent(String.self, forKey: .resumedAgentID)
        tokens = try container.decodeIfPresent(Int.self, forKey: .tokens)
        toolUses = try container.decodeIfPresent(Int.self, forKey: .toolUses)
        durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
        report = try container.decodeIfPresent(String.self, forKey: .report)
    }

    /// 片段物件的 `delegation` 欄位換成結果;沒有欄位(舊版主機、不是委派工具)為 `nil`。
    public static func decode(from object: [String: Any]) -> DelegationResult? {
        guard let fields = object["delegation"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        return try? JSONDecoder().decode(DelegationResult.self, from: data)
    }

    /// 主機格式的 `delegation` 物件(Demo 主機把結構化結果編成 `conversation.*` 的訊息用)。
    var wireObject: [String: Any] {
        guard let data = try? JSONEncoder().encode(self),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ["outcome": outcome.rawValue] }
        return object
    }
}
