import Foundation
import PurrdrCore

/// 已送達的回答：畫面上清楚顯示選了什麼(HIG 20.7:不只改顏色)。
public struct AnsweredPrompt: Sendable, Equatable {
    public var question: String?
    public var choice: String

    public init(question: String?, choice: String) {
        self.question = question
        self.choice = choice
    }
}
