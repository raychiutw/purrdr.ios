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
    private var selectedOptions: [Set<Int>]
    private var customTexts: [String]
    /// 單選時只有「自行輸入」是目前答案才為 true(點選項後文字還留著,但不算答案)。
    private var customActive: [Bool]

    public init(content: HostServiceProtocol.QuestionContent) {
        questions = content.questions
        selectedOptions = Array(repeating: [], count: content.questions.count)
        customTexts = Array(repeating: "", count: content.questions.count)
        customActive = Array(repeating: false, count: content.questions.count)
    }

    /// 多題或有多選時,最後多一頁檢閱。
    public var hasReview: Bool { questions.count > 1 || questions.contains(where: \.multiSelect) }
    public var stepCount: Int { questions.count + (hasReview ? 1 : 0) }
    public var isReview: Bool { hasReview && step == questions.count }

    /// 單題單選打字後要按「送出」;檢閱頁也有「送出」。
    public var showsSendButton: Bool {
        if isReview { return true }
        return !hasReview && isAnswered(0) && customActive[0]
    }

    /// 多選或自行輸入要按「繼續」才前進。
    public var canContinue: Bool { !isReview && isAnswered(step) }
    public var canSendAnswer: Bool { unansweredNumbers.isEmpty }

    /// 還沒答的題號(從 1 起算)。
    public var unansweredNumbers: [Int] {
        questions.indices.filter { !isAnswered($0) }.map { $0 + 1 }
    }

    public func isAnswered(_ question: Int) -> Bool {
        guard questions.indices.contains(question) else { return false }
        return !selectedOptions[question].isEmpty || (customActive[question] && !trimmedText(question).isEmpty)
    }

    /// 這題能不能自行輸入:主機明確回報 `allow_other == false`(Codex 有選項且不允許自訂)才不行,省略視為可以。
    public func allowsCustomText(of question: Int) -> Bool {
        guard questions.indices.contains(question) else { return false }
        return questions[question].allowOther != false
    }

    public func isSelected(option: Int, in question: Int) -> Bool {
        questions.indices.contains(question) && selectedOptions[question].contains(option)
    }

    public func customText(of question: Int) -> String {
        questions.indices.contains(question) ? customTexts[question] : ""
    }

    /// 一題的答案由哪些部分組成(選的標籤依選項順序、再加自行輸入),給檢閱頁與朗讀用。
    public func answerParts(of question: Int) -> [String] {
        guard questions.indices.contains(question) else { return [] }
        var parts = selectedLabels(question)
        if customActive[question], !trimmedText(question).isEmpty { parts.append(trimmedText(question)) }
        return parts
    }

    /// 整組答案,依題目順序一題一個。
    public func answerItems() -> [HostServiceProtocol.QuestionAnswerItem] {
        questions.indices.map { index in
            let labels = selectedLabels(index)
            let text = customActive[index] ? trimmedText(index) : ""
            return .init(selected: labels.isEmpty ? nil : labels, text: text.isEmpty ? nil : text)
        }
    }

    /// 「先討論」帶的答案:只帶有選的題。
    public func discussItems() -> [HostServiceProtocol.QuestionAnswerItem] {
        questions.indices.compactMap { index in
            let labels = selectedLabels(index)
            return labels.isEmpty ? nil : .init(selected: labels)
        }
    }

    /// 點目前這題的選項。單選取代並(多題時)自動前進;單題單選直接送出;多選只切換。
    @discardableResult
    public mutating func tapOption(_ option: Int) -> Advance {
        guard questions.indices.contains(step), questions[step].options.indices.contains(option) else { return .stay }
        if questions[step].multiSelect {
            if selectedOptions[step].contains(option) {
                selectedOptions[step].remove(option)
            } else {
                selectedOptions[step].insert(option)
            }
            return .stay
        }
        selectedOptions[step] = [option]
        customActive[step] = false
        guard hasReview else { return .submit }
        next()
        return .next
    }

    /// 自行輸入。多選與勾選並存;單選時取代已選(沒有文字就不算答案)。
    public mutating func setCustomText(_ text: String, of question: Int) {
        guard questions.indices.contains(question), allowsCustomText(of: question) else { return }
        customTexts[question] = text
        let hasText = !trimmedText(question).isEmpty
        customActive[question] = hasText
        if hasText, !questions[question].multiSelect { selectedOptions[question] = [] }
    }

    public mutating func next() {
        step = min(step + 1, stepCount - 1)
    }

    public mutating func back() {
        step = max(step - 1, 0)
    }

    public mutating func jump(to target: Int) {
        guard (0..<stepCount).contains(target) else { return }
        step = target
    }

    /// 草稿還原時用:題數、每題選項數與單複選都一致才採用。
    public func isCompatible(with content: HostServiceProtocol.QuestionContent) -> Bool {
        guard content.questions.count == questions.count else { return false }
        return zip(content.questions, questions).allSatisfy { incoming, stored in
            incoming.options.count == stored.options.count && incoming.multiSelect == stored.multiSelect
        }
    }

    private func selectedLabels(_ question: Int) -> [String] {
        selectedOptions[question].sorted().map { questions[question].options[$0].label }
    }

    private func trimmedText(_ question: Int) -> String {
        customTexts[question].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
