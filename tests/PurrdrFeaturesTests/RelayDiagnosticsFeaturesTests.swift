import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing
@testable import PurrdrFeatures

/// 中繼模式的診斷(#1211)在 Features 這一層:事件對應到診斷檔的固定欄位、啟用流程各階段、主機連線狀態。只記固定代碼與數字。
@MainActor
@Suite("中繼診斷:對應、啟用流程、主機狀態", .timeLimit(.minutes(1)))
struct RelayDiagnosticsFeaturesTests {
    final class Recorder: Sendable {
        private let stored = Mutex<[RelayDiagnosticEvent]>([])
        var events: [RelayDiagnosticEvent] { stored.withLock { $0 } }
        var codes: [String] { events.map(\.code) }
        func context() -> RelayDiagnosticsContext {
            RelayDiagnosticsContext { [self] event in stored.withLock { $0.append(event) } }
        }
        func first(_ code: String) -> RelayDiagnosticEvent? { events.first { $0.code == code } }
    }

    // MARK: - 對應到診斷檔

    @Test("中繼事件寫進診斷檔:category relay、代碼、階段、原因、連線序號、毫秒與數字欄位;主機只有匿名序號")
    func eventIsRecordedWithFixedFields() async {
        let sink = RecordingDiagnosticSink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in }, clock: { Date(timeIntervalSince1970: 1_800_000_000) })
        let keyHash = String(repeating: "ab", count: 32)
        events.record(RelayConnectionLog.diagnosticEvent(
            RelayDiagnosticEvent("closed", reason: "replaced", wire: 2, value: 1500, fields: ["live": 0, "code": 4000]), host: keyHash))
        await events.flush()

        let records = sink.entries.compactMap { if case .event(let record) = $0 { record } else { nil } }
        #expect(records == [
            DiagnosticEventRecord(
                at: Date(timeIntervalSince1970: 1_800_000_000), category: "relay", code: "closed", reason: "replaced", host: 1, dial: 2,
                value: 1500, fields: ["live": 0, "code": 4000])
        ])
        let line = DiagnosticLogEncoder.line(.event(records[0]))
        #expect(!line.contains(keyHash))
        #expect(line.contains("\"category\":\"relay\""))
        #expect(line.contains("\"fields\":{"))
    }

    // MARK: - 啟用流程

    static let address = RelayAddress(keyHash: String(repeating: "ab", count: 32), hostPublicKey: String(repeating: "cd", count: 32))!

    struct Failure: Error {}

    final class SeenBox: Sendable {
        private let stored = Mutex<[HostUpdates.Diagnostic]>([])
        var items: [HostUpdates.Diagnostic] { stored.withLock { $0 } }
        func append(_ item: HostUpdates.Diagnostic) { stored.withLock { $0.append(item) } }
    }

    final class Knobs: @unchecked Sendable {
        var enrollError: (any Error)?
        var verifyError: (any Error)?
        var saveError: (any Error)?
        var verifyHangs = false
    }

    private func makeModel(_ knobs: Knobs, recorder: Recorder, available: Bool = true, deadline: Duration = .seconds(30)) throws -> RelayActivationModel {
        RelayActivationModel(
            host: HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net"))),
            availability: .canActivate, isAvailable: { available }, isReadOnly: { false },
            enroll: { _ in
                if let error = knobs.enrollError { throw error }
                return Self.address
            },
            verify: { _ in
                if knobs.verifyHangs { try await suspendUntilCancelled() }
                if let error = knobs.verifyError { throw error }
            },
            save: { _ in if let error = knobs.saveError { throw error } },
            discard: { _ in }, verifyDeadline: deadline, diagnostics: recorder.context())
    }

    @Test("啟用成功:依序記開始、登錄、連線測試、儲存、完成(毫秒)")
    func activationSuccessSequence() async throws {
        let recorder = Recorder()
        let model = try makeModel(Knobs(), recorder: recorder)

        await model.activate(name: "Mac")

        #expect(recorder.codes == ["activation_started", "enroll_done", "verify_started", "verify_ok", "save_ok", "activation_done"])
        #expect(recorder.first("activation_done")?.value != nil)
    }

    @Test("沒開通:activation_blocked(notEnabled),不開始")
    func blockedWhenNotEnabled() async throws {
        let recorder = Recorder()
        let model = try makeModel(Knobs(), recorder: recorder, available: false)
        await model.activate(name: "Mac")
        #expect(recorder.codes == ["activation_blocked"])
        #expect(recorder.first("activation_blocked")?.reason == "notEnabled")
    }

    @Test("登錄失敗:activation_problem 帶階段 enroll 與問題代碼")
    func enrollFailure() async throws {
        let recorder = Recorder()
        let knobs = Knobs()
        knobs.enrollError = RelayEnrollmentError.hostLacksRelay
        try await makeModel(knobs, recorder: recorder).activate(name: "Mac")
        let problem = try #require(recorder.first("activation_problem"))
        #expect(problem.stage == "enroll")
        #expect(problem.reason == "hostNeedsUpdate")
    }

    @Test("連線測試失敗與逾時:verify_failed 帶固定原因(unreachable、deadline),問題代碼 relayUnreachable")
    func verifyFailureAndTimeout() async throws {
        let failing = Recorder()
        let knobs = Knobs()
        knobs.verifyError = HostServiceError.unreachable
        try await makeModel(knobs, recorder: failing).activate(name: "Mac")
        #expect(failing.first("verify_failed")?.reason == "service.unreachable")
        #expect(failing.first("activation_problem")?.reason == "relayUnreachable")

        let timedOut = Recorder()
        let hanging = Knobs()
        hanging.verifyHangs = true
        try await makeModel(hanging, recorder: timedOut, deadline: .milliseconds(100)).activate(name: "Mac")
        #expect(timedOut.first("verify_failed")?.reason == "deadline")
    }

    @Test("儲存失敗:save_failed 與 activation_problem(saveFailed)")
    func saveFailure() async throws {
        let recorder = Recorder()
        let knobs = Knobs()
        knobs.saveError = Failure()
        try await makeModel(knobs, recorder: recorder).activate(name: "Mac")
        #expect(recorder.first("save_failed")?.stage == "save")
        #expect(recorder.first("activation_problem")?.reason == "saveFailed")
    }

    @Test("啟用事件不含主機名稱、位址、金鑰雜湊")
    func activationEventsAreClean() async throws {
        let recorder = Recorder()
        let knobs = Knobs()
        knobs.verifyError = Failure()
        try await makeModel(knobs, recorder: recorder).activate(name: "Private-Name-Studio")
        let text = recorder.events.map { "\($0.code) \($0.reason ?? "") \($0.stage ?? "") \($0.fields)" }.joined()
        for word in ["Private-Name-Studio", "mac.tail1234", Self.address.keyHash, Self.address.hostPublicKey] { #expect(!text.contains(word)) }
    }

    // MARK: - 主機連線狀態

    @Test("連線狀態:轉換記 host_status 與停留毫秒;連線中超過 15 秒記 connecting_stuck;再試一次吞掉的失敗記 failure_swallowed")
    func hostUpdatesDiagnostics() async throws {
        let connection = FakeHostConnection()
        let sleeper = RecordingSleeper(fires: { _ in true })
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: sleeper.sleep)
        let box = SeenBox()
        updates.diagnosticsObserver = { box.append($0) }

        // 連線中很久(計時立刻到):卡住事件。
        try await waitUntil { box.items.contains { if case .connectingStuck = $0 { true } else { false } } }

        // 再試一次(連線中):接下來那次失敗被吞掉。
        updates.retry()
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()
        #expect(box.items.contains { if case .failureSwallowed = $0 { true } else { false } })

        // 之後的失敗是真的失敗:狀態轉成 failed。
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()
        #expect(box.items.contains { if case .phase(let to, _) = $0 { to == "failed" } else { false } })
    }
}
