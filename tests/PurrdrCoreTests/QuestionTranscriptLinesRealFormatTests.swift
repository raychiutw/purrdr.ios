import Foundation
import PurrdrCore
import Testing

/// 診斷:較新版 Claude Code 的提問結果文字是「Your questions have been answered: …」,
/// 不是舊版的「User has answered your questions: …」(真實 session 的對話紀錄實測,14 則都是新格式、0 則舊格式)。
@Suite("提問結果行:新版 Claude Code 的結果文字", .timeLimit(.minutes(1)))
struct QuestionTranscriptLinesRealFormatTests {
    static let question = "中繼連線遇到主機重裝(金鑰會換)時,「重新配對」目前會被擋下。要怎麼處理?"
    static let input = #"questions: [{"header":"重裝重新配對","multiSelect":false,"options":[{"label":"確認後接受新金鑰 (Recommended)"},{"label":"維持擋下"}],"question":"\#(question)"}]"#
    static let result = #"Your questions have been answered: "\#(question)"="確認後接受新金鑰 (Recommended)". You can now continue with the user's answers in mind."#

    @Test("新格式的已回答結果要解析成答案行")
    func newFormatIsParsed() {
        let call = ToolCallStep(name: "AskUserQuestion", category: .question, input: Self.input, path: nil, result: Self.result, isError: false)
        #expect(QuestionTranscriptLines.lines(for: call) == [
            .init(question: Self.question, outcome: .answered("確認後接受新金鑰 (Recommended)"))
        ])
    }
}
