import Foundation
import PurrdrCore

/// 提問卡的作答狀態(#807):一次一題、勾選只在本機、最後整組送出。純邏輯,不碰畫面與連線。
public struct QuestionAnswerSession: Sendable, Equatable, Codable {
    /// 點選項後畫面要做什麼。
    public enum Advance: Sendable, Equatable {
        case stay
        case next
        case submit
    }

    public private(set) var questions: [HostServiceProtocol.Question]
    public private(set) var step = 0

    public init(content: HostServiceProtocol.QuestionContent) {
        questions = content.questions
    }

    public var hasReview: Bool { false }
    public var stepCount: Int { 0 }
    public var isReview: Bool { false }
    public var showsSendButton: Bool { false }
    public var canContinue: Bool { false }
    public var canSendAnswer: Bool { false }
    public var unansweredNumbers: [Int] { [] }

    public func isAnswered(_ question: Int) -> Bool { false }
    public func isSelected(option: Int, in question: Int) -> Bool { false }
    public func customText(of question: Int) -> String { "" }
    public func answerParts(of question: Int) -> [String] { [] }
    public func answerItems() -> [HostServiceProtocol.QuestionAnswerItem] { [] }
    public func discussItems() -> [HostServiceProtocol.QuestionAnswerItem] { [] }

    @discardableResult
    public mutating func tapOption(_ option: Int) -> Advance { .stay }
    public mutating func setCustomText(_ text: String, of question: Int) {}
    public mutating func next() {}
    public mutating func back() {}
    public mutating func jump(to step: Int) {}

    /// 草稿還原時用:形狀(題數、每題選項數)與目前題目一致才採用。
    public func isCompatible(with content: HostServiceProtocol.QuestionContent) -> Bool { false }
}
