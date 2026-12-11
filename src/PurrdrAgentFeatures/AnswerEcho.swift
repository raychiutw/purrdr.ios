import Foundation
import PurrdrCore

/// 回答核准或提問成功後留在對話裡的「你選了什麼」(每個 Pane 一則,只在這支裝置本機、不上傳)。
/// 選項卡本身已收掉;這一則留在對話最底的「需要你」列,規則如下(都只看錨點之後的新內容,**錨點找不到就保留**):
/// - 使用者之後又送出訊息(新的一輪):收起。
/// - 提問:對話紀錄裡錨點之後新增的提問工具結果,逐題比對題目與完整答案都相同才算已帶出(換成紀錄那份,不重複顯示);
///   紀錄沒有提問工具結果的 Agent(Codex、Antigravity)留到下一輪。
/// - 核准:紀錄沒有「已允許」可比對,所以錨點之後出現任何較新的 Agent 紀錄(被核准動作的工具結果、之後的文字)就收起,
///   讓紀錄以更新的內容接手顯示。
/// - 同一個 Pane 有下一則回音時被取代。
public struct AnswerEcho: Equatable, Sendable {
    /// 回答當下對話的位置;之後新增的內容才算新的。
    public struct Anchor: Equatable, Sendable {
        public enum Position: Equatable, Sendable {
            /// 回答時對話還是空的:之後的任何列都算新的。
            case start
            /// 回答時對話最後一列的 id。
            case entry(String)
        }

        public var position: Position
        /// 最後一列若是工具串:當時的步驟數、已有結果的步驟數、已有結果的提問呼叫數。
        /// (工具串的後續步驟與結果會原地更新同一列,所以要記基準才分得出哪些是回答之後才有的。)
        public var steps: Int
        public var filledResults: Int
        public var filledQuestionCalls: Int

        public init(position: Position, steps: Int = 0, filledResults: Int = 0, filledQuestionCalls: Int = 0) {
            self.position = position
            self.steps = steps
            self.filledResults = filledResults
            self.filledQuestionCalls = filledQuestionCalls
        }

        /// 對話目前的位置(回答成功的當下記下)。
        public static func current(in entries: [ConversationEntry]) -> Anchor {
            guard let last = entries.last else { return Anchor(position: .start) }
            guard case .item(.toolRun(let run)) = last else { return Anchor(position: .entry(last.id)) }
            return Anchor(
                position: .entry(last.id), steps: run.steps.count, filledResults: AnswerEcho.filledResultCount(run),
                filledQuestionCalls: AnswerEcho.filledQuestionCalls(run).count)
        }
    }

    /// 提問的一題:題目文字與這題所選的每一段答案(已去前後空白)。
    public struct ExpectedAnswer: Equatable, Sendable {
        public var question: String
        public var parts: [String]
        var joined: String { parts.joined(separator: ", ") }

        public init(question: String, parts: [String]) {
            self.question = question
            self.parts = parts
        }
    }

    /// 回答之後對話裡的新內容(沒有錨點可比對時沒有這份證據,回音保留)。
    package struct Evidence: Equatable {
        var startsNewTurn: Bool
        var hasNewerRecord: Bool
        var questionCalls: [ToolCallStep]

        package init(startsNewTurn: Bool = false, hasNewerRecord: Bool = false, questionCalls: [ToolCallStep] = []) {
            self.startsNewTurn = startsNewTurn
            self.hasNewerRecord = hasNewerRecord
            self.questionCalls = questionCalls
        }
    }

    public var prompt: AnsweredPrompt
    /// 提問所選的答案(核准是空的)。
    public var expected: [ExpectedAnswer]
    /// `nil`:聊天沒有回報位置,無法判斷,保留。
    public var anchor: Anchor?

    public init(prompt: AnsweredPrompt, expected: [ExpectedAnswer], anchor: Anchor?) {
        self.prompt = prompt
        self.expected = expected
        self.anchor = anchor
    }

    /// 錨點之後對話新增的內容;錨點找不到(被修剪、換頁、快取還原、id 改變)是 `nil`,代表無法判斷。
    package func evidence(in entries: [ConversationEntry]) -> Evidence? {
        guard let anchor else { return nil }
        let fresh: ArraySlice<ConversationEntry>
        var anchorRun: ToolRun?
        switch anchor.position {
        case .start:
            fresh = entries[...]
        case .entry(let id):
            guard let index = entries.lastIndex(where: { $0.id == id }) else { return nil }
            fresh = entries[(index + 1)...]
            if case .item(.toolRun(let run)) = entries[index] { anchorRun = run }
        }
        var newer = false
        var calls: [ToolCallStep] = []
        if let run = anchorRun {
            newer = run.steps.count > anchor.steps || Self.filledResultCount(run) > anchor.filledResults
            calls += Self.filledQuestionCalls(run).dropFirst(anchor.filledQuestionCalls)
        }
        var startsNewTurn = false
        for entry in fresh {
            switch entry {
            case .echo:
                startsNewTurn = true
            case .item(.user):
                startsNewTurn = true
            case .item(.toolRun(let run)):
                newer = true
                calls += Self.filledQuestionCalls(run)
            case .item:
                newer = true
            }
        }
        return Evidence(startsNewTurn: startsNewTurn, hasNewerRecord: newer, questionCalls: calls)
    }

    /// 這些新內容讓回音可以收起了嗎。
    package func isSettled(by evidence: Evidence) -> Bool {
        if evidence.startsNewTurn { return true }
        if expected.isEmpty { return evidence.hasNewerRecord }
        let recorded = evidence.questionCalls.flatMap { QuestionTranscriptLines.lines(for: $0) ?? [] }
        return expected.allSatisfy { want in
            recorded.contains { line in
                guard line.question.trimmingCharacters(in: .whitespacesAndNewlines) == want.question,
                    case .answered(let text) = line.outcome
                else { return false }
                return Self.sameAnswer(text, want)
            }
        }
    }

    /// 整題比對:去前後空白後完全相同,或以逗號分隔的各段(多選)集合相同;不做子字串比對(「1」不會命中「10」)。
    private static func sameAnswer(_ recorded: String, _ want: ExpectedAnswer) -> Bool {
        let text = recorded.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == want.joined { return true }
        let pieces = text.components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Set(pieces) == Set(want.parts) && pieces.count == want.parts.count
    }

    static func filledResultCount(_ run: ToolRun) -> Int {
        run.steps.count { step in
            if case .call(let call) = step.kind { call.result != nil } else { false }
        }
    }

    static func filledQuestionCalls(_ run: ToolRun) -> [ToolCallStep] {
        run.steps.compactMap { step in
            if case .call(let call) = step.kind, call.category == .question, call.result != nil { call } else { nil }
        }
    }
}
