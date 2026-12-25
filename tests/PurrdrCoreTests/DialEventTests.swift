import Crypto
import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 連線層的撥號事件(#1496、spec #1494):HTTPS、SSH 橋接、中繼三種傳輸共用 `HTTPSHostConnection`,
/// 事件只從真正撥號的 `open()` 與它登記的結束觀察者送出。
@Suite("撥號事件(DialEvent)")
struct DialEventTests {
    enum Route: String, CaseIterable, CustomTestStringConvertible {
        case https, sshBridge, relay
        var testDescription: String { rawValue }
    }

    final class Events: Sendable {
        private let stored = Mutex<[DialEvent]>([])
        var all: [DialEvent] { stored.withLock { $0 } }
        func record(_ event: DialEvent) { stored.withLock { $0.append(event) } }
    }

    /// 一條接好撥號事件的連線,與讓它掉線的方式。
    struct Rig {
        let connection: HTTPSHostConnection
        let events = Events()
        let service: FakeHostService
        let relay: FakeRelay?
        let sleeper: RecordingSleeper
        let clock: ConnectionRebuildTests.Clock
        let sshServer: TestSSHServer?
        let sshChannel: SSHHostChannel?

        /// 讓主機不回 welcome(下一次撥號)。
        func muteHello(_ on: Bool) {
            if let relay {
                if on { relay.enqueue(.muteService) }
            } else {
                service.update { $0.mutesHello = on }
            }
        }

        /// 從網路另一端結束目前的連線(HTTPS／SSH:切斷 socket;中繼:被 4000 取代)。
        func dropFromOutside() async {
            if let relay { relay.replaceConnection(at: relay.wires.count - 1) } else { await service.dropConnections() }
        }

        func finish() async {
            await connection.disconnect()
            await sshChannel?.disconnect()
            sshServer?.stop()
        }
    }

    static let welcomeTimeout = Duration.seconds(7)

    static func makeRig(
        _ route: Route, service: FakeHostService, fires: @escaping @Sendable (Duration) -> Bool = { _ in false },
        welcomeTimeout: Duration = DialEventTests.welcomeTimeout, token: String? = "token-ok", sshPinned: Bool = true,
        dialDeadline: Duration = HTTPSHostConnection.defaultDialDeadline,
        wrapTransport: (@Sendable (any HostServiceTransport) -> any HostServiceTransport)? = nil
    ) async throws -> Rig {
        let clock = ConnectionRebuildTests.Clock()
        let sleeper = RecordingSleeper(fires: fires)
        let connection: HTTPSHostConnection
        var relay: FakeRelay?
        var server: TestSSHServer?
        var channel: SSHHostChannel?
        switch route {
        case .https:
            let base = WebSocketHostServiceTransport(address: service.address, connecting: URLSessionHostServiceTransport())
            connection = HTTPSHostConnection(
                transport: wrapTransport?(base) ?? base, deviceToken: { token }, sleep: sleeper.sleep,
                welcomeTimeout: welcomeTimeout, now: { clock.now() }, dialDeadline: dialDeadline)
        case .sshBridge:
            let port = try #require(service.address.url.port)
            let ssh = try await TestSSHServer.start { command in
                command == HostServiceCommand.bridge ? .relay(port: port) : .reply(stderr: "unexpected", exitCode: 127)
            }
            let sshChannel = SSHHostChannel(endpoint: ssh.endpoint, hostKeyPin: sshPinned ? ssh.fingerprint : nil)
            server = ssh
            channel = sshChannel
            let base = SSHBridgeHostServiceTransport(execute: { try await sshChannel.execute($0) })
            connection = HTTPSHostConnection(
                transport: wrapTransport?(base) ?? base, deviceToken: { token }, sleep: sleeper.sleep,
                welcomeTimeout: welcomeTimeout, now: { clock.now() }, dialDeadline: dialDeadline)
        case .relay:
            let fake = FakeRelay(service: service)
            relay = fake
            let transport = RelayHostServiceTransport(
                hostPublicKey: fake.hostPublicKey, credentials: fake, connecting: fake, handshakeTimeout: .seconds(5),
                now: { clock.now() }, sleep: RecordingSleeper(fires: { _ in true }).sleep)
            connection = HTTPSHostConnection(
                transport: wrapTransport?(transport) ?? transport, deviceToken: { token }, sleep: sleeper.sleep,
                welcomeTimeout: welcomeTimeout, now: { clock.now() }, dialDeadline: dialDeadline)
        }
        let rig = Rig(
            connection: connection, service: service, relay: relay, sleeper: sleeper, clock: clock, sshServer: server, sshChannel: channel)
        let events = rig.events
        connection.attachDialEvents { events.record($0) }
        return rig
    }

    @Test("連上(收到 welcome 且身分通過)送一個 connected", arguments: Route.allCases)
    func connectedAfterWelcome(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service)
        _ = try await rig.connection.hostServiceInfo()
        #expect(rig.events.all == [.connected])
        await rig.finish()
    }

    @Test("welcome 逾時送 dialFailed(.unreachable);退避期間的呼叫沒有真的撥號,不送事件", arguments: Route.allCases)
    func welcomeTimeoutThenBackoffSendsNothing(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service, fires: { $0 == Self.welcomeTimeout })
        rig.muteHello(true)
        rig.muteHello(true)

        await #expect(throws: HostServiceError.unreachable) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all == [.dialFailed(.unreachable)])
        // 第一次逾時立刻可重撥;第二次逾時之後進入退避。
        await #expect(throws: HostServiceError.unreachable) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all == [.dialFailed(.unreachable), .dialFailed(.unreachable)])

        await #expect(throws: HostServiceError.unreachable) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all.count == 2, "退避擋下的呼叫不是一次撥號,不該被當成又失敗一次")
        await rig.finish()
    }

    @Test("主機身分不符送 dialFailed(.identityMismatch),不送 connected", arguments: Route.allCases)
    func identityMismatch(route: Route) async throws {
        var settings = FakeHostService.Settings()
        settings.identityKey = Curve25519.Signing.PrivateKey()
        let service = try await FakeHostService.start(settings)
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service)
        let pinned = HostKeyFingerprint(rawPublicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        rig.connection.identityPinning.configure(pin: pinned)

        await #expect(throws: (any Error).self) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all == [.dialFailed(.identityMismatch)])
        await rig.finish()
    }

    @Test("連上過的連線被切斷(中繼:被 4000 取代)只送一個 dropped", arguments: Route.allCases)
    func droppedOnce(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service)
        _ = try await rig.connection.hostServiceInfo()
        await rig.dropFromOutside()
        try await waitUntil { rig.events.all.count == 2 }
        #expect(rig.events.all == [.connected, .dropped])
        await rig.finish()
        #expect(rig.events.all == [.connected, .dropped], "app 之後自己關閉不再送事件")
    }

    @Test("單次撥號超過 15 秒送一個 dialStalled;之後被取消不算失敗", arguments: Route.allCases)
    func stalled(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        // 卡在 welcome:welcome 期限設得很長,只有 15 秒的等待會結束。
        let rig = try await Self.makeRig(route, service: service, fires: { $0 == .seconds(15) }, welcomeTimeout: .seconds(3600))
        rig.muteHello(true)
        let call = Task { try? await rig.connection.hostServiceInfo() }
        try await waitUntil { rig.events.all == [.dialStalled] }
        #expect(await rig.sleeper.requested.contains(.seconds(15)))
        await rig.finish()
        _ = await call.value
        #expect(rig.events.all == [.dialStalled])
    }

    @Test("app 自己 disconnect(使用者重撥、網路路徑改變)不是掉線,不送 dropped", arguments: Route.allCases)
    func disconnectIsNotADrop(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service)
        _ = try await rig.connection.hostServiceInfo()
        await rig.connection.disconnect()
        #expect(rig.events.all == [.connected])
        await rig.finish()
    }

    @Test("retire 之後不送任何事件", arguments: Route.allCases)
    func retireSendsNothingMore(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service)
        _ = try await rig.connection.hostServiceInfo()
        await rig.connection.retire()
        await #expect(throws: HostServiceError.connectionLost) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all == [.connected])
        await rig.finish()
    }

    @Test("中繼:同一條 session 內部接回成功,不送 dropped,也不送新的 connected")
    func relayResumeSendsNothing() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(.relay, service: service)
        let relay = try #require(rig.relay)
        _ = try await rig.connection.hostServiceInfo()
        try relay.wires.element(at: 0).deliver(.closed(code: 1006))
        try await waitUntil { relay.log.connections == 2 }
        _ = try await rig.connection.hostServiceInfo()
        #expect(rig.events.all == [.connected])
        await rig.finish()
    }

    /// 開傳輸永遠不回(模擬卡住的撥號)。
    struct NeverOpensTransport: HostServiceTransport {
        func open(bearerToken: String) async throws -> any WebSocketSession {
            // 永不產生元素的串流:留住 continuation,串流不會自己結束,只有取消才會結束(不靠時間)。
            let (stream, continuation) = AsyncStream<Int>.makeStream()
            for await _ in stream {}
            withExtendedLifetime(continuation) {}
            throw CancellationError()
        }
    }

    /// 連上後收到 welcome 就立刻讓對端關閉(模擬 `connected` 之後馬上結束的 session)。
    struct ClosesAfterWelcomeTransport: HostServiceTransport {
        let base: any HostServiceTransport

        func open(bearerToken: String) async throws -> any WebSocketSession {
            Session(base: try await base.open(bearerToken: bearerToken))
        }

        final class Session: WebSocketSession {
            let base: any WebSocketSession
            private let sawWelcome = Mutex(false)
            init(base: any WebSocketSession) { self.base = base }
            func send(_ text: String) async throws { try await base.send(text) }
            func sendPing() async throws { try await base.sendPing() }
            func close() async { await base.close() }
            func receive() async throws -> WebSocketMessage {
                if sawWelcome.withLock({ $0 }) { return .closed(code: 1006) }
                let message = try await base.receive()
                if case .text(let text) = message, text.contains("\"welcome\"") { sawWelcome.withLock { $0 = true } }
                return message
            }
        }
    }

    @Test("開傳輸整體有期限:永遠不回 → 到期送一個 dialFailed(.unreachable),之後不再有結果")
    func dialDeadlineEndsAHungOpen() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let deadline = Duration.seconds(9)
        let rig = try await Self.makeRig(
            .https, service: service, fires: { $0 == deadline }, dialDeadline: deadline, wrapTransport: { _ in NeverOpensTransport() })
        await #expect(throws: HostServiceError.unreachable) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all == [.dialFailed(.unreachable)])
        #expect(await rig.sleeper.requested.contains(deadline))
        await rig.finish()
        #expect(rig.events.all == [.dialFailed(.unreachable)])
    }

    @Test("取消的撥號(dialStalled 之後 disconnect)沒有結果事件;之後的新撥號照常", arguments: Route.allCases)
    func cancelledAttemptHasNoResult(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service, fires: { $0 == .seconds(15) }, welcomeTimeout: .seconds(3600))
        rig.muteHello(true)
        let call = Task { try? await rig.connection.hostServiceInfo() }
        try await waitUntil { rig.events.all == [.dialStalled] }
        await rig.connection.disconnect()
        _ = await call.value
        #expect(rig.events.all == [.dialStalled], "取消的嘗試沒有結果事件")

        rig.muteHello(false)
        await rig.sleeper.stopFiring()
        _ = try await rig.connection.hostServiceInfo()
        #expect(rig.events.all == [.dialStalled, .connected])
        await rig.finish()
    }

    @Test("沒有權杖:沒有真的撥號,不送事件", arguments: Route.allCases)
    func noTokenSendsNothing(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service, token: nil)
        await #expect(throws: HostServiceError.notPaired) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all.isEmpty)
        await rig.finish()
    }

    @Test("權杖被拒:第一次是一次失敗的撥號(needsPairing),之後同一個權杖的呼叫不撥號、不送事件", arguments: Route.allCases)
    func rejectedTokenDialsOnce(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(route, service: service, token: "token-wrong")
        await #expect(throws: (any Error).self) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all == [.dialFailed(.needsPairing)])
        await #expect(throws: (any Error).self) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all == [.dialFailed(.needsPairing)])
        await rig.finish()
    }

    @Test("中繼裝置已滿:dialFailed(.relayLimit)")
    func relayLimit() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(.relay, service: service)
        try #require(rig.relay).enqueue(.rejectHello(code: "relay_device_limit"))
        await #expect(throws: RelayConnectionError.deviceLimit) { _ = try await rig.connection.hostServiceInfo() }
        #expect(rig.events.all == [.dialFailed(.relayLimit(retryAfter: .seconds(300)))])
        await rig.finish()
    }

    @Test("要使用者處理的失敗是 actionRequired(中繼 app 太舊、SSH 指紋還沒確認),不是 unreachable")
    func actionRequired() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let relayRig = try await Self.makeRig(.relay, service: service)
        try #require(relayRig.relay).enqueue(.rejectHello(code: "relay_unsupported_suite"))
        await #expect(throws: RelayConnectionError.unsupportedSuite) { _ = try await relayRig.connection.hostServiceInfo() }
        #expect(relayRig.events.all == [.dialFailed(.actionRequired)])
        await relayRig.finish()

        let sshRig = try await Self.makeRig(.sshBridge, service: service, sshPinned: false)
        await #expect(throws: (any Error).self) { _ = try await sshRig.connection.hostServiceInfo() }
        #expect(sshRig.events.all == [.dialFailed(.actionRequired)])
        await sshRig.finish()
    }

    @Test("connected 之後馬上結束(來不及登記結束觀察者)仍送 dropped")
    func endingRightAfterConnectedStillDrops() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.makeRig(.https, service: service, wrapTransport: { ClosesAfterWelcomeTransport(base: $0) })
        _ = try? await rig.connection.hostServiceInfo()
        try await waitUntil { rig.events.all == [.connected, .dropped] }
        await rig.finish()
    }

    @Test("sink 在送出時再觸發事件(重入)不會死鎖,順序不變")
    func reentrantSinkDoesNotDeadlock() {
        let sink = DialEventSink()
        let seen = Events()
        sink.attach { event in
            seen.record(event)
            if event == .connected { sink.send(.dropped) }
        }
        sink.send(.connected)
        #expect(seen.all == [.connected, .dropped])
    }
}
