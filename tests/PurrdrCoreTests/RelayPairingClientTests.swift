import Foundation
import Synchronization
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 純中繼配對的連線端(#1044、ADR-0030):對假中繼(主機是獨立照規格寫的響應端)跑完整流程。
@Suite("純中繼配對:連線端")
struct RelayPairingClientTests {
    private static let keyHash = String(repeating: "ab", count: 32)
    private static let member = Member(id: "m1", identities: [], relayMode: true)

    private func invitation(for relay: FakePairingRelay, fingerprint: String? = nil) throws -> RelayPairingInvitation {
        let pinned = fingerprint ?? RelayPairingInvitation.fingerprint(ofHostPublicKey: relay.hostPublicKey)
        let link = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA&relay_key_hash=\(Self.keyHash)&host_fingerprint=\(pinned)"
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
                invitation: try invitation(for: relay), deviceName: "Ray 的 iPhone", member: Self.member))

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

    @Test("握手核對指紋通過後交出主機公鑰(核准後存成身分釘選,#1045);指紋不符時不交出")
    func hostPublicKeyHandedOverAfterFingerprintCheck() async throws {
        let relay = FakePairingRelay(script: .statuses([.approved(deviceToken: "t")]))
        let received = Mutex<[Data]>([])

        _ = try await collect(
            client(relay, tickets: FakePairingTickets()).pair(
                invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member,
                onHostPublicKey: { key in received.withLock { $0.append(key) } }))
        #expect(received.withLock { $0 } == [relay.hostPublicKey])

        let mismatched = FakePairingRelay(script: .statuses([]))
        let none = Mutex<[Data]>([])
        await #expect(throws: RelayPairingError.hostFingerprintMismatch) {
            _ = try await collect(
                client(mismatched, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: mismatched, fingerprint: String(repeating: "00", count: 32)), deviceName: "iPhone",
                    member: Self.member, onHostPublicKey: { key in none.withLock { $0.append(key) } }))
        }
        #expect(none.withLock { $0 }.isEmpty)
    }

    @Test("被拒絕、過期、失敗:各自是結束狀態")
    func terminalStatuses() async throws {
        let cases: [RelayPairingStatus] = [
            .denied, .expired, .failed(.noApprovedDevice, retryAfterMs: nil), .failed(.noApproverAvailable, retryAfterMs: nil),
            .failed(.rateLimited, retryAfterMs: 500),
        ]
        for terminal in cases {
            let relay = FakePairingRelay(script: .statuses([terminal]))
            let statuses = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member))
            #expect(statuses == [terminal])
        }
    }

    @Test("主機回覆的公鑰與 QR 指紋不符:中止,不送 Noise 第一則、不送配對請求,並關閉連線")
    func fingerprintMismatchAbortsBeforeNoise() async throws {
        let relay = FakePairingRelay(script: .statuses([.approved(deviceToken: "x")]))
        let wrongFingerprint = String(repeating: "00", count: 32)

        await #expect(throws: RelayPairingError.hostFingerprintMismatch) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: relay, fingerprint: wrongFingerprint), deviceName: "iPhone", member: Self.member))
        }
        #expect(relay.log.noiseMessage1Seen == false)
        #expect(relay.log.plaintexts.isEmpty)
        #expect(relay.log.closedByApp == 1)
    }

    @Test("主機回覆沒有 host_public_key:無法開始握手,不送 Noise 第一則")
    func missingHostKeyCannotStart() async throws {
        let relay = FakePairingRelay(script: .statuses([.approved(deviceToken: "x")]), hostKeyReply: .omitted)

        await #expect(throws: RelayPairingError.hostPublicKeyMissing) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member))
        }
        #expect(relay.log.noiseMessage1Seen == false)
        #expect(relay.log.closedByApp == 1)
    }

    @Test("主機宣告另一把公鑰(中間人):指紋對不上,中止")
    func announcedForeignKeyIsRejected() async throws {
        let relay = FakePairingRelay(script: .statuses([]))
        let other = FakePairingRelay(hostStaticSecret: Data(repeating: 0x07, count: 32), script: .statuses([]))
        let foreign = other.hostPublicKey.map { String(format: "%02x", $0) }.joined()
        let mitm = FakePairingRelay(script: .statuses([]), hostKeyReply: .announced(foreign))

        await #expect(throws: RelayPairingError.hostFingerprintMismatch) {
            _ = try await collect(
                client(mitm, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member))
        }
        #expect(mitm.log.noiseMessage1Seen == false)
    }

    @Test("QR 指紋對得上但主機握手用的是另一把金鑰:Noise 驗證失敗,不送配對請求")
    func handshakeWithDifferentKeyFails() async throws {
        let pinned = FakePairingRelay(hostStaticSecret: Data(repeating: 0x42, count: 32), script: .statuses([]))
        let pinnedKey = pinned.hostPublicKey.map { String(format: "%02x", $0) }.joined()
        // 回覆宣告被釘選的公鑰(指紋對得上),實際握手卻用另一把靜態金鑰。
        let relay = FakePairingRelay(
            hostStaticSecret: Data(repeating: 0x07, count: 32), script: .statuses([.approved(deviceToken: "x")]), hostKeyReply: .announced(pinnedKey))

        await #expect(throws: RelayConnectionError.handshakeFailed) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: pinned), deviceName: "iPhone", member: Self.member))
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
                    invitation: bare, deviceName: "iPhone", member: Self.member))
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
                        invitation: try invitation(for: relay), deviceName: "iPhone", member: member))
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
                    invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member))
        }
        #expect(relay.log.connections == 0)
    }

    @Test("待核准期間掉線:拋 connectionLost,不重連(沒有接回,要用新配對碼重來)")
    func dropWhilePendingDoesNotReconnect() async throws {
        let relay = FakePairingRelay(script: .statusesThenClose([.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")]))
        let stream = client(relay, tickets: FakePairingTickets()).pair(
            invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member)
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
                    invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member))
        }
    }

    @Test("主機送了不該出現的訊息種類:拋 unexpectedMessage 並關閉連線")
    func unexpectedKind() async throws {
        let relay = FakePairingRelay(script: .unexpectedKind)

        await #expect(throws: RelayPairingError.unexpectedMessage) {
            _ = try await collect(
                client(relay, tickets: FakePairingTickets()).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member))
        }
        #expect(relay.log.closedByApp == 1)
    }

    @Test("主機的 ping 回 pong,之後照常收狀態")
    func answersPing() async throws {
        let relay = FakePairingRelay(script: .pingThenStatuses([.denied]))

        let statuses = try await collect(
            client(relay, tickets: FakePairingTickets()).pair(
                invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member))

        #expect(statuses == [.denied])
        #expect(relay.log.pongs == 1)
    }

    @Test("呼叫端放掉串流(取消):主動關閉中繼連線")
    func cancellingClosesTheWire() async throws {
        let relay = FakePairingRelay(script: .statuses([.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")]))
        let stream = client(relay, tickets: FakePairingTickets()).pair(
            invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member)

        let reader = Task {
            for try await _ in stream {}
        }
        // 等到主機收到配對請求,再取消。
        await pollWhile { relay.log.plaintexts.isEmpty }
        reader.cancel()
        _ = try? await reader.value
        await pollWhile { relay.log.closedByApp == 0 }

        #expect(relay.log.closedByApp == 1)
        #expect(relay.log.connections == 1)
    }
}
