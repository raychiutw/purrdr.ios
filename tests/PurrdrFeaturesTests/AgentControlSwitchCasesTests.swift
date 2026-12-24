import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 共用案例 `agent-controls-switch-cases.json`:主機對每個情境回的 outcome / reason,app 各有對應的失敗種類
/// (主機新增 app 不認得的組合,第一條就會紅)。
@Suite("共用案例:agent.controls.switch 的結果")
struct AgentControlSwitchCasesTests {
    typealias Result = AgentControlSwitchResult

    /// wire 上的「outcome/reason」→ app 型別與預期的失敗種類(`switched` 沒有失敗)。
    static let table: [String: (Result.Outcome, Result.Reason?, ControlSwitchFailure.Kind?)] = [
        "switched/-": (.switched, nil, nil),
        "unsupported/value_not_offered": (.unsupported, .valueNotOffered, .valueNotOffered),
        "unsupported/agent_unsupported": (.unsupported, .agentUnsupported, .agentUnsupported),
        "not_applied/screen_unreadable": (.notApplied, .screenUnreadable, .screenUnreadable),
        "busy/working": (.busy, .working, .working),
        "not_applied/not_reached": (.notApplied, .notReached, .notReached),
        "busy/waiting_for_answer": (.busy, .waitingForAnswer, .waitingForAnswer),
        "not_applied/panel_not_found": (.notApplied, .panelNotFound, .panelNotFound),
        "not_applied/mode_not_in_cycle": (.notApplied, .modeNotInCycle, .modeNotInCycle),
        "not_applied/input_not_empty": (.notApplied, .inputNotEmpty, .inputNotEmpty),
        "not_applied/confirm_not_session_only": (.notApplied, .confirmNotSessionOnly, .confirmNotSessionOnly),
    ]

    private static func pairs() throws -> Set<String> {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/agent-controls-switch-cases.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        return Set(cases.compactMap { item -> String? in
            guard let expect = item["expect"] as? [String: Any], let outcome = expect["outcome"] as? String else { return nil }
            return "\(outcome)/\(expect["reason"] as? String ?? "-")"
        })
    }

    @Test("案例裡出現的每一組 outcome / reason 都在 app 認得的表裡")
    func everyPairIsKnown() throws {
        #expect(try Self.pairs() == Set(Self.table.keys))
    }

    @Test("每一組都對到預期的失敗種類;switched 沒有失敗", arguments: table.keys.sorted())
    func pairMapsToFailure(_ pair: String) throws {
        let (outcome, reason, kind) = try #require(Self.table[pair])
        let result = Result(control: .permissionMode, requested: "plan", outcome: outcome, reason: reason, controls: .claude())
        #expect(ControlSwitchFailure(result: result)?.kind == kind)
    }
}
