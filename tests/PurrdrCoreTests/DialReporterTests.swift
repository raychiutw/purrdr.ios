import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 撥號事件是連線事實的唯一來源(#1499、spec #1494):操作記錄的連線事件(`dial_started`、`connected`、`dial_failed`、`closed`…)
/// 與 HTTPS 連線診斷、備援的 `DialEvent` 都由 `DialReporter` 的同一次通報產生,不會各說各話。
@Suite("撥號通報(DialReporter)")
struct DialReporterTests {
    final class Capture: Sendable {
        let dialEvents = Mutex<[DialEvent]>([])
        let relay = Mutex<[RelayDiagnosticEvent]>([])
        let https = Mutex<[HTTPSConnectionEvent]>([])
    }

    private func make(_ transport: RelayTransportKind, capture: Capture, dial: Int = 7) -> (DialReporter, DialEventSink) {
        let sink = DialEventSink()
        sink.attach { event in capture.dialEvents.withLock { $0.append(event) } }
        let context = RelayDiagnosticsContext({ event in capture.relay.withLock { $0.append(event) } }, transport: transport)
        let reporter = DialReporter(
            dial: dial, events: sink, diagnostics: { event in capture.https.withLock { $0.append(event) } },
            relay: context, lastEndCode: LastEndCode())
        return (reporter, sink)
    }

    @Test("連上:同一次通報產生 DialEvent、連線診斷與 connected(帶毫秒、dial、transport)", arguments: [RelayTransportKind.https, .ssh])
    func connected(kind: RelayTransportKind) throws {
        let capture = Capture()
        let (reporter, sink) = make(kind, capture: capture)
        let attempt = sink.begin(threshold: .seconds(15), sleep: RecordingSleeper().sleep)
        reporter.started()
        reporter.connected(attempt: attempt, elapsed: .milliseconds(250))
        attempt?.stopTimer()
        #expect(capture.dialEvents.withLock { $0 } == [.connected])
        #expect(capture.https.withLock { $0 } == [.connected(dial: 7)])
        let events = capture.relay.withLock { $0 }
        #expect(events.map(\.code) == ["dial_started", "connected"])
        #expect(try events.element(at: 1).value == 250)
        #expect(try events.element(at: 1).fields["dial"] == 7)
        #expect(try events.element(at: 1).fields["transport"] == kind.rawValue)
    }

    @Test("中繼的撥號各階段由中繼傳輸記:共用層不重複記 dial_started、connected、dial_failed、closed")
    func relayTransportOwnsItsStages() {
        let capture = Capture()
        let (reporter, sink) = make(.relay, capture: capture)
        let attempt = sink.begin(threshold: .seconds(15), sleep: RecordingSleeper().sleep)
        reporter.started()
        reporter.connected(attempt: attempt, elapsed: .milliseconds(1))
        attempt?.stopTimer()
        reporter.ended(reason: .closedByPeer, lifetime: .seconds(1), replacedBackoff: nil)
        #expect(capture.dialEvents.withLock { $0 } == [.connected, .dropped])
        #expect(capture.relay.withLock { $0 }.map(\.code) == ["session_ended"])
    }

    @Test("撥號失敗:DialEvent 依發生處分類;被取消的只留診斷、不送 DialEvent")
    func failed() throws {
        let capture = Capture()
        let (reporter, sink) = make(.https, capture: capture)
        let first = sink.begin(threshold: .seconds(15), sleep: RecordingSleeper().sleep)
        reporter.failed(HostServiceError.deviceTokenInvalid, attempt: first, elapsed: .seconds(1))
        let second = sink.begin(threshold: .seconds(15), sleep: RecordingSleeper().sleep)
        reporter.failed(CancellationError(), attempt: second, elapsed: .seconds(2))
        first?.stopTimer()
        second?.stopTimer()
        #expect(capture.dialEvents.withLock { $0 } == [.dialFailed(.needsPairing)])
        #expect(capture.https.withLock { $0 }.count == 2)
        let events = capture.relay.withLock { $0 }
        #expect(events.map(\.code) == ["dial_failed", "dial_failed"])
        #expect(try events.element(at: 0).reason == "service.deviceTokenInvalid")
        #expect(try events.element(at: 1).reason == "cancelled")
    }

    @Test("結束:掉線送 dropped 並記 closed;app 自己關(disconnectRequested)只記診斷;被取代時多記 replaced_backoff")
    func ended() {
        let capture = Capture()
        let (reporter, _) = make(.https, capture: capture)
        reporter.ended(reason: .networkError("x"), lifetime: .seconds(3), replacedBackoff: .seconds(5))
        reporter.ended(reason: .disconnectRequested, lifetime: .seconds(4), replacedBackoff: nil)
        #expect(capture.dialEvents.withLock { $0 } == [.dropped])
        #expect(capture.https.withLock { $0 }.count == 2)
        let codes = capture.relay.withLock { $0 }.map(\.code)
        #expect(codes == ["replaced_backoff", "closed", "session_ended", "closed", "session_ended"])
        #expect(capture.relay.withLock { $0 }[0].value == 5000)
    }
}
