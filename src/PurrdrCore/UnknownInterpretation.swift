import Foundation

/// 主機解讀 Agent 輸出後,app 看不懂(`unknown`)的判讀類別。
/// **app 端唯一的入口**(spec #1401):之後各判讀(提問、核准、狀態…)的 unknown 都在 `kinds(in:)` 加一條,
/// 診斷只記類別與 Agent 種類,不記內容。
public enum InterpretationKind: String, Sendable, Equatable, CaseIterable {
    /// 提問(AskUserQuestion)的結果,`outcome` 是 `unknown`。
    case questionResult = "question_result"
    /// 委派工具(Agent／Task／Workflow、SendMessage)的結果,`outcome` 是 `unknown`。
    case delegationResult = "delegation_result"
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
}
