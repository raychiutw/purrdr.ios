import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 熱修 #1211、#1219:取消殘留連線、連上後第一個回應期限(welcome)、主機沉默偵測、被取代的退避。
/// 三種傳輸(中繼、HTTPS、SSH 橋接)共用 `HTTPSHostConnection` 的 welcome 期限與重建規則。
@Suite("連線重建(#1211、#1219)", .timeLimit(.minutes(1)))
struct ConnectionRebuildTests {
    final class Recorder: Sendable {
        private let stored = Mutex<[RelayDiagnosticEvent]>([])
        var events: [RelayDiagnosticEvent] { stored.withLock { $0 } }
        func context(_ transport: RelayTransportKind = .relay) -> RelayDiagnosticsContext {
            RelayDiagnosticsContext({ [self] event in stored.withLock { $0.append(event) } }, transport: transport)
        }
        func first(_ code: String) -> RelayDiagnosticEvent? { events.first { $0.code == code } }
        func all(_ code: String) -> [RelayDiagnosticEvent] { events.filter { $0.code == code } }
    }

    /// 敏感字串掃描(沿用 `RelayDiagnosticsFeaturesTests.activationEventsAreClean` 的做法):事件只有固定代碼與數字——
    /// 代碼、階段、原因必須是固定代碼字元(英數、底線、點、減號;沒有空白,擋掉錯誤文字),整份事件文字不含主機名稱、位址、權杖、憑證或雜湊。
    static func assertClean(_ events: [RelayDiagnosticEvent], forbidden: [String], sourceLocation: SourceLocation = #_sourceLocation) {
        for event in events {
            for field in [event.code, event.stage, event.reason].compactMap({ $0 }) {
                #expect(field.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil, "非固定代碼: \(field)", sourceLocation: sourceLocation)
            }
        }
        let text = events.map { "\($0.code) \($0.stage ?? "") \($0.reason ?? "") \($0.fields)" }.joined(separator: "\n")
        for word in forbidden + ["token-ok", "127.0.0.1", "localhost", "Bearer", "BEGIN CERTIFICATE"] {
            #expect(!text.contains(word), "事件含敏感字串: \(word)", sourceLocation: sourceLocation)
        }
    }

    /// 可手動推進的時鐘。
    final class Clock: Sendable {
        private let origin = ContinuousClock.now
        private let offset = Mutex(Duration.zero)
        func now() -> ContinuousClock.Instant { origin.advanced(by: offset.withLock { $0 }) }
        func advance(_ by: Duration) { offset.withLock { $0 += by } }
    }

    /// 第 `stallingCall` 次領憑證卡住,直到 `release()`。
    final class StallingTickets: RelayTicketProviding, Sendable {
        let relay: FakeRelay
        let gate = RelayEstablishDeadlineTests.Gate()
        let stallingCall: Int
        private let count = Mutex(0)
        init(relay: FakeRelay, stallingCall: Int) {
            self.relay = relay
            self.stallingCall = stallingCall
        }
        func ticket() async throws -> RelayTicketGrant {
            let n = count.withLock { $0 += 1; return $0 }
            if n == stallingCall { await gate.wait() }
            return try await relay.ticket()
        }
    }

    private func transport(
        _ relay: FakeRelay, tickets: (any RelayTicketProviding)? = nil, context: RelayDiagnosticsContext? = nil, clock: Clock? = nil,
        silence: Duration = RelayResumableSession.hostSilenceTimeout
    ) -> RelayHostServiceTransport {
        RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, tickets: tickets ?? relay, connecting: relay, handshakeTimeout: .seconds(5),
            now: { clock?.now() ?? ContinuousClock.now }, sleep: RecordingSleeper(fires: { _ in true }).sleep,
            diagnostics: context, hostSilenceTimeout: silence)
    }

    /// 等背景工作走一小段(不靠固定的睡眠:輪詢到時間為止)。
    private func settle(_ duration: Duration) async {
        let end = ContinuousClock.now + duration
        await pollWhile(interval: .milliseconds(10)) { ContinuousClock.now < end }
    }

    // MARK: - A:取消殘留連線

    @Test("重連途中關閉再開新 session:殘留的重連不會再連進房間,新連線不被 4000 踢掉")
    func orphanDoesNotKickReplacement() async throws {
        let relay = FakeRelay()
        relay.setReplacesPreviousConnection(true)
        let tickets = StallingTickets(relay: relay, stallingCall: 2)
        let transport = transport(relay, tickets: tickets)
        let first = try await transport.open(bearerToken: "t")
        let reader = Task { _ = try? await first.receive() }
        relay.wires[0].deliver(.closed(code: 1006))
        // 重連卡在領憑證(第 2 次);此時關閉並開新 session(第 3 次領憑證)。
        await settle(.milliseconds(100))
        await first.close()
        let second = try await transport.open(bearerToken: "t")

        tickets.gate.release()
        await settle(.milliseconds(200))

        #expect(relay.log.replacedKicks == 0)
        #expect(relay.log.connections == 2)
        #expect(relay.wires.last?.isClosed == false)
        reader.cancel()
        await second.close()
    }

    @Test("撥號進行中 disconnect 再重撥:舊撥號被取消,只剩一條新連線")
    func disconnectCancelsDialInFlight() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let relay = FakeRelay(service: service)
        relay.setReplacesPreviousConnection(true)
        let tickets = StallingTickets(relay: relay, stallingCall: 1)
        let connection = HTTPSHostConnection(
            transport: transport(relay, tickets: tickets), deviceToken: { "token-ok" }, relayDiagnostics: Recorder().context())
        let firstDial = Task { try? await connection.hostServiceInfo() }
        await settle(.milliseconds(100))

        await connection.disconnect()
        let info = try await connection.hostServiceInfo()
        tickets.gate.release()
        _ = await firstDial.value
        await settle(.milliseconds(200))

        #expect(!info.hostServiceVersion.isEmpty)
        #expect(relay.log.replacedKicks == 0)
        #expect(relay.log.connections == 1)
        await connection.disconnect()
    }

    @Test("retire 之後不再撥號(連線方式改變後握著舊連線的輪詢不會以舊權杖重連)")
    func retiredConnectionNeverRedials() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
        _ = try await connection.hostServiceInfo()
        await connection.retire()

        await #expect(throws: HostServiceError.connectionLost) { _ = try await connection.hostServiceInfo() }
        #expect(service.log.connections == 1)
    }

    // MARK: - B:連上後第一個回應期限(三種傳輸)

    @Test("中繼:連上後主機服務不回 welcome → welcome_timeout、拆線;第二次撥號取得回應;連續逾時時退避、期間明確失敗(不停在連線中)")
    func relayWelcomeTimeoutRebuilds() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let relay = FakeRelay(service: service)
        relay.enqueue(.muteService)
        relay.enqueue(.muteService)
        let recorder = Recorder()
        let clock = Clock()
        let welcomeTimeout = Duration.seconds(7)
        let sleeper = RecordingSleeper(fires: { $0 == welcomeTimeout })
        let connection = HTTPSHostConnection(
            transport: transport(relay, context: recorder.context()), deviceToken: { "token-ok" },
            sleep: sleeper.sleep, relayDiagnostics: recorder.context(), welcomeTimeout: welcomeTimeout, now: { clock.now() })

        await #expect(throws: HostServiceError.unreachable) { _ = try await connection.hostServiceInfo() }
        let first = try #require(recorder.first("welcome_timeout"))
        #expect(first.fields["consecutive"] == 1)
        try await waitUntil { relay.wires[0].isClosed }

        // 第一次逾時:立刻可重建;第二個 session 也卡住 → 第二次逾時。
        await #expect(throws: HostServiceError.unreachable) { _ = try await connection.hostServiceInfo() }
        #expect(recorder.all("welcome_timeout").last?.fields["consecutive"] == 2)
        let connectionsAfterTwo = relay.log.connections

        // 連續逾時後在退避期間:直接失敗、不撥號。
        await #expect(throws: HostServiceError.unreachable) { _ = try await connection.hostServiceInfo() }
        #expect(relay.log.connections == connectionsAfterTwo)

        // 退避過後:重建、取得 welcome,狀態恢復。
        await sleeper.stopFiring()
        clock.advance(.seconds(6))
        let info = try await connection.hostServiceInfo()
        #expect(!info.hostServiceVersion.isEmpty)
        #expect(recorder.first("welcome_ok") != nil)
        await connection.disconnect()
        Self.assertClean(recorder.events, forbidden: [relay.hostPublicKey.map { String(format: "%02x", $0) }.joined()])
    }

    @Test("HTTPS 與 SSH 橋接:連上後沒有 welcome → 同樣 welcome_timeout 與重建;事件帶 transport", arguments: [RelayTransportKind.https, .ssh])
    func sharedLayerWelcomeTimeout(kind: RelayTransportKind) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        service.update { $0.mutesHello = true }
        let recorder = Recorder()
        let welcomeTimeout = Duration.seconds(7)
        let sleeper = RecordingSleeper(fires: { $0 == welcomeTimeout })
        var sshServer: TestSSHServer?
        var channel: SSHHostChannel?
        let connection: HTTPSHostConnection
        if kind == .ssh {
            let port = try #require(service.address.url.port)
            let server = try await TestSSHServer.start { command in
                command == HostServiceCommand.bridge ? .relay(port: port) : .reply(stderr: "unexpected", exitCode: 127)
            }
            let ssh = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint)
            sshServer = server
            channel = ssh
            connection = HTTPSHostConnection(
                transport: SSHBridgeHostServiceTransport(execute: { try await ssh.execute($0) }), deviceToken: { "token-ok" },
                sleep: sleeper.sleep, relayDiagnostics: recorder.context(kind), welcomeTimeout: welcomeTimeout)
        } else {
            connection = HTTPSHostConnection(
                transport: WebSocketHostServiceTransport(address: service.address, connecting: URLSessionHostServiceTransport()),
                deviceToken: { "token-ok" }, sleep: sleeper.sleep, relayDiagnostics: recorder.context(kind), welcomeTimeout: welcomeTimeout)
        }

        await #expect(throws: HostServiceError.unreachable) { _ = try await connection.hostServiceInfo() }
        let timeout = try #require(recorder.first("welcome_timeout"))
        #expect(timeout.fields["transport"] == kind.rawValue)
        #expect(recorder.first("dial_started")?.fields["transport"] == kind.rawValue)
        #expect(recorder.first("dial_failed") != nil)

        // 主機恢復回應 → 下一次撥號(第一次逾時不退避)取得 welcome 並已連線。
        service.update { $0.mutesHello = false }
        await sleeper.stopFiring()
        let info = try await connection.hostServiceInfo()
        #expect(!info.hostServiceVersion.isEmpty)
        #expect(recorder.first("connected")?.fields["live"] == 1)
        await connection.disconnect()
        try await waitUntil { recorder.first("closed") != nil }
        #expect(recorder.first("closed")?.fields["live"] == 0)
        await channel?.disconnect()
        sshServer?.stop()
        Self.assertClean(recorder.events, forbidden: [service.address.hostName])
    }

    // MARK: - C:主機沉默(中繼持續回 pong)

    @Test("中繼:主機沉默超過期限(中繼仍回 pong)→ host_silent、走接回,session 恢復;期間收到主機的框就不判沉默")
    func hostSilenceRecovers() async throws {
        let relay = FakeRelay()
        let recorder = Recorder()
        let clock = Clock()
        let session = try await transport(relay, context: recorder.context(), clock: clock).open(bearerToken: "t")
        let reader = Task { _ = try? await session.receive() }

        // 主機服務每 15 秒 ping:收到就重算,不判沉默。
        await settle(.milliseconds(100))
        clock.advance(.seconds(30))
        relay.hostSendsPing()
        await settle(.milliseconds(150))
        clock.advance(.seconds(30))
        try await session.sendPing()
        #expect(recorder.first("host_silent") == nil)

        // 之後主機再沒有任何框:超過 45 秒 → 判沉默、重建。
        clock.advance(.seconds(46))
        try await session.sendPing()
        let silent = try #require(recorder.first("host_silent"))
        #expect(silent.value ?? 0 >= 45_000)
        try await waitUntil { recorder.first("resume_ok") != nil }
        #expect(relay.log.connections == 2)
        #expect(recorder.all("connected").last?.fields["live"] == 1)
        reader.cancel()
        await session.close()
        Self.assertClean(recorder.events, forbidden: [relay.hostPublicKey.map { String(format: "%02x", $0) }.joined()])
    }

    // MARK: - D:被 4000 取代

    @Test("被同一支裝置的另一條連線取代(4000):session 結束、記 replaced_backoff,退避期間不重撥,過了才重建")
    func replacedBacksOff() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let relay = FakeRelay(service: service)
        let recorder = Recorder()
        let clock = Clock()
        let connection = HTTPSHostConnection(
            transport: transport(relay, context: recorder.context(), clock: clock), deviceToken: { "token-ok" },
            relayDiagnostics: recorder.context(), now: { clock.now() })
        _ = try await connection.hostServiceInfo()

        relay.replaceConnection(at: 0)
        try await waitUntil { recorder.first("replaced_backoff") != nil }
        #expect(recorder.first("replaced_backoff")?.value == 5000)

        await #expect(throws: HostServiceError.connectionLost) { _ = try await connection.hostServiceInfo() }
        #expect(relay.log.connections == 1)

        clock.advance(.seconds(6))
        _ = try await connection.hostServiceInfo()
        #expect(relay.log.connections == 2)
        await connection.disconnect()
        Self.assertClean(recorder.events, forbidden: [service.address.hostName])
    }
}
