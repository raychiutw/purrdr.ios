import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 主機的判讀 app 看不懂(unknown)時記診斷(spec #1401):只記類別與 Agent 種類,同一次對話同類只記一次。
@Suite("看不懂的判讀記進診斷")
@MainActor
struct UnknownInterpretationDiagnosticsTests {
    private func message(_ outcome: QuestionResult.Outcome, text: String = "SECRET-ANSWER-TEXT") -> TranscriptMessage {
        TranscriptMessage(
            id: UUID().uuidString, role: .user, date: nil, isSidechain: false,
            parts: [.toolResult(callID: "c", text: text, isError: false, source: nil, question: QuestionResult(outcome: outcome))])
    }

    private func delegationMessage(_ outcome: DelegationResult.Outcome) -> TranscriptMessage {
        TranscriptMessage(
            id: UUID().uuidString, role: .user, date: nil, isSidechain: false,
            parts: [.toolResult(callID: "c", text: "SECRET-REPORT", isError: false, delegation: DelegationResult(outcome: outcome))])
    }

    private func run(_ batches: [[TranscriptMessage]]) async -> PushTestFailureDiagnosticsTests.MemorySink {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        for batch in batches { reporter.note(batch, agent: "claude", to: events) }
        await events.flush()
        return sink
    }

    @Test("unknown 記一筆:類別與 Agent 種類,不含內容")
    func unknownIsRecordedWithoutContent() async throws {
        let sink = await run([[message(.unknown)]])
        let record = try #require(sink.records.first)
        #expect(sink.records.count == 1)
        #expect(record.category == "interpretation")
        #expect(record.code == "interpretation_unknown")
        #expect(record.reason == "question_result:claude")
        #expect(try !#require(sink.lines.first).contains("SECRET-ANSWER-TEXT"))
    }

    @Test("正常的判讀值不記")
    func knownValuesAreNotRecorded() async {
        let sink = await run([[message(.answered), message(.declined), message(.discuss)]])
        #expect(sink.records.isEmpty)
    }

    @Test("同一次對話同類只記一次")
    func recordedOncePerConversation() async {
        let sink = await run([[message(.unknown)], [message(.unknown)]])
        #expect(sink.records.count == 1)
    }

    @Test("委派結果 unknown 記一筆 delegation_result,正常的值不記")
    func unknownDelegationIsRecorded() async throws {
        let sink = await run([[delegationMessage(.unknown), delegationMessage(.completed), delegationMessage(.resumed)]])
        let record = try #require(sink.records.first)
        #expect(sink.records.count == 1)
        #expect(record.reason == "delegation_result:claude")
        #expect(try !#require(sink.lines.first).contains("SECRET-REPORT"))
    }

    private func controls(model: ReportedControl) -> ReportedAgentControls {
        ReportedAgentControls(
            model: model, effort: .value("medium"), permissionMode: .value("plan"),
            permissionModeOptions: ["normal", "acceptEdits", "plan"])
    }

    @Test("Agent 控制有 unknown:記 agent_controls 類別與 Agent 種類,不含值;同一次對話只記一次")
    func unknownControlsAreRecordedOnce() async throws {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        reporter.note(controls(model: ReportedControl(state: .unknown)), agent: "claude", to: events)
        reporter.note(controls(model: ReportedControl(state: .unknown)), agent: "claude", to: events)
        await events.flush()

        #expect(sink.records.count == 1)
        #expect(try #require(sink.records.first).reason == "agent_controls:claude")
    }

    @Test("畫面判讀有 unknown:各記 live_preview、suggestion 類別與 Agent 種類,不含內容;同一次對話只記一次")
    func unknownScreenStateIsRecordedOnce() async throws {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        let state = ReportedScreenState(agent: "claude", livePreview: .unknown, suggestion: .unknown)
        reporter.note(state, agent: "claude", to: events)
        reporter.note(state, agent: "claude", to: events)
        reporter.note(ReportedScreenState(livePreview: .text("SECRET-PREVIEW"), suggestion: .unsupported), agent: "codex", to: events)
        await events.flush()

        #expect(sink.records.compactMap(\.reason).sorted() == ["live_preview:claude", "suggestion:claude"])
        #expect(sink.lines.allSatisfy { !$0.contains("SECRET-PREVIEW") })
    }

    @Test("Antigravity 預覽恆為 unknown:第二輪不再記(同類別同 Agent)")
    func perpetualUnknownPreviewDoesNotFloodEvents() async {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        let state = ReportedScreenState(agent: "agy", livePreview: .unknown)
        reporter.note(state, agent: "agy", to: events)
        reporter.note(state, agent: "agy", to: events)
        await events.flush()

        #expect(sink.records.count == 1)
    }

    @Test("Agent 控制都讀得到(或 unsupported)不記")
    func knownControlsAreNotRecorded() async {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        reporter.note(controls(model: .value("claude-opus-5-5")), agent: "claude", to: events)
        reporter.note(.codex(), agent: "codex", to: events)
        await events.flush()

        #expect(sink.records.isEmpty)
    }

    @Test("上傳清單 unknown:記 upload_list 類別與 Agent 種類,不含路徑或文字")
    func unknownUploadListIsRecorded() async throws {
        let sink = await run([[TranscriptMessage(
            id: "u", role: .user, date: nil, parts: [.text("SECRET-PATH-TEXT")], uploads: UploadList(state: .unknown))]])
        #expect(sink.records.count == 1)
        #expect(try #require(sink.records.first).reason == "upload_list:claude")
        #expect(try !#require(sink.lines.first).contains("SECRET-PATH-TEXT"))
    }

    @Test("核准預覽 unknown:記 approval_preview 類別;found 與沒帶(舊版主機)不記")
    func unknownApprovalPreviewIsRecorded() async throws {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        func permission(_ preview: HostServiceProtocol.ApprovalPreview?) -> HostServiceProtocol.PermissionContent {
            .init(toolName: "apply_patch", toolInputJson: "SECRET-INPUT", options: [], preview: preview)
        }
        reporter.note(permission(nil), agent: "codex", to: events)
        reporter.note(permission(.init(state: .found, kind: .raw, text: "x")), agent: "codex", to: events)
        reporter.note(permission(.init(state: .unknown, kind: .raw, text: "SECRET-INPUT")), agent: "codex", to: events)
        await events.flush()
        #expect(sink.records.count == 1)
        #expect(try #require(sink.records.first).reason == "approval_preview:codex")
        #expect(try !#require(sink.lines.first).contains("SECRET-INPUT"))
    }

    @Test("核准預覽是較新主機才有的值(unrecognized):當 unknown 記 approval_preview")
    func unrecognizedApprovalPreviewIsRecorded() async throws {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        let preview = try JSONDecoder().decode(HostServiceProtocol.ApprovalPreview.self, from: Data(#"{"state":"from_the_future"}"#.utf8))
        reporter.note(.init(toolName: "x", toolInputJson: "{}", options: [], preview: preview), agent: "codex", to: events)
        await events.flush()
        #expect(sink.records.map(\.reason) == ["approval_preview:codex"])
    }

    @Test("核准的完整程度是不認得的值:記自己的類別 approval_completeness")
    func unrecognizedCompletenessIsRecorded() async {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        reporter.note(.init(toolName: "x", toolInputJson: "{}", options: [], completeness: .unrecognized), agent: "codex", to: events)
        await events.flush()
        #expect(sink.records.map(\.reason) == ["approval_completeness:codex"])
    }

    @Test("上傳清單是較新主機才有的 state:當 unknown 記 upload_list,不是悄悄當作沒有")
    func unrecognizedUploadStateIsRecorded() async throws {
        let json = #"{"id":"u","role":"user","parts":[{"type":"text","text":"SECRET-TEXT"}],"uploads":{"state":"from_the_future"}}"#
        let message = try #require(JournalMessageDecoder.decode(json))
        #expect(message.uploads?.state == .unknown)
        let sink = await run([[message]])
        #expect(sink.records.map(\.reason) == ["upload_list:claude"])
    }
}
