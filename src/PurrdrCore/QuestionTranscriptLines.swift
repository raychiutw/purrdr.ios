import Foundation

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

    public static func lines(for call: ToolCallStep) -> [Line]? { nil }
}
