import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Synchronization
import Testing

/// 測試通知失敗寫進診斷檔(#815):只有固定代碼與數值,沒有 stderr 或輸出原文。
@Suite("測試通知失敗的診斷檔記錄")
struct PushTestFailureDiagnosticsTests {
    final class MemorySink: DiagnosticLogStoring, Sendable {
        private let stored = Mutex<[DiagnosticEntry]>([])
        func append(_ entries: [DiagnosticEntry]) { stored.withLock { $0.append(contentsOf: entries) } }
        func exportFile(meta: DiagnosticEntry?) async -> URL? { nil }
        func clear() async {}
        var records: [DiagnosticEventRecord] { stored.withLock { $0 }.compactMap { if case .event(let record) = $0 { record } else { nil } } }
        var lines: [String] { stored.withLock { $0 }.map(DiagnosticLogEncoder.line) }
    }

    @Test("script 非預期 exit code:診斷檔有 reason 與 exit code,不含 stderr")
    func scriptExitCodeReachesTheFile() async throws {
        let sink = MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })

        events.record(PushTestFailureDiagnostic.event(
            for: PushTestNotificationError.scriptFailed(exitCode: 5, stderr: "sed: boom"), elapsed: .seconds(1)))
        await events.flush()

        let record = try #require(sink.records.first)
        #expect(record.category == "push")
        #expect(record.code == "push_test_failed")
        #expect(record.reason == "script_exit")
        #expect(record.value == 5)
        #expect(try !#require(sink.lines.first).contains("boom"))
    }

    @Test("逾時:診斷檔有耗時秒數")
    func deadlineReachesTheFile() async throws {
        let sink = MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })

        events.record(PushTestFailureDiagnostic.event(for: HostCommandError.deadlineExceeded, elapsed: .seconds(20)))
        await events.flush()

        let record = try #require(sink.records.first)
        #expect(record.reason == "deadline_exceeded")
        #expect(record.value == 20)
    }
}
