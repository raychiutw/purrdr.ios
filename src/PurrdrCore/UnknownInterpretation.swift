import Foundation

/// 主機解讀 Agent 輸出後,app 看不懂(`unknown`)的判讀類別。
/// **app 端唯一的入口**(spec #1401):之後各判讀(提問、核准、狀態…)的 unknown 都在 `kinds(in:)` 加一條,
/// 診斷只記類別與 Agent 種類,不記內容。
public enum InterpretationKind: String, Sendable, Equatable, CaseIterable {
    /// 提問(AskUserQuestion)的結果,`outcome` 是 `unknown`。
    case questionResult = "question_result"
    /// 沒有 hook 時主機判讀不出「需要你」的畫面(畫面來源的提問帶 `terminal_only`)。
    case screenRequest = "screen_request"
}

public enum UnknownInterpretation {
    /// 這批訊息裡含有哪些「判讀為 unknown」的類別。
    public static func kinds(in messages: [TranscriptMessage]) -> Set<InterpretationKind> {
        var found: Set<InterpretationKind> = []
        for message in messages {
            for part in message.parts {
                if case .toolResult(_, _, _, _, let question?) = part, question.outcome == .unknown {
                    found.insert(.questionResult)
                }
            }
        }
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
}
