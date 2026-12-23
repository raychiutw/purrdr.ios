import Foundation
@testable import PurrdrCore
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
        #expect(run.segments == [.steps(id: ToolRun.wholeRunSegmentID, run.steps, run.summary)])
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

    /// 步驟字串:大寫字母是提問步驟,小寫是一般步驟,字母就是步驟 id;`anchor` 是列第一次出現時的第一個步驟。
    private static func run(_ layout: String, anchor: Character) -> ToolRun {
        let steps = layout.map { letter in
            ToolStep(id: String(letter), kind: .call(ToolCallStep(
                name: "Read", category: .read, input: "", path: nil, result: "r", isError: false,
                questionResult: letter.isUppercase ? answered : nil)))
        }
        return ToolRun(id: String(anchor), expansionID: String(anchor), steps: steps, summary: ToolRunSummary())
    }

    /// 收合段的「步驟 → 展開鍵」;`run` 是整串的展開狀態(使用者展開過的那一個)。
    private static func keys(_ run: ToolRun) -> [String] {
        run.segments.compactMap { segment in
            guard case .steps(let id, let steps, _) = segment else { return nil }
            return steps.map(\.id).joined() + "=" + (id == ToolRun.wholeRunSegmentID ? "run" : id)
        }
    }

    @Test(
        "段的展開鍵:原本那一段沿用整串狀態,往上補頁與串流切段後鍵不變,新的段各自收合",
        arguments: [
            // 往上補頁併進原本那一段:仍是同一張卡。
            ("ab", "b", ["ab=run"]),
            // 往上補頁併入「步驟、提問」:原本那一段沿用,補進來的段以它最後一步識別。
            ("aQbc", "b", ["a=steps-a", "bc=run"]),
            // 再往上補一頁,併進前面那一段:鍵不變。
            ("zaQbc", "b", ["za=steps-a", "bc=run"]),
            // 串流:提問結果到了才切段,之後新增的步驟是另一段。
            ("aQ", "a", ["a=run"]),
            ("aQde", "a", ["a=run", "de=steps-d"]),
            // 多個提問:提問後的段以第一步識別,後面追加不改鍵。
            ("aQbRcd", "a", ["a=run", "b=steps-b", "cd=steps-c"]),
            ("aQbcRd", "b", ["a=steps-a", "bc=run", "d=steps-d"]),
            // 整串從提問開始:後面那段沿用整串狀態(使用者可能在結果到齊前就展開了)。
            ("Qab", "Q", ["ab=run"]),
            ("aQ", "Q", ["a=run"]),
            // 只有提問:沒有收合段。
            ("QR", "Q", []),
        ] as [(String, String, [String])])
    func expansionKeys(layout: String, anchor: String, expected: [String]) {
        #expect(Self.keys(Self.run(layout, anchor: Character(anchor))) == expected)
    }

    @Test("段的識別不重複")
    func segmentIDsAreUnique() {
        let ids = Self.run("aQbRc", anchor: "Q").segments.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test("真的往上補一頁:原本那一段仍是整串狀態,補進來的段是另一個鍵")
    func prependingAPageKeepsTheOriginalSegment() throws {
        func message(_ id: String, _ parts: [TranscriptPart]) -> TranscriptMessage {
            TranscriptMessage(id: id, role: .assistant, date: nil, parts: parts)
        }
        var timeline = ConversationTimeline()
        _ = timeline.append([message("new", [Self.call("3", "Bash"), Self.result("3")])])
        _ = timeline.prependOlder([
            message("old", [Self.call("1", "Read"), Self.result("1"), Self.call("2", "AskUserQuestion"), Self.result("2", Self.answered)])
        ])
        let runs = timeline.rows.compactMap { row -> ToolRun? in
            if case .item(.toolRun(let run)) = row.entry { run } else { nil }
        }
        let run = try #require(runs.first)
        #expect(run.segments.count == 3)
        #expect(run.segments.last?.id == ToolRun.wholeRunSegmentID)
        #expect(run.segments.first?.id != ToolRun.wholeRunSegmentID)
    }
}
