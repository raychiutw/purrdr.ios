import Foundation
import PurrdrCore
import Testing

/// 共用案例(conversation-state-cases、workflow-cases):app 解碼主機結果後與案例期望一致(取代 #782 對 Swift 解析器的一致性閘門)。
/// 以「解碼再編碼等於原 JSON」確認 app 的型別沒有漏欄位、也沒有多出欄位。
@Suite("共用案例:app 解碼主機的聊天通道結果", .timeLimit(.minutes(1)))
struct ConversationSharedCasesTests {
    private static func load(_ file: String) throws -> [String: Any] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/\(file)")
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private static func cases(_ file: String, _ key: String) throws -> [[String: Any]] {
        try #require(load(file)[key] as? [[String: Any]])
    }

    /// 解碼成 `T` 再編碼,與原 JSON 一致(以排序後的 JSON 文字比)。
    private static func roundTripped<T: Codable>(_ type: T.Type, _ object: Any) throws -> (decoded: T, same: Bool) {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let decoded = try JSONDecoder().decode(T.self, from: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let reencoded = try JSONSerialization.jsonObject(with: encoder.encode(decoded))
        let same = (reencoded as? NSObject)?.isEqual(try JSONSerialization.jsonObject(with: data)) ?? false
        return (decoded, same)
    }

    @Test("metadata 與進度:每個案例的期望都能解成 ConversationMetadata／ConversationProgress 且不漏欄位")
    func metadataAndProgressDecode() throws {
        let facts = try Self.cases("conversation-state-cases.json", "facts")
        #expect(facts.count >= 10)
        var failures: [String] = []
        for fact in facts {
            let name = fact["name"] as? String ?? ""
            if let metadata = fact["metadata"], !(metadata is NSNull) {
                if try !Self.roundTripped(HostServiceProtocol.ConversationMetadata.self, metadata).same { failures.append("metadata:\(name)") }
            }
            if let progress = fact["progress"], !(progress is NSNull) {
                if try !Self.roundTripped(HostServiceProtocol.ConversationProgress.self, progress).same { failures.append("progress:\(name)") }
            }
        }
        #expect(failures.isEmpty, "不一致:\(failures)")
    }

    @Test("進度:權限模式與曾出現的模式依案例順序解出")
    func permissionModesKeepOrder() throws {
        let facts = try Self.cases("conversation-state-cases.json", "facts")
        let progress = try #require(facts.compactMap { $0["progress"] as? [String: Any] }.first { $0["observed_permission_modes"] != nil })
        let decoded = try Self.roundTripped(HostServiceProtocol.ConversationProgress.self, progress).decoded
        #expect(decoded.permissionMode == progress["permission_mode"] as? String)
        #expect(decoded.observedPermissionModes == progress["observed_permission_modes"] as? [String])
    }

    @Test("列表預覽:每個案例的期望都能解成預覽的 text、date、is_from_user")
    func previewExpectationsDecode() throws {
        let previews = try Self.cases("conversation-state-cases.json", "preview")
        #expect(previews.count >= 5)
        var decodedCount = 0
        for preview in previews {
            guard let expected = preview["expected"] as? [String: Any] else { continue }
            let wire: [String: Any] = ["key": "k", "change": "whole", "version": "v"].merging(expected) { _, new in new }
            let decoded = try Self.roundTripped(HostServiceProtocol.ConversationPreview.self, wire)
            #expect(decoded.same, "不一致:\(preview["name"] ?? "")")
            #expect(decoded.decoded.text == expected["text"] as? String)
            #expect(decoded.decoded.date == expected["date"] as? String)
            #expect(decoded.decoded.isFromUser == expected["is_from_user"] as? Bool)
            decodedCount += 1
        }
        #expect(decodedCount >= 5)
    }

    @Test("離開摘要:每個案例的輪數與工作分鐘能解成 ConversationAwayResult")
    func awayExpectationsDecode() throws {
        let aways = try Self.cases("conversation-state-cases.json", "away")
        #expect(aways.count >= 3)
        for away in aways {
            let wire: [String: Any] = ["request_id": "r", "turns": away["turns"] as Any, "work_minutes": away["work_minutes"] as Any]
            let decoded = try Self.roundTripped(HostServiceProtocol.ConversationAwayResult.self, wire)
            #expect(decoded.same, "不一致:\(away["name"] ?? "")")
            #expect(decoded.decoded.turns == away["turns"] as? Int)
            #expect(decoded.decoded.workMinutes == away["work_minutes"] as? Int)
        }
    }

    @Test("workflow:每個案例的 run 都能解成 WorkflowRun 且不漏欄位;認不得(null)的案例回原文")
    func workflowRunsDecode() throws {
        let cases = try Self.cases("workflow-cases.json", "cases")
        #expect(cases.count >= 30)
        var decodedRuns = 0
        var unrecognized = 0
        var failures: [String] = []
        for workflowCase in cases {
            let name = workflowCase["name"] as? String ?? ""
            guard let run = workflowCase["run"], !(run is NSNull) else {
                unrecognized += 1
                continue
            }
            if try !Self.roundTripped(HostServiceProtocol.WorkflowRun.self, run).same { failures.append(name) }
            decodedRuns += 1
        }
        #expect(failures.isEmpty, "不一致:\(failures)")
        #expect(decodedRuns > 0)
        #expect(unrecognized > 0, "至少要有認不得的案例(主機帶 content 原文)")
    }
    @Test("workflow:每個案例經 WorkflowRead 轉成 app 的 WorkflowRun(欄位逐一相同)，認不得的案例是原文")
    func workflowCasesMapToWorkflowRead() throws {
        var failures: [String] = []
        for workflowCase in try Self.cases("workflow-cases.json", "cases") {
            let name = workflowCase["name"] as? String ?? ""
            let content = workflowCase["content"] as? String ?? ""
            let kind: HostServiceProtocol.TranscriptWorkflowKind = workflowCase["source"] as? String == "journal" ? .journal : .run
            guard let expected = workflowCase["run"] as? [String: Any] else {
                let result = HostServiceProtocol.TranscriptWorkflowRunResult(requestId: "r", kind: kind, checksum: "c1", content: content)
                if try WorkflowRead(result, knownChecksum: nil) != .unrecognized(checksum: "c1", content: content) { failures.append("raw:\(name)") }
                continue
            }
            let host = try Self.roundTripped(HostServiceProtocol.WorkflowRun.self, expected).decoded
            let result = HostServiceProtocol.TranscriptWorkflowRunResult(requestId: "r", kind: kind, checksum: "c1", run: host)
            guard case .run(let checksum, let run) = try WorkflowRead(result, knownChecksum: nil), checksum == "c1" else {
                failures.append("run:\(name)")
                continue
            }
            let phases = expected["phases"] as? [[String: Any]] ?? []
            let agentCounts = phases.map { ($0["agents"] as? [Any])?.count ?? 0 }
            let titles: [String] = phases.map { $0["title"] as? String ?? "" }
            let details: [String?] = phases.map { $0["detail"] as? String }
            let scalarsSame = run.name == expected["name"] as? String
                && run.summary == expected["summary"] as? String
                && run.isRunning == expected["is_running"] as? Bool
            let numbersSame = run.durationMs == expected["duration_ms"] as? Int
                && run.agentCount == expected["agent_count"] as? Int
                && run.totalTokens == expected["total_tokens"] as? Int
            let logsSame = run.logs == (expected["logs"] as? [String] ?? [])
            let phasesSame = run.phases.map(\.title) == titles && run.phases.map(\.detail) == details
                && run.phases.map { $0.agents.count } == agentCounts
            if !(scalarsSame && numbersSame && logsSame && phasesSame) { failures.append("fields:\(name)") }
            let agents = phases.flatMap { $0["agents"] as? [[String: Any]] ?? [] }
            let expectedStates = agents.map { $0["state"] as? String ?? "" }
            if run.agents.map(\.state.rawValue) != expectedStates { failures.append("states:\(name)") }
            if run.agents.map(\.activity) != agents.map({ $0["activity"] as? String }) { failures.append("activity:\(name)") }
        }
        #expect(failures.isEmpty, "不一致:\(failures)")
    }

    @Test("workflow:checksum 與已知的相同時是 unchanged(主機不回 run 與 content)")
    func workflowSameChecksumIsUnchanged() throws {
        let result = HostServiceProtocol.TranscriptWorkflowRunResult(requestId: "r", kind: .journal, checksum: "c1")
        #expect(try WorkflowRead(result, knownChecksum: "c1") == .unchanged)
    }

    @Test("workflow:checksum 變了卻沒有 run 也沒有 content 是讀取中檔案改變")
    func workflowEmptyChangedResultThrows() {
        let result = HostServiceProtocol.TranscriptWorkflowRunResult(requestId: "r", kind: .journal, checksum: "c2")
        #expect(throws: TranscriptReadError.changed) { _ = try WorkflowRead(result, knownChecksum: "c1") }
    }
}
