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
    private static let pairingAppKey = String(repeating: "ef", count: 32)
    private static let serviceURL = "https://relay.example.test"

    private func invitation(for relay: FakePairingRelay, fingerprint: String? = nil) throws -> RelayPairingInvitation {
        let pinned = fingerprint ?? RelayPairingInvitation.fingerprint(ofHostPublicKey: relay.hostPublicKey)
        let link = "purrdr://pair?address=&code=K7QM-2XPA&relay_key_hash=\(Self.keyHash)&host_fingerprint=\(pinned)"
            + "&relay_url=https%3A%2F%2Frelay.example.test&pairing_app_key=\(Self.pairingAppKey)"
        let url = try #require(URL(string: link))
        return try #require(RelayPairingInvitation(link: url))
    }

    private func client(_ relay: FakePairingRelay) -> RelayPairingClient {
        RelayPairingClient(connecting: relay, handshakeTimeout: .seconds(5))
    }

    private func collect(_ stream: AsyncThrowingStream<RelayPairingStatus, any Error>) async throws -> [RelayPairingStatus] {
        var statuses: [RelayPairingStatus] = []
        for try await status in stream { statuses.append(status) }
        return statuses
    }

    @Test("待核准再核准:依序收到狀態,拿到裝置權杖;加密訊息只有種類 11 配對請求與種類 13 揭露")
    func pendingThenApproved() async throws {
        let relay = FakePairingRelay(script: .statuses([
            .pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z"),
            .approved(deviceToken: "purrdr_dt_abc"),
        ]))

        let statuses = try await collect(
            client(relay).pair(
                invitation: try invitation(for: relay), deviceName: "Ray 的 iPhone"))

        let log = relay.log
        let code = try #require(log.verificationCode)
        // 顯示的驗證碼與主機照同一套規則算出的相同。
        #expect(statuses == [
            .pending(verificationCode: code, expiresAt: "2026-12-07T10:10:00Z"),
            .approved(deviceToken: "purrdr_dt_abc"),
        ])
        // 連線用 QR 的中繼網址、房間 id 與配對用 app 金鑰,不需要會員或權杖。
        #expect(log.urls.map(\.absoluteString) == ["wss://relay.example.test"])
        #expect(log.rooms == [Self.keyHash])
        #expect(log.appKeys == [Self.pairingAppKey])
        #expect(log.plaintexts.map(\.first) == [11, 13])
        let request = try RelayPairingCodec.decodeRequest(try #require(log.plaintexts.first))
        #expect(request.pairingCode == "K7QM-2XPA")
        #expect(request.deviceName == "Ray 的 iPhone")
        #expect(request.deviceApproval)
        #expect(log.revealMatchesCommitment == true)
        // 結束狀態之後 app 主動關閉,中繼才會釋放名額。
        #expect(log.closedByApp == 1)
    }

    @Test("握手核對指紋通過後交出主機公鑰(核准後存成身分釘選,#1045);指紋不符時不交出")
    func hostPublicKeyHandedOverAfterFingerprintCheck() async throws {
        let relay = FakePairingRelay(script: .statuses([.pending(verificationCode: "", expiresAt: "2026-12-07T10:10:00Z"), .approved(deviceToken: "t")]))
        let received = Mutex<[Data]>([])

        _ = try await collect(
            client(relay).pair(
                invitation: try invitation(for: relay), deviceName: "iPhone",
                onHostPublicKey: { key in received.withLock { $0.append(key) } }))
        #expect(received.withLock { $0 } == [relay.hostPublicKey])

        let mismatched = FakePairingRelay(script: .statuses([]))
        let none = Mutex<[Data]>([])
        await #expect(throws: RelayPairingError.hostFingerprintMismatch) {
            _ = try await collect(
                client(mismatched).pair(
                    invitation: try invitation(for: mismatched, fingerprint: String(repeating: "00", count: 32)), deviceName: "iPhone",
                    onHostPublicKey: { key in none.withLock { $0.append(key) } }))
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
                client(relay).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone"))
            #expect(statuses == [terminal])
        }
    }

    @Test("主機回覆的公鑰與 QR 指紋不符:中止,不送 Noise 第一則、不送配對請求,並關閉連線")
    func fingerprintMismatchAbortsBeforeNoise() async throws {
        let relay = FakePairingRelay(script: .statuses([.approved(deviceToken: "x")]))
        let wrongFingerprint = String(repeating: "00", count: 32)

        await #expect(throws: RelayPairingError.hostFingerprintMismatch) {
            _ = try await collect(
                client(relay).pair(
                    invitation: try invitation(for: relay, fingerprint: wrongFingerprint), deviceName: "iPhone"))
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
                client(relay).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone"))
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
                client(mitm).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone"))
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
                client(relay).pair(
                    invitation: try invitation(for: pinned), deviceName: "iPhone"))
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
                client(relay).pair(
                    invitation: bare, deviceName: "iPhone"))
        }
        #expect(relay.log.connections == 0)
    }

    @Test("沒有登入也能配對:不需要會員,直接連線")
    func worksWithoutMember() async throws {
        let relay = FakePairingRelay(script: .statuses([.pending(verificationCode: "", expiresAt: "2026-12-07T10:10:00Z"), .approved(deviceToken: "purrdr_dt_abc", appKey: Self.pairingAppKey)]))

        let statuses = try await collect(client(relay).pair(invitation: try invitation(for: relay), deviceName: "iPhone"))

        #expect(statuses.last == .approved(deviceToken: "purrdr_dt_abc", appKey: Self.pairingAppKey))
        #expect(relay.log.connections == 1)
    }

    @Test("核准事件帶這台裝置的 app 金鑰:原樣交出,之後以它連線")
    func approvalCarriesTheAppKey() async throws {
        let appKey = String(repeating: "12", count: 32)
        let relay = FakePairingRelay(script: .statuses([.pending(verificationCode: "", expiresAt: "2026-12-07T10:10:00Z"), .approved(deviceToken: "purrdr_dt_abc", appKey: appKey)]))

        let statuses = try await collect(client(relay).pair(invitation: try invitation(for: relay), deviceName: "iPhone"))

        #expect(statuses.last == .approved(deviceToken: "purrdr_dt_abc", appKey: appKey))
    }

    @Test("QR 沒有中繼欄位:不連線,明確失敗")
    func missingRelayFieldsDoNotConnect() async throws {
        let relay = FakePairingRelay(script: .statuses([]))
        let url = try #require(URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA"))
        let withoutRelay = try #require(RelayPairingInvitation(link: url))

        await #expect(throws: RelayPairingError.invitationLacksRelay) {
            _ = try await collect(client(relay).pair(invitation: withoutRelay, deviceName: "iPhone"))
        }
        #expect(relay.log.connections == 0)
    }

    @Test("待核准期間掉線:拋 connectionLost,不重連(沒有接回,要用新配對碼重來)")
    func dropWhilePendingDoesNotReconnect() async throws {
        let relay = FakePairingRelay(script: .statusesThenClose([.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")]))
        let stream = client(relay).pair(
            invitation: try invitation(for: relay), deviceName: "iPhone")
        var seen: [RelayPairingStatus] = []
        var failure: (any Error)?

        do {
            for try await status in stream { seen.append(status) }
        } catch {
            failure = error
        }

        let code = try #require(relay.log.verificationCode)
        #expect(seen == [.pending(verificationCode: code, expiresAt: "2026-12-07T10:10:00Z")])
        #expect(failure as? RelayPairingError == .connectionLost)
        #expect(relay.log.connections == 1)
        #expect(relay.log.closedByApp == 1)
    }

    @Test("中繼斷線(沒有任何狀態):拋 connectionLost")
    func wireDropsBeforeAnyStatus() async throws {
        let relay = FakePairingRelay(script: .closeImmediately)

        await #expect(throws: RelayPairingError.connectionLost) {
            _ = try await collect(
                client(relay).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone"))
        }
    }

    @Test("主機送了不該出現的訊息種類:拋 unexpectedMessage 並關閉連線")
    func unexpectedKind() async throws {
        let relay = FakePairingRelay(script: .unexpectedKind)

        await #expect(throws: RelayPairingError.unexpectedMessage) {
            _ = try await collect(
                client(relay).pair(
                    invitation: try invitation(for: relay), deviceName: "iPhone"))
        }
        #expect(relay.log.closedByApp == 1)
    }

    @Test("主機的 ping 回 pong,之後照常收狀態")
    func answersPing() async throws {
        let relay = FakePairingRelay(script: .pingThenStatuses([.denied]))

        let statuses = try await collect(
            client(relay).pair(
                invitation: try invitation(for: relay), deviceName: "iPhone"))

        #expect(statuses == [.denied])
        #expect(relay.log.pongs == 1)
    }

    @Test("呼叫端放掉串流(取消):主動關閉中繼連線")
    func cancellingClosesTheWire() async throws {
        let relay = FakePairingRelay(script: .statuses([.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")]))
        let stream = client(relay).pair(
            invitation: try invitation(for: relay), deviceName: "iPhone")

        let reader = Task {
            for try await _ in stream {}
        }
        // 等到主機收到配對請求,再取消。
        try await pollWhile { relay.log.plaintexts.isEmpty }
        reader.cancel()
        _ = try? await reader.value
        try await pollWhile { relay.log.closedByApp == 0 }

        #expect(relay.log.closedByApp == 1)
        #expect(relay.log.connections == 1)
    }
}
