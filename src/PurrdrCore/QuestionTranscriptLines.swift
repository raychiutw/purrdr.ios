import Foundation

/// 對話紀錄裡一次提問的結果,每題一行(#807)。
public enum QuestionTranscriptLines {
    public enum Outcome: Equatable, Sendable {
        case answered(String)
        case cancelled
        case discussed
        case skipped
    }

    public struct Line: Equatable, Sendable {
        public var question: String
        public var outcome: Outcome

        public init(question: String, outcome: Outcome) {
            self.question = question
            self.outcome = outcome
        }
    }

    private static let answeredMarker = "answered your questions:"
    private static let inputPrefix = "questions:"

    /// 提問工具呼叫的結果行;不是提問、還沒有結果或看不懂時是 `nil`(畫面退回一般工具列)。
    public static func lines(for call: ToolCallStep) -> [Line]? {
        guard call.category == .question, let result = call.result else { return nil }
        let questions = questionTexts(in: call.input)
        let lowered = result.lowercased()
        if lowered.contains("doesn't want to proceed") || lowered.contains("tool use was rejected") {
            return uniformLines(questions, .cancelled)
        }
        if lowered.contains("wants to clarify") {
            return uniformLines(questions, .discussed)
        }
        guard let marker = result.range(of: answeredMarker, options: .caseInsensitive) else { return nil }
        let answerPair = #/"([^"]+)"="([^"]*)"/#
        let answers = result[marker.upperBound...].matches(of: answerPair).map { (question: String($0.1), answer: String($0.2)) }
        guard !answers.isEmpty else { return nil }
        guard !questions.isEmpty else {
            return answers.map { Line(question: $0.question, outcome: .answered($0.answer)) }
        }
        return questions.map { question in
            guard let match = answers.first(where: { $0.question == question }) else { return Line(question: question, outcome: .skipped) }
            return Line(question: question, outcome: .answered(match.answer))
        }
    }

    private static func uniformLines(_ questions: [String], _ outcome: Outcome) -> [Line] {
        questions.isEmpty ? [Line(question: "", outcome: outcome)] : questions.map { Line(question: $0, outcome: outcome) }
    }

    /// 輸入預覽是「questions: [JSON]」;被截斷或讀不懂就是空(改以結果裡的題目為準)。
    private static func questionTexts(in input: String) -> [String] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(inputPrefix) else { return [] }
        let json = trimmed.dropFirst(inputPrefix.count)
        guard let items = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return [] }
        return items.compactMap { $0["question"] as? String }
    }
}
