import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 純中繼配對的連線端(#1044、ADR-0030):對假中繼(主機是獨立照規格寫的響應端)跑完整流程。
@Suite("純中繼配對:連線端")
struct RelayPairingClientTests {
    private static let keyHash = String(repeating: "ab", count: 32)
    private static let member = Member(id: "m1", identities: [], relayMode: true)

    private func invitation(for relay: FakePairingRelay, fingerprint: String? = nil) throws -> RelayPairingInvitation {
        let print = fingerprint ?? RelayPairingInvitation.fingerprint(ofHostPublicKey: relay.hostPublicKey)
        let link = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA&relay_key_hash=\(Self.keyHash)&host_fingerprint=\(print)"
        let url = try #require(URL(string: link))
        return try #require(RelayPairingInvitation(link: url))
    }

    private func client(_ relay: FakePairingRelay, tickets: FakePairingTickets) -> RelayPairingClient {
        RelayPairingClient(
            tickets: { keyHash in
                tickets.recordKeyHash(keyHash)
                return tickets
            }, connecting: relay, handshakeTimeout: .seconds(5))
    }

    private func collect(_ stream: AsyncThrowingStream<RelayPairingStatus, any Error>) async throws -> [RelayPairingStatus] {
        var statuses: [RelayPairingStatus] = []
        for try await status in stream { statuses.append(status) }
        return statuses
    }

    @Test("待核准再核准:依序收到狀態,拿到裝置權杖;第一個加密訊息是種類 11 配對請求")
    func pendingThenApproved() async throws {
        let relay = FakePairingRelay(script: .statuses([
            .pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z"),
            .approved(deviceToken: "purrdr_dt_abc"),
        ]))
        let tickets = FakePairingTickets()

        let statuses = try await collect(
            client(relay, tickets: tickets).pair(
                invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "Ray 的 iPhone", member: Self.member))

        #expect(statuses == [
            .pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z"),
            .approved(deviceToken: "purrdr_dt_abc"),
        ])
        #expect(tickets.requestedKeyHashes == [Self.keyHash])
        let log = relay.log
        #expect(log.plaintexts.count == 1)
        let request = try RelayPairingCodec.decodeRequest(try #require(log.plaintexts.first))
        #expect(request == RelayPairingRequest(pairingCode: "K7QM-2XPA", deviceName: "Ray 的 iPhone", deviceApproval: true))
        // 結束狀態之後 app 主動關閉,中繼才會釋放名額。
        #expect(log.closedByApp == 1)
    }

    @Test("被拒絕、過期、失敗:各自是結束狀態")
    func terminalStatuses() async throws {
        let cases: [RelayPairingStatus] = [
            .denied, .expired, .failed(.noApprovedDevice, retryAfterMs: nil), .failed(.rateLimited, retryAfterMs: 500),
        ]
        for terminal in cases {
            let relay = FakePairingRelay(script: .statuses([terminal]))
            let statuses = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: Self.member))
            #expect(statuses == [terminal])
        }
    }

    @Test("主機公鑰與 QR 指紋不符:擋下,不領憑證、不連線、不送配對請求")
    func fingerprintMismatchBlocksEverything() async throws {
        let relay = FakePairingRelay(script: .statuses([.approved(deviceToken: "x")]))
        let tickets = FakePairingTickets()
        let wrongFingerprint = String(repeating: "00", count: 32)

        await #expect(throws: RelayPairingError.hostFingerprintMismatch) {
            _ = try await collect(
                client(relay, tickets: tickets).pair(
                    invitation: try invitation(for: relay, fingerprint: wrongFingerprint), hostPublicKey: relay.hostPublicKey,
                    deviceName: "iPhone", member: Self.member))
        }
        #expect(tickets.ticketsIssued == 0)
        #expect(relay.log.connections == 0)
        #expect(relay.log.plaintexts.isEmpty)
    }

    @Test("握手拿到的主機公鑰不是 QR 釘選的那把:握手失敗,不送配對請求")
    func hostKeyNotMatchingHandshakeFails() async throws {
        // 指紋與提供的公鑰相符,但假主機實際用另一把金鑰(中間人):Noise 握手必然失敗。
        let relay = FakePairingRelay(hostStaticSecret: Data(repeating: 0x07, count: 32), script: .statuses([.approved(deviceToken: "x")]))
        let pinned = FakePairingRelay(hostStaticSecret: Data(repeating: 0x42, count: 32), script: .statuses([]))

        await #expect(throws: RelayConnectionError.handshakeFailed) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: pinned), hostPublicKey: pinned.hostPublicKey, deviceName: "iPhone", member: Self.member))
        }
        #expect(relay.log.plaintexts.isEmpty)
        #expect(relay.log.closedByApp == 1)
    }

    @Test("QR 沒有中繼欄位:不能純中繼配對,不連線")
    func invitationWithoutRelayFields() async throws {
        let relay = FakePairingRelay(script: .statuses([]))
        let bareURL = try #require(URL(string: "purrdr://pair?address=https%3A%2F%2Fa.example&code=K7QM-2XPA"))
        let bare = try #require(RelayPairingInvitation(link: bareURL))

        await #expect(throws: RelayPairingError.invitationLacksRelay) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: bare, hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: Self.member))
        }
        #expect(relay.log.connections == 0)
    }

    @Test("會員沒有開通中繼模式(或沒登入):不能純中繼配對,不領憑證")
    func relayModeRequired() async throws {
        let relay = FakePairingRelay(script: .statuses([]))
        for member in [Member(id: "m1", identities: [], relayMode: false), nil] {
            let tickets = FakePairingTickets()
            await #expect(throws: RelayPairingError.relayNotEnabled) {
                _ = try await collect(
                    client(relay, tickets: tickets).pair(
                        invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: member))
            }
            #expect(tickets.ticketsIssued == 0)
        }
        #expect(relay.log.connections == 0)
    }

    @Test("後台沒下發中繼網址:明確失敗")
    func missingRelayURL() async throws {
        let relay = FakePairingRelay(script: .statuses([]))

        await #expect(throws: RelayEndpointError.notProvisioned) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets(relayURL: nil)).pair(
                    invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: Self.member))
        }
        #expect(relay.log.connections == 0)
    }

    @Test("待核准期間掉線:拋 connectionLost,不重連(沒有接回,要用新配對碼重來)")
    func dropWhilePendingDoesNotReconnect() async throws {
        let relay = FakePairingRelay(script: .statusesThenClose([.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")]))
        let stream = client(relay, tickets: FakePairingTickets()).pair(
            invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: Self.member)
        var seen: [RelayPairingStatus] = []
        var failure: (any Error)?

        do {
            for try await status in stream { seen.append(status) }
        } catch {
            failure = error
        }

        #expect(seen == [.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")])
        #expect(failure as? RelayPairingError == .connectionLost)
        #expect(relay.log.connections == 1)
        #expect(relay.log.closedByApp == 1)
    }

    @Test("中繼斷線(沒有任何狀態):拋 connectionLost")
    func wireDropsBeforeAnyStatus() async throws {
        let relay = FakePairingRelay(script: .closeImmediately)

        await #expect(throws: RelayPairingError.connectionLost) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: Self.member))
        }
    }

    @Test("主機送了不該出現的訊息種類:拋 unexpectedMessage 並關閉連線")
    func unexpectedKind() async throws {
        let relay = FakePairingRelay(script: .unexpectedKind)

        await #expect(throws: RelayPairingError.unexpectedMessage) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: Self.member))
        }
        #expect(relay.log.closedByApp == 1)
    }

    @Test("主機的 ping 回 pong,之後照常收狀態")
    func answersPing() async throws {
        let relay = FakePairingRelay(script: .pingThenStatuses([.denied]))

        let statuses = try await collect(
            client(relay, tickets: FakePairingTickets()).pair(
                invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: Self.member))

        #expect(statuses == [.denied])
        #expect(relay.log.pongs == 1)
    }

    @Test("呼叫端放掉串流(取消):主動關閉中繼連線")
    func cancellingClosesTheWire() async throws {
        let relay = FakePairingRelay(script: .statuses([.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")]))
        let stream = client(relay, tickets: FakePairingTickets()).pair(
            invitation: try invitation(for: relay), hostPublicKey: relay.hostPublicKey, deviceName: "iPhone", member: Self.member)

        let reader = Task {
            for try await _ in stream {}
        }
        // 等到待核准送達,再取消。
        for _ in 0..<200 where relay.log.plaintexts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))
        reader.cancel()
        _ = try? await reader.value
        for _ in 0..<200 where relay.log.closedByApp == 0 { try await Task.sleep(for: .milliseconds(10)) }

        #expect(relay.log.closedByApp == 1)
        #expect(relay.log.connections == 1)
    }
}
