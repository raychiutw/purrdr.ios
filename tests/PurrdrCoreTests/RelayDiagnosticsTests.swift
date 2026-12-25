import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 中繼模式的診斷事件(#1211):連線、被取代、殘留連線、接回各階段只記固定代碼與數字;不改任何連線行為。
@Suite("中繼診斷事件")
struct RelayDiagnosticsTests {
    final class Recorder: Sendable {
        private let stored = Mutex<[RelayDiagnosticEvent]>([])
        var events: [RelayDiagnosticEvent] { stored.withLock { $0 } }
        var codes: [String] { events.map(\.code) }
        func context() -> RelayDiagnosticsContext {
            RelayDiagnosticsContext { [self] event in stored.withLock { $0.append(event) } }
        }
        func first(_ code: String) -> RelayDiagnosticEvent? { events.first { $0.code == code } }
        func all(_ code: String) -> [RelayDiagnosticEvent] { events.filter { $0.code == code } }
    }

    private func transport(_ relay: FakeRelay, credentials: (any RelayCredentialProviding)? = nil, context: RelayDiagnosticsContext) -> RelayHostServiceTransport {
        RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, credentials: credentials ?? relay, connecting: relay, handshakeTimeout: .seconds(5),
            sleep: RecordingSleeper(fires: { _ in true }).sleep, diagnostics: context)
    }

    /// 只在第二次起卡住的取憑證(模擬重連時卡在取憑證)。
    final class StallAfterFirstCredentials: RelayCredentialProviding, Sendable {
        let relay: FakeRelay
        let gate: RelayEstablishDeadlineTests.Gate
        private let count = Mutex(0)

        init(relay: FakeRelay, gate: RelayEstablishDeadlineTests.Gate) {
            self.relay = relay
            self.gate = gate
        }

        func credential() async throws -> RelayCredential {
            let n = count.withLock { $0 += 1; return $0 }
            if n > 1 { await gate.wait() }
            return try await relay.credential()
        }
    }

    private func index(of code: String, in codes: [String]) -> Int? { codes.firstIndex(of: code) }

    @Test("連上、關閉:依序記撥號、握手各階段、connected(存活 1、非接回)與 closed(app_close、存活 0、存活毫秒)")
    func connectThenClose() async throws {
        let relay = FakeRelay()
        let recorder = Recorder()
        let session = try await transport(relay, context: recorder.context()).open(bearerToken: "t")

        let expected = ["dial_started", "wire_opened", "host_wait_started", "host_notice", "hello_sent", "hello_reply", "noise_ok", "auth_sent", "resume_reply", "connected"]
        let positions = expected.compactMap { index(of: $0, in: recorder.codes) }
        #expect(positions.count == expected.count, "缺事件: \(recorder.codes)")
        #expect(positions == positions.sorted())
        let connected = try #require(recorder.first("connected"))
        #expect(connected.wire == 1)
        #expect(connected.fields["live"] == 1)
        #expect(connected.fields["resumed"] == 0)
        #expect(try #require(recorder.first("host_notice")).reason == "peer_up")

        await session.close()

        let closed = try #require(recorder.first("closed"))
        #expect(closed.reason == "app_close")
        #expect(closed.wire == 1)
        #expect(closed.fields["live"] == 0)
        #expect(closed.value != nil)
    }

    @Test("被同一支裝置的新連線取代(關閉碼 4000):記 replaced 與存活毫秒、closed 帶關閉碼,不重連")
    func replacedBy4000() async throws {
        let relay = FakeRelay()
        let recorder = Recorder()
        let session = try await transport(relay, context: recorder.context()).open(bearerToken: "t")
        let reader = Task { try? await session.receive() }

        relay.replaceConnection(at: 0)
        _ = await reader.value

        let replaced = try #require(recorder.first("replaced"))
        #expect(replaced.wire == 1)
        #expect(replaced.value != nil)
        let closed = try #require(recorder.first("closed"))
        #expect(closed.reason == "replaced")
        #expect(closed.fields["code"] == 4000)
        #expect(relay.log.connections == 1)
        #expect(recorder.first("resume_attempt") == nil)
        await session.close()
    }

    @Test("中繼回收後接回:link_failed、closed(recycle)、resume_attempt、第二條 connected(接回)與 resume_ok;存活數回到 1")
    func recycleThenResume() async throws {
        let relay = FakeRelay()
        let recorder = Recorder()
        let session = try await transport(relay, context: recorder.context()).open(bearerToken: "t")
        let reader = Task { _ = try? await session.receive() }
        try await session.send("m1")
        try await waitUntil { relay.hostDelivered == ["m1"] }

        try relay.wires.element(at: 0).deliver(.closed(code: 1006))
        try await waitUntil { recorder.first("resume_ok") != nil }

        let failed = try #require(recorder.first("link_failed"))
        #expect(failed.reason == "recycle")
        #expect(failed.fields["code"] == 1006)
        #expect(recorder.all("closed").first?.reason == "recycle")
        #expect(try #require(recorder.first("resume_attempt")).fields["attempt"] == 1)
        let reconnected = try #require(recorder.all("connected").last)
        #expect(reconnected.wire == 2)
        #expect(reconnected.fields["resumed"] == 1)
        #expect(reconnected.fields["live"] == 1)
        #expect(try #require(recorder.first("resume_ok")).fields["attempt"] == 1)
        reader.cancel()
        await session.close()
    }

    @Test("重連進行中 close():記 close_during_reconnect 並取消飛行中的重連;放行卡住的取憑證後不會再連進房間(#1211);放行緊接在 close 之後")
    func closeDuringReconnectCancelsTheEstablish() async throws {
        do {
            let relay = FakeRelay()
            let gate = RelayEstablishDeadlineTests.Gate()
            let recorder = Recorder()
            let credentials = StallAfterFirstCredentials(relay: relay, gate: gate)
            let session = try await transport(relay, credentials: credentials, context: recorder.context()).open(bearerToken: "t")
            let reader = Task { _ = try? await session.receive() }

            try relay.wires.element(at: 0).deliver(.closed(code: 1006))
            try await waitUntil { recorder.first("resume_attempt") != nil }
            await session.close()
            #expect(recorder.first("close_during_reconnect") != nil)

            // 放行緊接在 close 之後:取消必須是同步生效的,不能等背景任務才傳到(否則領到憑證的重連會趁空檔連進房間)。
            gate.release()
            // 飛行中的 establish 結束的明確訊號:它的收尾一定記 dial_failed(取消)。
            try await waitUntil { recorder.first("dial_failed") != nil }
            let connections = relay.log.connections
            #expect(connections == 1, "連線數 \(connections),事件 \(recorder.codes)")
            #expect(recorder.first("orphaned_after_close") == nil)
            #expect(recorder.all("closed").last?.fields["live"] == 0)
            reader.cancel()
        }
    }

    @Test("握手被拒(device_limit):dial_failed 只有固定原因代碼")
    func deviceLimitReason() async throws {
        let relay = FakeRelay()
        relay.enqueue(.rejectHello(code: "relay_device_limit"))
        let recorder = Recorder()

        await #expect(throws: RelayConnectionError.deviceLimit) {
            _ = try await self.transport(relay, context: recorder.context()).open(bearerToken: "t")
        }
        #expect(try #require(recorder.first("dial_failed")).reason == "handshake.deviceLimit")
    }

    @Test("請求逾時:request_timeout 帶距連線建立的毫秒與等待中請求數")
    func requestTimeoutFields() async throws {
        let relay = FakeRelay(service: try await FakeHostService.start())
        let recorder = Recorder()
        let connection = HTTPSHostConnection(
            transport: transport(relay, context: recorder.context()), deviceToken: { "token-ok" }, relayDiagnostics: recorder.context())
        _ = try await connection.hostServiceInfo()

        await #expect(throws: HerdrError.deadlineExceeded) {
            try await connection.withDeadline(.milliseconds(50)) { try await suspendUntilCancelled() }
        }

        let event = try #require(recorder.first("request_timeout"))
        #expect(event.fields["since_open_ms"] != nil)
        #expect(event.fields["pending"] == 0)
        #expect(event.fields["deadline_ms"] == 50)
        await connection.disconnect()
    }

    @Test("事件內容不含位址、權杖、憑證、金鑰雜湊或公鑰:所有欄位的文字掃描")
    func eventsCarryNoSensitiveText() async throws {
        let relay = FakeRelay()
        let recorder = Recorder()
        let session = try await transport(relay, context: recorder.context()).open(bearerToken: "secret-bearer-token")
        let reader = Task { _ = try? await session.receive() }
        try relay.wires.element(at: 0).deliver(.closed(code: 1006))
        try await waitUntil { recorder.first("resume_ok") != nil }
        reader.cancel()
        await session.close()

        let forbidden = ["secret-bearer-token", "0000000000000001", FakeRelay.room, "relay.example.test", "wss://", relay.hostPublicKey.map { String(format: "%02x", $0) }.joined()]
        let text = recorder.events.map { "\($0.code) \($0.reason ?? "") \($0.stage ?? "") \($0.fields.keys.joined(separator: " "))" }.joined(separator: "\n")
        for word in forbidden { #expect(!text.contains(word), "事件含有 \(word)") }
        #expect(!recorder.events.isEmpty)
    }
}
