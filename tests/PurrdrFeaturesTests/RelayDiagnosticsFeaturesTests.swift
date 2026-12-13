import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing
@testable import PurrdrFeatures

/// 中繼模式的診斷(#1211)在 Features 這一層:事件對應到診斷檔的固定欄位、主機連線狀態。只記固定代碼與數字。
@MainActor
@Suite("中繼診斷:對應、主機狀態", .timeLimit(.minutes(1)))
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

    final class SeenBox: Sendable {
        private let stored = Mutex<[HostUpdates.Diagnostic]>([])
        var items: [HostUpdates.Diagnostic] { stored.withLock { $0 } }
        func append(_ item: HostUpdates.Diagnostic) { stored.withLock { $0.append(item) } }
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
