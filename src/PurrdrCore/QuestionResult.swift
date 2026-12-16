import Foundation

/// 對話紀錄裡一次提問(AskUserQuestion)的結構化結果(purrdr.host#342、spec #1401)。
/// 由主機解析好送來(`toolResult` 片段的 `outcome` 與 `answers`);app 不比對結果文字。
public struct QuestionResult: Sendable, Equatable, Codable {
    public enum Outcome: String, Sendable, Equatable, Codable {
        case answered, declined, discuss, unknown
    }

    public struct Answer: Sendable, Equatable, Codable {
        public var question: String
        public var selected: [String]
        public var custom: String?

        public init(question: String, selected: [String], custom: String? = nil) {
            self.question = question
            self.selected = selected
            self.custom = custom
        }

        /// 畫面顯示的答案:所選選項與自訂文字,以「, 」相接。
        public var display: String {
            (selected + (custom.map { [$0] } ?? [])).joined(separator: ", ")
        }
    }

    public var outcome: Outcome
    public var answers: [Answer]

    public init(outcome: Outcome, answers: [Answer] = []) {
        self.outcome = outcome
        self.answers = answers
    }

    /// 主機的片段物件(`outcome` 與 `answers`)換成結果;沒有 `outcome`(舊版主機、不是提問)為 `nil`。
    /// 認不得的 outcome 值當作 `unknown`。
    public static func decode(from object: [String: Any]) -> QuestionResult? {
        guard let name = object["outcome"] as? String else { return nil }
        let answers = (object["answers"] as? [[String: Any]] ?? []).compactMap { item -> Answer? in
            guard let question = item["question"] as? String else { return nil }
            return Answer(question: question, selected: item["selected"] as? [String] ?? [], custom: item["custom"] as? String)
        }
        return QuestionResult(outcome: Outcome(rawValue: name) ?? .unknown, answers: answers)
    }

    /// 編碼回主機片段的欄位(Demo 與測試替身用)。
    public var wireFields: [String: Any] {
        var fields: [String: Any] = ["outcome": outcome.rawValue]
        if outcome == .answered {
            fields["answers"] = answers.map { answer -> [String: Any] in
                var item: [String: Any] = ["question": answer.question, "selected": answer.selected]
                item["custom"] = answer.custom
                return item
            }
        }
        return fields
    }
}
