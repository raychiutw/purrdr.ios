import Foundation
import PurrdrCore
import Testing

/// 共用案例 question-answer-cases.json(purrdr.host#342):app 讀主機給的 outcome 與 answers,不看結果文字。
/// 結果文字刻意放與案例無關的字串,證明 app 的顯示資料只來自結構化欄位。
@Suite("共用案例:提問的結構化答案", .timeLimit(.minutes(1)))
struct QuestionAnswerSharedCasesTests {
    struct SharedCase: Sendable, CustomTestStringConvertible {
        var name: String
        /// 案例的 expected(JSON 文字)。
        var expected: String
        var testDescription: String { name }
    }

    static let cases: [SharedCase] = {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/question-answer-cases.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["cases"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let name = item["name"] as? String, let expected = item["expected"],
                  let json = try? JSONSerialization.data(withJSONObject: expected) else { return nil }
            return SharedCase(name: name, expected: String(decoding: json, as: UTF8.self))
        }
    }()

    @Test("共用案例檔讀得到案例")
    func casesAreLoaded() {
        #expect(Self.cases.count >= 20)
    }

    private static func message(resultFields: [String: Any]) throws -> String {
        let call: [String: Any] = ["type": "toolCall", "id": "c1", "name": "AskUserQuestion", "input": "questions: []"]
        var result: [String: Any] = ["type": "toolResult", "callId": "c1", "text": "(結果文字不該被解析)", "isError": false]
        result.merge(resultFields) { _, new in new }
        let object: [String: Any] = ["id": "m1", "role": "user", "isSidechain": false, "parts": [call, result]]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    @Test("主機的 outcome 與 answers 原樣進到工具步驟", arguments: cases)
    func structuredFieldsReachTheToolStep(_ item: SharedCase) throws {
        let expected = try #require(try JSONSerialization.jsonObject(with: Data(item.expected.utf8)) as? [String: Any])
        let decoded = try #require(JournalMessageDecoder.decode(try Self.message(resultFields: expected)))
        let items = Conversation.items(from: [decoded])
        guard case .toolRun(let run) = items.first, case .call(let call) = run.steps.first?.kind else {
            Issue.record("沒有工具步驟"); return
        }
        let wantsOutcome = expected["outcome"] as? String
        #expect(call.questionResult?.outcome.rawValue == wantsOutcome)
        if wantsOutcome != nil {
            let wanted = (expected["answers"] as? [[String: Any]] ?? []).map {
                QuestionResult.Answer(question: $0["question"] as? String ?? "", selected: $0["selected"] as? [String] ?? [], custom: $0["custom"] as? String)
            }
            #expect(call.questionResult?.answers == wanted)
        }
    }

    @Test("認不得的 outcome 原始值當 unknown,並被唯一診斷入口認出")
    func unrecognizedOutcomeIsUnknownAndReported() throws {
        let decoded = try #require(JournalMessageDecoder.decode(try Self.message(resultFields: ["outcome": "some_future_value"])))
        guard case .toolResult(_, _, _, _, let question?, _) = decoded.parts[1] else { Issue.record("沒有提問結果"); return }
        #expect(question.outcome == .unknown)
        #expect(UnknownInterpretation.kinds(in: [decoded]) == [.questionResult])
    }

    @Test("舊版主機沒有 outcome:不解析結果文字,questionResult 為 nil、原文照留")
    func noOutcomeMeansNoParsing() throws {
        let json = try Self.message(resultFields: ["text": #"User has answered your questions: "Q"="A". You can now continue"#])
        let items = Conversation.items(from: [try #require(JournalMessageDecoder.decode(json))])
        guard case .toolRun(let run) = items.first, case .call(let call) = run.steps.first?.kind else {
            Issue.record("沒有工具步驟"); return
        }
        #expect(call.questionResult == nil)
        #expect(call.result?.contains("answered your questions") == true)
    }
}
