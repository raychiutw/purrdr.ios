import Foundation
import PurrdrCore
import Testing

/// 對話紀錄裡提問的結果行(#807):已回答、取消、先討論、略過,每題一行,電腦上答的也有。
@Suite("提問的對話紀錄行", .timeLimit(.minutes(1)))
struct QuestionTranscriptLinesTests {
    private static let twoQuestionInput =
        #"questions: [{"header":"Fruit","multiSelect":true,"options":[{"label":"Apple"}],"question":"Which fruits?"},{"header":"Drink","multiSelect":false,"options":[{"label":"Tea"}],"question":"Which drink?"}]"#

    private static func call(
        name: String = "AskUserQuestion", category: ToolCategory = .question, input: String = twoQuestionInput, result: String?, isError: Bool = false
    ) -> ToolCallStep {
        ToolCallStep(name: name, category: category, input: input, path: nil, result: result, isError: isError)
    }

    @Test("已回答:每題一行,題目配答案(電腦上答的結果文字相同,也有)")
    func answeredHasOneLinePerQuestion() {
        let result = #"User has answered your questions: "Which fruits?"="Apple, Cherry", "Which drink?"="Tea". You can now continue with the user's answers in mind."#

        let lines = QuestionTranscriptLines.lines(for: Self.call(result: result))

        #expect(lines == [
            .init(question: "Which fruits?", outcome: .answered("Apple, Cherry")),
            .init(question: "Which drink?", outcome: .answered("Tea")),
        ])
    }

    @Test("結果只有部分題的答案:其餘題標略過")
    func missingAnswersAreSkipped() {
        let result = #"User has answered your questions: "Which fruits?"="Apple". You can now continue with the user's answers in mind."#

        let lines = QuestionTranscriptLines.lines(for: Self.call(result: result))

        #expect(lines == [
            .init(question: "Which fruits?", outcome: .answered("Apple")),
            .init(question: "Which drink?", outcome: .skipped),
        ])
    }

    @Test("取消提問(被拒絕的工具呼叫):每題標取消")
    func rejectedToolUseIsCancelled() {
        let result = "The user doesn't want to proceed with this tool use. The tool use was rejected."

        let lines = QuestionTranscriptLines.lines(for: Self.call(result: result, isError: true))

        #expect(lines == [.init(question: "Which fruits?", outcome: .cancelled), .init(question: "Which drink?", outcome: .cancelled)])
    }

    @Test("取消提問:結果只有「不想繼續」一句話也算取消")
    func doesNotWantToProceedAloneIsCancelled() {
        let lines = QuestionTranscriptLines.lines(for: Self.call(result: "The user doesn't want to proceed with this tool use."))

        #expect(lines?.map(\.outcome) == [.cancelled, .cancelled])
    }

    @Test("先討論:每題標先討論")
    func clarifyIsDiscussed() {
        let result = "The user wants to clarify these questions.\n    This means they may have additional information."

        let lines = QuestionTranscriptLines.lines(for: Self.call(result: result))

        #expect(lines?.map(\.outcome) == [.discussed, .discussed])
    }

    @Test("題目清單看不到(輸入被截斷)時,以結果裡的題目為準")
    func unreadableInputFallsBackToResultQuestions() {
        let result = #"User has answered your questions: "Pick one"="A". You can now continue."#

        let lines = QuestionTranscriptLines.lines(for: Self.call(input: "questions: [{\"question\":\"Pick on", result: result))

        #expect(lines == [.init(question: "Pick one", outcome: .answered("A"))])
    }

    @Test("不是提問、還沒有結果、看不懂的結果:沒有結果行")
    func otherCallsHaveNoLines() {
        #expect(QuestionTranscriptLines.lines(for: Self.call(name: "Bash", category: .command, result: "ok")) == nil)
        #expect(QuestionTranscriptLines.lines(for: Self.call(result: nil)) == nil)
        #expect(QuestionTranscriptLines.lines(for: Self.call(result: "something unexpected")) == nil)
    }
}
