import Foundation
import PurrdrCore
import Testing

/// 共用案例 question-answer-cases.json(purrdr.host#342):app 讀主機給的 outcome 與 answers,不看結果文字。
/// 結果文字刻意放與案例無關的字串,證明 app 的顯示資料只來自結構化欄位。
@Suite("共用案例:提問的結構化答案", .timeLimit(.minutes(1)))
struct QuestionAnswerSharedCasesTests {
    private static func cases() throws -> [[String: Any]] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/question-answer-cases.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(root["cases"] as? [[String: Any]])
    }

    private static func message(resultFields: [String: Any]) throws -> String {
        let call: [String: Any] = ["type": "toolCall", "id": "c1", "name": "AskUserQuestion", "input": "questions: []"]
        var result: [String: Any] = ["type": "toolResult", "callId": "c1", "text": "(結果文字不該被解析)", "isError": false]
        result.merge(resultFields) { _, new in new }
        let object: [String: Any] = ["id": "m1", "role": "user", "isSidechain": false, "parts": [call, result]]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    @Test("每個案例:主機的 outcome 與 answers 原樣進到工具步驟")
    func structuredFieldsReachTheToolStep() throws {
        var failures: [String] = []
        for item in try Self.cases() {
            let name = item["name"] as? String ?? ""
            let expected = item["expected"] as? [String: Any] ?? [:]
            let json = try Self.message(resultFields: expected)
            let decoded = try #require(JournalMessageDecoder.decode(json))
            let items = Conversation.items(from: [decoded])
            let calls = items.compactMap { item -> ToolCallStep? in
                guard case .toolRun(let run) = item, case .call(let call) = run.steps.first?.kind else { return nil }
                return call
            }
            guard let call = calls.first else { failures.append("沒有工具步驟:\(name)"); continue }
            let wantsOutcome = expected["outcome"] as? String
            if call.questionResult?.outcome.rawValue != wantsOutcome { failures.append("outcome:\(name)") }
            let wanted = (expected["answers"] as? [[String: Any]] ?? []).map {
                QuestionResult.Answer(question: $0["question"] as? String ?? "", selected: $0["selected"] as? [String] ?? [], custom: $0["custom"] as? String)
            }
            if wantsOutcome != nil, call.questionResult?.answers != wanted { failures.append("answers:\(name)") }
        }
        #expect(failures.isEmpty, "\(failures)")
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
