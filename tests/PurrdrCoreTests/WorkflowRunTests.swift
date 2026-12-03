import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// SSH 直連讀 workflow 檔(行為規格 §4.6、R-W03):App 不解析，回原文(解析由主機服務的 `transcript.workflow_run` 負責)。
///
/// 作者 Mac 上沒有任何 `Workflow` 工具的紀錄(找過所有 `~/.claude/projects`),所以 `Fixtures/claude-code/workflow/`
/// 依行為規格 §4.6 描述的欄位寫成，不是錄製的(見 `Fixtures/README.md`)。
@Suite("Workflow run")
struct WorkflowRunTests {
    static let runFile = Fixtures.workflowFile("run.json")

    // MARK: - 主機讀取

    static let session = ".claude/projects/-Users-demo-Projects-ledger/00000000-0000-0000-0000-000000000002"

    static func folder(_ shell: LocalShellHost) -> String {
        shell.home.appending(path: session).path(percentEncoded: false)
    }

    @Test("讀取：執行中只有 journal → 讀 journal;run 檔出現後(結束時才寫)讀 run 檔")
    func readsJournalThenRunFile() async throws {
        let shell = try LocalShellHost.temporary()
        try shell.write(Fixtures.workflowFile("journal.jsonl"), to: "\(Self.session)/subagents/workflows/wf_demo01/journal.jsonl")
        let reader = TranscriptReader(channel: shell)

        guard case .unrecognized(let journalChecksum, let journalText) = try await reader.readWorkflow(sessionFolder: Self.folder(shell), runID: "wf_demo01", knownChecksum: nil) else {
            Issue.record("應讀到 journal 原文")
            return
        }
        #expect(journalChecksum.hasPrefix("journal "))
        #expect(journalText.split(separator: "\n").count == 7)

        try shell.write(Self.runFile, to: "\(Self.session)/workflows/wf_demo01.json")
        guard case .unrecognized(let runChecksum, let runText) = try await reader.readWorkflow(sessionFolder: Self.folder(shell), runID: "wf_demo01", knownChecksum: nil) else {
            Issue.record("應讀到 run 檔原文")
            return
        }
        #expect(runChecksum.hasPrefix("run "))
        #expect(Data(runText.utf8) == Self.runFile)
    }

    @Test("checksum 與上次相同就不傳內容;變了才傳")
    func unchangedChecksumSkipsContent() async throws {
        let shell = try LocalShellHost.temporary()
        try shell.write(Fixtures.workflowFile("journal.jsonl"), to: "\(Self.session)/subagents/workflows/wf_demo01/journal.jsonl")
        let reader = TranscriptReader(channel: shell)
        guard case .unrecognized(let checksum, _) = try await reader.readWorkflow(sessionFolder: Self.folder(shell), runID: "wf_demo01", knownChecksum: nil) else {
            Issue.record("應讀到 journal")
            return
        }

        #expect(try await reader.readWorkflow(sessionFolder: Self.folder(shell), runID: "wf_demo01", knownChecksum: checksum) == .unchanged)

        try shell.append(Data("{\"type\":\"launched\"}\n".utf8), to: "\(Self.session)/subagents/workflows/wf_demo01/journal.jsonl")
        guard case .unrecognized(let next, _) = try await reader.readWorkflow(sessionFolder: Self.folder(shell), runID: "wf_demo01", knownChecksum: checksum) else {
            Issue.record("內容變了應重讀")
            return
        }
        #expect(next != checksum)
    }

    @Test("兩個都還沒有是「缺席」;run id 不安全就拒絕")
    func absentAndUnsafe() async throws {
        let shell = try LocalShellHost.temporary()
        let reader = TranscriptReader(channel: shell)

        await #expect(throws: TranscriptReadError.absent) {
            try await reader.readWorkflow(sessionFolder: Self.folder(shell), runID: "wf_demo01", knownChecksum: nil)
        }
        await #expect(throws: TranscriptReadError.invalidReference) {
            try await reader.readWorkflow(sessionFolder: Self.folder(shell), runID: "../wf", knownChecksum: nil)
        }
    }
}
