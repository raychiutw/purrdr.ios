import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 對話紀錄的 subagent、workflow、委派經主機連線的型別化操作(#595),換成記憶體傳輸(#776)。
@Suite("上層呼叫端改用型別化操作(對話紀錄)", .timeLimit(.minutes(1)))
struct TypedTranscriptCallerMigrationTests {
    static let folder = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000001"
    static let path = folder + ".jsonl"

    private static func connection(over service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    @Test("TranscriptReader 的 subagent 定位經 transcript.subagent,回主機給的路徑")
    func subagentLocatedThroughHost() async throws {
        let subagentPath = Self.folder + "/subagents/agent-1.jsonl"
        let service = InMemoryHostService { message in
            guard case .transcriptSubagent(let request) = message else { return [] }
            return [.transcriptSubagentResult(.init(requestId: request.requestId, path: subagentPath))]
        }

        let located = try await TranscriptReader(connection: Self.connection(over: service))
            .locateSubagent(sessionFolder: Self.folder, callID: "toolu_1")

        #expect(located == subagentPath)
        guard case .transcriptSubagent(let request) = service.requests.first else {
            Issue.record("預期送出 transcript.subagent")
            return
        }
        #expect(request.callId == "toolu_1")
    }

    @Test("HTTPS 直接回型別化的委派與 workflow(checksum 相同沒有內容)")
    func httpsTypedDelegationAndWorkflow() async throws {
        let service = InMemoryHostService(features: ["conversation_channel"]) { message in
            switch message {
            case .transcriptDelegation(let request):
                [.transcriptDelegationResult(.init(
                    requestId: request.requestId, checksum: "d1", records: [.init(length: 13, text: #"{"uuid":"a3"}"#)]))]
            case .transcriptWorkflowRun(let request):
                [.transcriptWorkflowRunResult(.init(requestId: request.requestId, kind: .journal, checksum: "c1"))]
            default: []
            }
        }
        let connection = Self.connection(over: service)

        let delegation = try await connection.readDelegationLines(path: Self.path, callID: "toolu_1", agentID: "a1", knownChecksum: nil)
        let same = try await connection.readDelegationLines(path: Self.path, callID: "toolu_1", agentID: "a1", knownChecksum: "d1")
        let workflow = try await connection.readWorkflow(sessionFolder: Self.folder, runID: "run_1", knownChecksum: "c1")

        #expect(delegation == DelegationRead(checksum: "d1", lines: [#"{"uuid":"a3"}"#]))
        #expect(same == DelegationRead(checksum: "d1", lines: nil))
        #expect(workflow == .unchanged)
    }
}
