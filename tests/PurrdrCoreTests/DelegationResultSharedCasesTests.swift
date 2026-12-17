import Foundation
import PurrdrCore
import Testing

/// 共用案例 claude-transcript-cases.json 的「委派結果(#343)」(purrdr.host#343):
/// app 只讀主機給的 `delegation`,不看結果文字。結果文字刻意換成與案例無關的字串,證明卡片資料只來自結構化欄位。
@Suite("共用案例:委派結果的結構化資訊", .timeLimit(.minutes(1)))
struct DelegationResultSharedCasesTests {
    struct SharedCase: Sendable, CustomTestStringConvertible {
        var name: String
        /// 案例期望的訊息(JSON 文字,依序)。
        var messages: [String]
        var testDescription: String { name }
    }

    static let cases: [SharedCase] = {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/claude-transcript-cases.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["cases"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let name = item["name"] as? String, name.hasPrefix("委派結果(#343)"),
                  let messages = item["messages"] as? [Any] else { return nil }
            let texts = messages.compactMap { try? JSONSerialization.data(withJSONObject: $0) }.map { String(decoding: $0, as: UTF8.self) }
            return SharedCase(name: name, messages: texts)
        }
    }()

    @Test("共用案例檔讀得到委派結果案例")
    func casesAreLoaded() {
        #expect(Self.cases.count >= 10)
    }

    /// 把案例裡 toolResult 的文字換成無關字串,其餘照主機給的。
    private static func scrubbed(_ json: String) throws -> [String: Any] {
        var object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        object["parts"] = (object["parts"] as? [[String: Any]] ?? []).map { part in
            var part = part
            if part["type"] as? String == "toolResult" { part["text"] = "(結果文字不該被解析)" }
            return part
        }
        return object
    }

    /// 案例的呼叫種類:委派卡(subagent／workflow)或一般工具呼叫(SendMessage、Bash、Read…)。
    enum CallKind: Equatable {
        case subagentCard, workflowCard, tool(String)
    }

    private static func callKind(of message: [String: Any]) throws -> CallKind {
        let call = try #require((message["parts"] as? [[String: Any]])?.first { $0["type"] as? String != "toolResult" }, "案例沒有呼叫片段")
        switch call["type"] as? String {
        case "delegation": return call["kind"] as? String == "workflow" ? .workflowCard : .subagentCard
        case "toolCall": return .tool(try #require(call["name"] as? String))
        default: throw ExpectationFailed("案例的呼叫片段種類不認得:\(call["type"] ?? "nil")")
        }
    }

    struct ExpectationFailed: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    @Test("每個案例都有明確預期:主機的 delegation 原樣進到卡片或工具步驟,不看結果文字", arguments: cases)
    func structuredFieldsDriveTheCard(_ item: SharedCase) throws {
        let objects = try item.messages.map(Self.scrubbed)
        let decoded = try objects.map { object in
            try #require(JournalMessageDecoder.decode(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)))
        }
        let kind = try Self.callKind(of: try #require(objects.first))
        let resultPart = try #require((objects.last?["parts"] as? [[String: Any]])?.first { $0["type"] as? String == "toolResult" })
        let fields = resultPart["delegation"] as? [String: Any]
        let items = Conversation.items(from: decoded)

        guard let fields else {
            // 非委派工具:沒有 delegation,結果留在一般工具步驟,不長出委派卡。
            guard case .tool = kind, case .toolRun(let run) = try #require(items.first), case .call(let call) = try #require(run.steps.first).kind else {
                Issue.record("沒有 delegation 的案例應是一般工具步驟:\(item.name)"); return
            }
            #expect(items.count == 1)
            #expect(call.result == "(結果文字不該被解析)")
            return
        }

        let outcome = try #require(fields["outcome"] as? String)
        let report = fields["report"] as? String
        let tokens = (fields["tokens"] as? NSNumber)?.intValue
        let toolUses = (fields["toolUses"] as? NSNumber)?.intValue
        let first = try #require(items.first)
        switch (kind, outcome) {
        case (.subagentCard, "async_launched"):
            guard case .subagent(let card) = first else { throw ExpectationFailed("應是 subagent 卡:\(item.name)") }
            #expect(card.status == .running && card.isBackground)
            #expect(card.agentID == fields["agentId"] as? String)
        case (.workflowCard, "workflow_launched"):
            guard case .workflow(let card) = first else { throw ExpectationFailed("應是 workflow 卡:\(item.name)") }
            #expect(card.status == .running)
            #expect(card.runID == fields["runId"] as? String)
        case (.subagentCard, "completed"):
            guard case .subagent(let card) = first else { throw ExpectationFailed("應是 subagent 卡:\(item.name)") }
            #expect(card.status == (resultPart["isError"] as? Bool == true ? .failed : .completed))
            #expect(card.result == report)
            #expect(card.tokens == tokens)
            #expect(card.toolCalls == toolUses)
            #expect(card.agentID == fields["agentId"] as? String)
        case (.workflowCard, "completed"):
            guard case .workflow(let card) = first else { throw ExpectationFailed("應是 workflow 卡:\(item.name)") }
            #expect(card.status == .completed)
            #expect(card.result == report)
        case (.subagentCard, "unknown"):
            guard case .subagent(let card) = first else { throw ExpectationFailed("應是 subagent 卡:\(item.name)") }
            #expect(card.status == .unreported)
            #expect(card.agentID == nil)
            #expect(card.result == "(結果文字不該被解析)".trimmingCharacters(in: .whitespacesAndNewlines))
        case (.workflowCard, "unknown"):
            guard case .workflow(let card) = first else { throw ExpectationFailed("應是 workflow 卡:\(item.name)") }
            #expect(card.status == .unreported)
            #expect(card.runID == nil)
        case (.tool("SendMessage"), "resumed"), (.tool("SendMessage"), "unknown"):
            // 續跑只在有對應卡片時才影響卡片(DelegationCardTests);這裡守解碼:結構化欄位原樣在片段上。
            guard case .toolResult(_, _, _, _, _, let delegation?) = try #require(decoded.last?.parts.first(where: { if case .toolResult = $0 { true } else { false } })) else {
                throw ExpectationFailed("SendMessage 的結果沒有 delegation:\(item.name)")
            }
            #expect(delegation.outcome.rawValue == outcome)
            #expect(delegation.resumedAgentID == fields["resumedAgentId"] as? String)
        default:
            throw ExpectationFailed("案例沒有對應的預期(新增案例時要補):\(item.name) 呼叫 \(kind) outcome \(outcome)")
        }
    }

    @Test("認不得的 outcome 原始值當 unknown,並被唯一診斷入口認出")
    func unrecognizedOutcomeIsUnknownAndReported() throws {
        let part: [String: Any] = ["type": "toolResult", "callId": "c1", "text": "x", "isError": false, "delegation": ["outcome": "some_future_value"]]
        let object: [String: Any] = ["id": "m1", "role": "user", "isSidechain": false, "parts": [part]]
        let decoded = try #require(JournalMessageDecoder.decode(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)))
        guard case .toolResult(_, _, _, _, _, let delegation?) = decoded.parts[0] else { Issue.record("沒有委派結果"); return }
        #expect(delegation.outcome == .unknown)
        #expect(UnknownInterpretation.kinds(in: [decoded]) == [.delegationResult])
    }

    @Test("舊版主機沒有 delegation:不解析結果文字,背景啟動的結果不顯示成已完成,原文照留,也不誤判成背景啟動")
    func noDelegationMeansNoParsing() throws {
        let call: [String: Any] = ["type": "delegation", "kind": "subagent", "callId": "c1", "title": "d", "isBackground": false]
        let result: [String: Any] = ["type": "toolResult", "callId": "c1", "isError": false,
                                     "text": "Async agent launched successfully.\nagentId: a1b2c3d4"]
        let object: [String: Any] = ["id": "m1", "role": "assistant", "isSidechain": false, "parts": [call, result]]
        let decoded = try #require(JournalMessageDecoder.decode(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)))
        guard case .subagent(let card)? = Conversation.items(from: [decoded]).first else { Issue.record("沒有委派卡"); return }
        #expect(card.status == .unreported)
        #expect(card.status != .completed)
        #expect(card.agentID == nil)
        #expect(card.result?.contains("Async agent launched") == true)
    }

    @Test("舊版主機的錯誤結果仍是失敗(isError 是事實,不是從文字猜的)")
    func errorWithoutDelegationFails() throws {
        let call: [String: Any] = ["type": "delegation", "kind": "workflow", "callId": "c1", "title": "w", "isBackground": true]
        let result: [String: Any] = ["type": "toolResult", "callId": "c1", "isError": true, "text": "boom"]
        let object: [String: Any] = ["id": "m1", "role": "assistant", "isSidechain": false, "parts": [call, result]]
        let decoded = try #require(JournalMessageDecoder.decode(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)))
        guard case .workflow(let card)? = Conversation.items(from: [decoded]).first else { Issue.record("沒有 workflow 卡"); return }
        #expect(card.status == .failed)
    }
}
