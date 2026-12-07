import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 中繼傳輸(#979):對假中繼(`FakeRelay`)跑。假中繼的主機端是獨立照 ADR-0027 寫的響應端,後面接真的假主機服務。
@Suite("中繼傳輸:握手、權杖、主動關閉", .timeLimit(.minutes(1)))
struct RelayTransportTests {
    static let relayURL = URL(string: "wss://relay.example.test")!

    private func transport(_ relay: FakeRelay, hostKey: Data? = nil, timeout: Duration = .seconds(5)) -> RelayHostServiceTransport {
        RelayHostServiceTransport(
            relayURL: Self.relayURL, hostPublicKey: hostKey ?? relay.hostPublicKey, tickets: relay, connecting: relay,
            handshakeTimeout: timeout)
    }

    @Test("經中繼取 Agent 列表:每次連線領一次憑證,握手後第一個加密訊息是裝置權杖")
    func agentListOverRelay() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let relay = FakeRelay(service: service)
        let connection = HTTPSHostConnection(
            transport: transport(relay), deviceToken: { "token-ok" }, appVersion: "9.9.9")

        let snapshot = try await HerdrClient(connection: connection).snapshot()
        _ = try await HerdrClient(connection: connection).snapshot()
        await connection.disconnect()

        #expect(snapshot.agents.map(\.paneID) == ["w1:p6", "w2:p1"])
        #expect(relay.log.ticketsIssued == 1)
        #expect(relay.log.connections == 1)
        #expect(relay.log.firstEncryptedFrame == .auth("token-ok"))
        #expect(service.log.authorizations == ["Bearer token-ok"])
        let hello = try #require(relay.log.helloSeen)
        #expect(hello.contains(RelayHandshake.suite))
        // 中繼服務看得到明文協商,但看不到權杖:權杖不在任何明文裡。
        #expect(!hello.contains("token-ok"))
    }

    @Test("relay_device_limit:握手前的明文錯誤,app 主動關閉 WebSocket")
    func deviceLimitClosesSocket() async throws {
        let relay = FakeRelay()
        relay.enqueue(.rejectHello(code: "relay_device_limit"))

        await #expect(throws: RelayConnectionError.deviceLimit) { _ = try await transport(relay).open(bearerToken: "t") }
        #expect(relay.log.closedByApp == 1)
    }

    @Test("握手失敗(主機公鑰與釘住的不符):擋下並主動關閉,不送權杖")
    func pinnedHostKeyMismatch() async throws {
        let relay = FakeRelay()
        var wrong = relay.hostPublicKey
        wrong[0] ^= 1

        await #expect(throws: RelayConnectionError.handshakeFailed) {
            _ = try await transport(relay, hostKey: wrong).open(bearerToken: "secret-token")
        }
        #expect(relay.log.closedByApp == 1)
        #expect(relay.log.firstEncryptedFrame == nil)
    }

    @Test("主機選了較弱的 suite:不接受降級,主動關閉")
    func downgradeIsRejected() async throws {
        let relay = FakeRelay()
        relay.enqueue(.unsupportedSuite)

        await #expect(throws: RelayConnectionError.handshakeFailed) { _ = try await transport(relay).open(bearerToken: "t") }
        #expect(relay.log.closedByApp == 1)
        #expect(relay.log.firstEncryptedFrame == nil)
    }

    @Test("握手逾時:主動關閉")
    func handshakeTimeoutClosesSocket() async throws {
        let relay = FakeRelay()
        relay.enqueue(.silent)

        await #expect(throws: (any Error).self) { _ = try await transport(relay, timeout: .milliseconds(300)).open(bearerToken: "t") }
        #expect(relay.log.closedByApp == 1)
    }

    @Test("relay_overloaded(連線中途的明文錯誤):app 主動關閉,錯誤交給上層重連")
    func overloadedClosesSocket() async throws {
        let relay = FakeRelay()
        relay.enqueue(.overloadedAfterAuth)
        let session = try await transport(relay).open(bearerToken: "t")

        await #expect(throws: RelayConnectionError.overloaded) { _ = try await session.receive() }
        #expect(relay.log.closedByApp == 1)
        #expect(relay.log.firstEncryptedFrame == .auth("t"))
    }

    @Test("領憑證失敗:不連中繼服務")
    func ticketFailureDoesNotConnect() async throws {
        let relay = FakeRelay()
        relay.failTickets(with: HostServiceError.unreachable)

        await #expect(throws: HostServiceError.unreachable) { _ = try await transport(relay).open(bearerToken: "t") }
        #expect(relay.log.connections == 0)
    }
}
