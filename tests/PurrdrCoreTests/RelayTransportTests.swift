import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 中繼傳輸(#979):對假中繼(`FakeRelay`)跑。假中繼的主機端是獨立照 purrdr.host#ADR-0027 寫的響應端,後面接真的假主機服務。
@Suite("中繼傳輸:握手、權杖、主動關閉", .timeLimit(.minutes(1)))
struct RelayTransportTests {
    /// 預設握手期限放寬到 120 秒:這些測試不是在驗逾時,期限只是安全網;5 秒在負載重的 CI 上會讓正常握手被誤判為 unreachable。要驗逾時的測試自己傳 `timeout:`。
    private func transport(
        _ relay: FakeRelay, hostKey: Data? = nil, timeout: Duration = .seconds(120), sleep: @escaping Sleep = Sleeping.task
    ) -> RelayHostServiceTransport {
        RelayHostServiceTransport(
            hostPublicKey: hostKey ?? relay.hostPublicKey, tickets: relay, connecting: relay, handshakeTimeout: timeout, sleep: sleep)
    }

    @Test("握手後依序送裝置權杖與接回請求(同一個 session id,第一次連線最後序號 0),主機回覆後才開始收送")
    func resumeRequestFollowsTheToken() async throws {
        let relay = FakeRelay()
        let session = try await transport(relay).open(bearerToken: "t")
        await session.close()

        let requests = relay.log.resumeRequests
        #expect(requests.count == 1)
        #expect(requests.first?.lastReceivedSeq == 0)
        #expect(requests.first?.sessionID.count == 32)
    }

    @Test("中繼回收連線:每次重連領新憑證,以同一個 session id 接回;斷線瞬間送的訊息補送,主機不漏不重複")
    func reconnectsAndResumesAfterTheRelayRecyclesTheConnection() async throws {
        let relay = FakeRelay()
        let sleeper = RecordingSleeper(fires: { _ in true })
        let session = try await transport(relay, sleep: sleeper.sleep).open(bearerToken: "t")
        let reader = Task { _ = try? await session.receive() }
        try await session.send("m1")
        try await waitUntil { relay.hostDelivered == ["m1"] }

        // 中繼回收(1006):app 還沒發現前又送了一則。
        relay.wires[0].deliver(.closed(code: 1006))
        try await session.send("m2")

        try await waitUntil { relay.log.connections == 2 && relay.log.resumeRequests.count == 2 && relay.hostDelivered == ["m1", "m2"] }
        let requests = relay.log.resumeRequests
        #expect(requests.count == 2)
        #expect(Set(requests.map(\.sessionID)).count == 1)
        #expect(relay.log.ticketsIssued == 2)
        #expect(relay.hostArrivals == [1, 2])
        reader.cancel()
        await session.close()
    }

    @Test("連到後台下發的 relayUrl:production 與 stage 各自取後台給的值,不拼路徑")
    func connectsToTheURLTheBackendGave() async throws {
        for url in ["wss://purrdr-relay.example.workers.dev", "wss://relay-stage.example.test"] {
            let relay = FakeRelay(relayURL: URL(string: url))
            let session = try await transport(relay).open(bearerToken: "t")
            await session.close()
            #expect(relay.log.connectedURLs.map(\.absoluteString) == [url])
        }
    }

    @Test("後台沒給 relayUrl(舊後台、尚未開通):明確失敗、不連線、不猜網址")
    func missingRelayURLFailsWithoutConnecting() async throws {
        let relay = FakeRelay(relayURL: nil)

        await #expect(throws: RelayEndpointError.notProvisioned) { _ = try await transport(relay).open(bearerToken: "t") }
        #expect(relay.log.connections == 0)
        #expect(relay.log.connectedURLs.isEmpty)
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

    @Test("relay_overloaded(權杖之後的明文錯誤):app 主動關閉,錯誤交給上層重連")
    func overloadedClosesSocket() async throws {
        let relay = FakeRelay()
        relay.enqueue(.overloadedAfterAuth)

        await #expect(throws: RelayConnectionError.overloaded) { _ = try await transport(relay).open(bearerToken: "t") }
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

    // MARK: - 握手階段等主機上線(#1197)

    @Test("握手時主機不在線(peer down):不送 hello、留在同一條連線;peer up 後才握手成功,只開一條連線、只領一次憑證")
    func waitsForPeerUpBeforeSendingHello() async throws {
        let relay = FakeRelay()
        relay.enqueue(.hostAbsent)
        let opening = Task { try await transport(relay).open(bearerToken: "t") }
        try await waitUntil { relay.log.connections == 1 }
        // 給握手機會(錯誤地)送出 hello;peer down 期間一則都不該送。
        for _ in 0..<200 { await Task.yield() }
        #expect(relay.wires[0].sentCount == 0)

        relay.hostComesOnline()
        let session = try await opening.value
        #expect(relay.log.connections == 1)
        #expect(relay.log.ticketsIssued == 1)
        #expect(relay.log.closedByApp == 0)
        await session.close()
    }

    @Test("一直沒有 peer up:到握手期限丟 unreachable,關閉 wire,期間從未送 hello")
    func neverComingOnlineEndsAsUnreachable() async throws {
        let relay = FakeRelay()
        relay.enqueue(.hostAbsent)
        let gate = RelayEstablishDeadlineTests.Gate()
        let transport = RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, tickets: relay, connecting: relay, handshakeTimeout: .seconds(30),
            deadlineSleep: { _ in await gate.wait() })
        let opening = Task { try await transport.open(bearerToken: "t") }
        try await waitUntil { relay.log.connections == 1 }

        gate.release()

        await #expect(throws: HostServiceError.unreachable) { _ = try await opening.value }
        #expect(relay.wires[0].sentCount == 0)
        #expect(relay.log.closedByApp == 1)
        #expect(relay.log.ticketsIssued == 1)
    }

    @Test("等 peer up 的期間取消:立刻結束並關閉 wire")
    func cancellationWhileWaitingForPeerUpClosesTheWire() async throws {
        let relay = FakeRelay()
        relay.enqueue(.hostAbsent)
        let opening = Task { try await transport(relay, timeout: .seconds(3600)).open(bearerToken: "t") }
        try await waitUntil { relay.log.connections == 1 }

        opening.cancel()

        await #expect(throws: CancellationError.self) { _ = try await opening.value }
        try await waitUntil { relay.log.closedByApp == 1 }
        #expect(relay.wires[0].sentCount == 0)
    }

    @Test("握手時主機已在線(一開始就 peer up):行為不變,一次握手完成")
    func hostAlreadyOnlineHandshakesImmediately() async throws {
        let relay = FakeRelay()
        let session = try await transport(relay).open(bearerToken: "t")
        #expect(relay.log.connections == 1)
        #expect(relay.log.ticketsIssued == 1)
        await session.close()
    }
}
