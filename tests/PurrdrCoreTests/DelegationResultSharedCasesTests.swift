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

    @Test("主機的 delegation 原樣進到委派卡與續跑,不看結果文字", arguments: cases)
    func structuredFieldsDriveTheCard(_ item: SharedCase) throws {
        let objects = try item.messages.map(Self.scrubbed)
        let decoded = try objects.map { object in
            try #require(JournalMessageDecoder.decode(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)))
        }
        let result = try #require(decoded.last?.parts.compactMap { part -> (String?, DelegationResult?)? in
            if case .toolResult(let id, _, _, _, _, let delegation) = part { return (id, delegation) }
            return nil
        }.first)
        let fields = (objects.last?["parts"] as? [[String: Any]])?.first { $0["type"] as? String == "toolResult" }?["delegation"] as? [String: Any]
        // 沒帶 delegation 的案例(非委派工具):app 端也沒有。
        #expect((result.1 == nil) == (fields == nil))
        guard let fields, let delegation = result.1 else { return }
        #expect(delegation.outcome.rawValue == fields["outcome"] as? String)
        #expect(delegation.agentID == fields["agentId"] as? String)
        #expect(delegation.runID == fields["runId"] as? String)
        #expect(delegation.resumedAgentID == fields["resumedAgentId"] as? String)
        #expect(delegation.report == fields["report"] as? String)
        #expect(delegation.tokens == (fields["tokens"] as? NSNumber)?.intValue)
        #expect(delegation.toolUses == (fields["toolUses"] as? NSNumber)?.intValue)
        #expect(delegation.durationMs == (fields["durationMs"] as? NSNumber)?.intValue)

        // 進到對話項目:完成的卡片顯示主機給的報告與用量(結果文字是無關字串,所以不可能是從文字來的)。
        let items = Conversation.items(from: decoded)
        let subagent = items.compactMap { item -> SubagentCard? in
            if case .subagent(let card) = item { return card }
            return nil
        }.first
        if let subagent, delegation.outcome == .completed {
            #expect(subagent.status == .completed || subagent.status == .failed)
            #expect(subagent.result == delegation.report)
            #expect(subagent.tokens == delegation.tokens)
            #expect(subagent.toolCalls == delegation.toolUses)
            #expect(subagent.agentID == delegation.agentID)
        }
        if let subagent, delegation.outcome == .asyncLaunched {
            #expect(subagent.status == .running && subagent.isBackground)
            #expect(subagent.agentID == delegation.agentID)
        }
        let workflow = items.compactMap { item -> WorkflowCard? in
            if case .workflow(let card) = item { return card }
            return nil
        }.first
        if let workflow, delegation.outcome == .workflowLaunched {
            #expect(workflow.status == .running)
            #expect(workflow.runID == delegation.runID)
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

    @Test("舊版主機沒有 delegation:不解析結果文字,卡片依 isError 結束並原文顯示,不誤判成背景啟動")
    func noDelegationMeansNoParsing() throws {
        let call: [String: Any] = ["type": "delegation", "kind": "subagent", "callId": "c1", "title": "d", "isBackground": false]
        let result: [String: Any] = ["type": "toolResult", "callId": "c1", "isError": false,
                                     "text": "Async agent launched successfully.\nagentId: a1b2c3d4"]
        let object: [String: Any] = ["id": "m1", "role": "assistant", "isSidechain": false, "parts": [call, result]]
        let decoded = try #require(JournalMessageDecoder.decode(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)))
        guard case .subagent(let card)? = Conversation.items(from: [decoded]).first else { Issue.record("沒有委派卡"); return }
        #expect(card.status == .completed)
        #expect(card.agentID == nil)
        #expect(card.result?.contains("Async agent launched") == true)
    }
}
