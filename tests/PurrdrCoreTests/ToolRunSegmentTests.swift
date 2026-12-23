import Foundation
import PurrdrCore
import Testing

/// 工具串裡的提問結果要直接顯示在對話裡(#1593):切成「收合的步驟」與「提問結果」兩種段落,順序照紀錄。
@Suite("工具串分段")
struct ToolRunSegmentTests {
    private static func run(_ parts: [TranscriptPart]) throws -> ToolRun {
        let messages = [TranscriptMessage(id: "m", role: .assistant, date: nil, parts: parts)]
        guard case .toolRun(let run) = try #require(Conversation.items(from: messages).first) else {
            throw CancellationError()
        }
        return run
    }

    private static func call(_ id: String, _ name: String) -> TranscriptPart {
        .toolCall(id: id, name: name, input: "x", path: nil, displayName: nil)
    }

    private static func result(_ id: String, _ question: QuestionResult? = nil, isError: Bool = false) -> TranscriptPart {
        .toolResult(callID: id, text: "r", isError: isError, source: nil, question: question, delegation: nil)
    }

    private static let answered = QuestionResult(outcome: .answered, answers: [.init(question: "Q", selected: ["甲"])])

    /// 段落的簡寫:收合段是步驟數,提問段是 outcome。
    private static func shape(_ run: ToolRun) -> [String] {
        run.segments.map { segment in
            switch segment {
            case .steps(_, let steps, let summary): "\(steps.count)步 失敗\(summary.failures)"
            case .question(_, let result): result.outcome.rawValue
            }
        }
    }

    @Test("沒有提問:整串一段,摘要沿用工具串的")
    func noQuestion() throws {
        let run = try Self.run([Self.call("1", "Read"), Self.result("1")])
        #expect(run.segments == [.steps(id: run.steps[0].id, run.steps, run.summary)])
    }

    @Test("只有提問:不留空的收合列")
    func onlyQuestion() throws {
        let run = try Self.run([Self.call("1", "AskUserQuestion"), Self.result("1", Self.answered)])
        #expect(Self.shape(run) == ["answered"])
    }

    @Test("提問在中間:前後各自收合,步驟數與失敗數只算收合段裡的")
    func questionInTheMiddle() throws {
        let run = try Self.run([
            Self.call("1", "Read"), Self.result("1", isError: true),
            Self.call("2", "AskUserQuestion"), Self.result("2", Self.answered),
            Self.call("3", "Bash"), Self.result("3"), Self.call("4", "Bash"), Self.result("4"),
        ])
        #expect(Self.shape(run) == ["1步 失敗1", "answered", "2步 失敗0"])
    }

    @Test(
        "取消、先討論直接顯示;看不懂、沒有答案、還沒有結果的留在步驟裡",
        arguments: [
            (QuestionResult?(.init(outcome: .declined)), ["declined"]),
            (QuestionResult(outcome: .discuss), ["discuss"]),
            (QuestionResult(outcome: .unknown), ["1步 失敗0"]),
            (QuestionResult(outcome: .answered), ["1步 失敗0"]),
            (nil, ["1步 失敗0"]),
        ] as [(QuestionResult?, [String])])
    func outcomes(result: QuestionResult?, expected: [String]) throws {
        let run = try Self.run([Self.call("1", "AskUserQuestion"), Self.result("1", result)])
        #expect(Self.shape(run) == expected)
    }
}
