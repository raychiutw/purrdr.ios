import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 中繼模式的診斷事件(#1211):連線、被取代、殘留連線、接回、憑證、啟用各階段只記固定代碼與數字;不改任何連線行為。
@Suite("中繼診斷事件", .timeLimit(.minutes(1)))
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

    private func transport(_ relay: FakeRelay, tickets: (any RelayTicketProviding)? = nil, context: RelayDiagnosticsContext) -> RelayHostServiceTransport {
        RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, tickets: tickets ?? relay, connecting: relay, handshakeTimeout: .seconds(5),
            sleep: RecordingSleeper(fires: { _ in true }).sleep, diagnostics: context)
    }

    /// 只在第二次起卡住的領憑證(模擬重連時卡在領憑證)。
    final class StallAfterFirstTickets: RelayTicketProviding, Sendable {
        let relay: FakeRelay
        let gate: RelayEstablishDeadlineTests.Gate
        private let count = Mutex(0)

        init(relay: FakeRelay, gate: RelayEstablishDeadlineTests.Gate) {
            self.relay = relay
            self.gate = gate
        }

        func ticket() async throws -> RelayTicketGrant {
            let n = count.withLock { $0 += 1; return $0 }
            if n > 1 { await gate.wait() }
            return try await relay.ticket()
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

        relay.wires[0].deliver(.closed(code: 1006))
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

    @Test("重連進行中 close():記 close_during_reconnect 並取消飛行中的重連;放行卡住的領憑證後不會再連進房間(#1211);重複 100 次,每次放行緊接在 close 之後")
    func closeDuringReconnectCancelsTheEstablish() async throws {
        for round in 0..<100 {
            let relay = FakeRelay()
            let gate = RelayEstablishDeadlineTests.Gate()
            let recorder = Recorder()
            let tickets = StallAfterFirstTickets(relay: relay, gate: gate)
            let session = try await transport(relay, tickets: tickets, context: recorder.context()).open(bearerToken: "t")
            let reader = Task { _ = try? await session.receive() }

            relay.wires[0].deliver(.closed(code: 1006))
            try await waitUntil { recorder.first("resume_attempt") != nil }
            await session.close()
            #expect(recorder.first("close_during_reconnect") != nil)

            // 放行緊接在 close 之後:取消必須是同步生效的,不能等背景任務才傳到(否則領到憑證的重連會趁空檔連進房間)。
            gate.release()
            // 飛行中的 establish 結束的明確訊號:它的收尾一定記 dial_failed(取消)。
            try await waitUntil { recorder.first("dial_failed") != nil }
            let connections = relay.log.connections
            #expect(connections == 1, "第 \(round) 輪:連線數 \(connections),事件 \(recorder.codes)")
            #expect(recorder.first("orphaned_after_close") == nil)
            #expect(recorder.all("closed").last?.fields["live"] == 0)
            reader.cancel()
        }
    }

    @Test("握手卡住逾時:dial_failed 帶階段與 deadline、另記 handshake_timeout")
    func handshakeTimeoutNamesTheStage() async throws {
        let relay = FakeRelay()
        relay.enqueue(.silent)
        let recorder = Recorder()
        let transport = RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, tickets: relay, connecting: relay, handshakeTimeout: .milliseconds(200),
            diagnostics: recorder.context())

        await #expect(throws: HostServiceError.unreachable) { _ = try await transport.open(bearerToken: "t") }

        let failed = try #require(recorder.first("dial_failed"))
        #expect(failed.reason == "deadline")
        #expect(failed.stage != nil)
        #expect(recorder.first("handshake_timeout")?.stage == failed.stage)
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
        relay.wires[0].deliver(.closed(code: 1006))
        try await waitUntil { recorder.first("resume_ok") != nil }
        reader.cancel()
        await session.close()

        let forbidden = ["secret-bearer-token", "fake-ticket", "relay.example.test", "wss://", relay.hostPublicKey.map { String(format: "%02x", $0) }.joined()]
        let text = recorder.events.map { "\($0.code) \($0.reason ?? "") \($0.stage ?? "") \($0.fields.keys.joined(separator: " "))" }.joined(separator: "\n")
        for word in forbidden { #expect(!text.contains(word), "事件含有 \(word)") }
        #expect(!recorder.events.isEmpty)
    }

    // MARK: - 憑證

    typealias FakeBackend = MemberSessionPushDevicesTests.FakeBackend

    private func tickets(_ backend: FakeBackend, context: RelayDiagnosticsContext) throws -> MemberRelayTickets {
        let store = InMemoryTokenStore()
        try store.setRefreshToken("refresh-1")
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        return MemberRelayTickets(
            session: MemberSession(transport: backend, tokenStore: store), keyHash: String(repeating: "ab", count: 32), deviceID: deviceID,
            diagnostics: context)
    }

    @Test("領憑證成功:ticket_started(第幾張)與 ticket_ok(毫秒、是否下發網址)")
    func ticketSuccess() async throws {
        let body = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z","relayUrl":"wss://relay.example.test"}"#
        let backend = FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(200, body)])
        let recorder = Recorder()
        let provider = try tickets(backend, context: recorder.context())

        _ = try await provider.ticket()
        _ = try await provider.ticket()

        #expect(recorder.codes == ["ticket_started", "ticket_ok", "ticket_started", "ticket_ok"])
        #expect(recorder.all("ticket_started").map { $0.fields["issued"] } == [1, 2])
        #expect(recorder.first("ticket_ok")?.fields["provisioned"] == 1)
    }

    @Test("領憑證失敗:每個後台錯誤碼各記 HTTP 狀態碼與固定原因;未登入記 backend.signedOut")
    func ticketFailureCodes() async throws {
        let cases: [(Int, String, String)] = [
            (429, "relay_quota_exhausted", "relay.quotaExhausted"), (409, "relay_device_limit", "relay.deviceLimit"),
            (403, "relay_not_enabled", "relay.notEnabled"), (404, "relay_pairing_invalid", "relay.pairingInvalid"),
            (400, "boom_internal_secret", "service.unreachable"),
        ]
        for (status, code, reason) in cases {
            let body = #"{"error":{"code":"\#(code)","message":"含有敏感文字 SENSITIVE"}}"#
            let backend = FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(status, body)])
            let recorder = Recorder()
            await #expect(throws: (any Error).self) { _ = try await self.tickets(backend, context: recorder.context()).ticket() }

            let backendError = try #require(recorder.first("ticket_backend_error"))
            #expect(backendError.fields["status"] == status)
            // 只收已知的後台錯誤碼,其他一律 other(不把後台文字寫進記錄)。
            #expect(backendError.reason == (code.hasPrefix("relay_") ? code : "other"))
            #expect(try #require(recorder.first("ticket_failed")).reason == reason)
            let text = recorder.events.map { "\($0.reason ?? "")" }.joined()
            #expect(!text.contains("SENSITIVE") && !text.contains("boom_internal_secret"))
        }
        // 未登入:沒有更新權杖。
        let store = InMemoryTokenStore()
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let recorder = Recorder()
        let provider = MemberRelayTickets(
            session: MemberSession(transport: FakeBackend([:]), tokenStore: store), keyHash: "k", deviceID: deviceID, diagnostics: recorder.context())
        await #expect(throws: (any Error).self) { _ = try await provider.ticket() }
        #expect(recorder.first("ticket_failed")?.reason == "backend.signedOut")
    }

    // MARK: - 啟用與撤銷

    struct StubHost: RelayHostInstalling {
        var installError: (any Error)?
        func hostNoisePublicKey() async throws -> Data { Data(repeating: 7, count: 32) }
        func installedKeyHash() async throws -> String? { nil }
        func install(key: String, endpoints: RelayEndpoints) async throws { if let installError { throw installError } }
    }

    struct StubBackend: RelayPairingRegistering {
        var registerError: (any Error)?
        var revokeError: (any Error)?
        func register(keyHash: String, name: String?) async throws { if let registerError { throw registerError } }
        func revoke(keyHash: String) async throws { if let revokeError { throw revokeError } }
    }

    private let endpoints = RelayEndpoints(hostTicket: URL(string: "https://api.example.test/v1/relay/host-ticket")!)

    @Test("啟用成功:各階段依序 started/ok,沒有 failed")
    func enrollSuccessSequence() async throws {
        let recorder = Recorder()
        let enrollment = RelayEnrollment(host: StubHost(), backend: StubBackend(), diagnostics: recorder.context())

        _ = try await enrollment.enroll(name: "Studio", endpoints: endpoints)

        let stages = recorder.events.filter { $0.code == "enroll_stage_ok" }.map(\.stage)
        #expect(stages == ["host_key", "previous_hash", "register", "endpoints", "install"])
        #expect(recorder.all("enroll_stage_failed").isEmpty)
    }

    @Test("後台註冊失敗:enroll_stage_failed(register、固定原因、狀態碼),沒有安裝階段、沒有撤銷")
    func registerFailure() async throws {
        let recorder = Recorder()
        let backend = StubBackend(registerError: BackendError.backend(status: 503, code: "x", message: "SENSITIVE"))
        let enrollment = RelayEnrollment(host: StubHost(), backend: backend, diagnostics: recorder.context())

        await #expect(throws: (any Error).self) { _ = try await enrollment.enroll(name: "Studio", endpoints: self.endpoints) }

        let failed = try #require(recorder.first("enroll_stage_failed"))
        #expect(failed.stage == "register")
        #expect(failed.reason == "backend.backend")
        #expect(failed.fields["status"] == 503)
        #expect(recorder.all("enroll_stage_started").contains { $0.stage == "install" } == false)
        #expect(recorder.first("revoke_ok") == nil)
    }

    @Test("主機安裝失敗:enroll_stage_failed(install),並撤銷剛註冊的配對(revoke_ok、purpose enroll_cleanup);撤銷也失敗記 revoke_failed")
    func installFailureRevokes() async throws {
        let recorder = Recorder()
        let enrollment = RelayEnrollment(host: StubHost(installError: HostServiceError.unreachable), backend: StubBackend(), diagnostics: recorder.context())
        await #expect(throws: (any Error).self) { _ = try await enrollment.enroll(name: nil, endpoints: self.endpoints) }
        #expect(recorder.first("enroll_stage_failed")?.stage == "install")
        #expect(recorder.first("revoke_ok")?.reason == "enroll_cleanup")

        let failing = Recorder()
        let again = RelayEnrollment(
            host: StubHost(installError: HostServiceError.unreachable), backend: StubBackend(revokeError: BackendError.unreachable),
            diagnostics: failing.context())
        await #expect(throws: (any Error).self) { _ = try await again.enroll(name: nil, endpoints: self.endpoints) }
        let revoke = try #require(failing.first("revoke_failed"))
        #expect(revoke.stage == "enroll_cleanup")
        #expect(revoke.reason == "backend.unreachable")
    }

    @Test("事件序列掃描:主機名稱、位址與金鑰雜湊不出現在啟用事件")
    func enrollmentEventsAreClean() async throws {
        let recorder = Recorder()
        let address = try await RelayEnrollment(host: StubHost(), backend: StubBackend(), diagnostics: recorder.context())
            .enroll(name: "Studio-Private-Name", endpoints: endpoints)
        let text = recorder.events.map { "\($0.code) \($0.reason ?? "") \($0.stage ?? "") \($0.fields)" }.joined()
        for word in ["Studio-Private-Name", address.keyHash, address.hostPublicKey, "api.example.test"] { #expect(!text.contains(word)) }
    }
}
