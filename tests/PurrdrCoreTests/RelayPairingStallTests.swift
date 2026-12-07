import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 純中繼配對的期限與取消(#1068 同一類問題):URLSession 的 receive 不理會取消,只有關閉 wire 才會返回。
@Suite("純中繼配對:逾時與取消不等卡住的 receive", .timeLimit(.minutes(1)))
struct RelayPairingStallTests {
    private static let keyHash = String(repeating: "ab", count: 32)
    private static let member = Member(id: "m1", identities: [], relayMode: true)

    /// 前 `passing` 次 receive 轉給真的假中繼,之後的 receive 卡住、不理會取消,只有 `close()` 才返回(像真的 WebSocket)。
    final class StallingWire: RelayWireSession, Sendable {
        private let inner: any RelayWireSession
        private let passing: Int
        private let received = Mutex(0)
        private let gate = RelayEstablishDeadlineTests.Gate()
        private let closeCount = Mutex(0)

        init(inner: any RelayWireSession, passing: Int) {
            self.inner = inner
            self.passing = passing
        }

        var closes: Int { closeCount.withLock { $0 } }

        func send(_ data: Data) async throws { try await inner.send(data) }

        func receive() async throws -> RelayWireMessage {
            let count = received.withLock { state -> Int in
                state += 1
                return state
            }
            if count <= passing { return try await inner.receive() }
            await gate.wait()
            return .closed(code: 1000)
        }

        func sendPing() async throws {}

        func close() async {
            closeCount.withLock { $0 += 1 }
            gate.release()
            await inner.close()
        }
    }

    final class WireBox: Sendable {
        let wire = Mutex<StallingWire?>(nil)
    }

    struct Connecting: RelayWireConnecting {
        let relay: FakePairingRelay
        let passing: Int
        let made: WireBox

        func connect(to url: URL, ticket: String) async throws -> any RelayWireSession {
            let wire = StallingWire(inner: try await relay.connect(to: url, ticket: ticket), passing: passing)
            made.wire.withLock { $0 = wire }
            return wire
        }
    }

    private func invitation(for relay: FakePairingRelay) throws -> RelayPairingInvitation {
        let pinned = RelayPairingInvitation.fingerprint(ofHostPublicKey: relay.hostPublicKey)
        let link = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA&relay_key_hash=\(Self.keyHash)&host_fingerprint=\(pinned)"
        let url = try #require(URL(string: link))
        return try #require(RelayPairingInvitation(link: url))
    }

    private func client(_ connecting: Connecting, timeout: Duration) -> RelayPairingClient {
        RelayPairingClient(tickets: { _ in FakePairingTickets() }, connecting: connecting, handshakeTimeout: timeout)
    }

    @Test("握手卡在不理會取消的 receive:逾時到就返回 unreachable 並關閉 wire")
    func handshakeStallIsBoundedByTheTimeout() async throws {
        let relay = FakePairingRelay(script: .statuses([]))
        let made = WireBox()
        let connecting = Connecting(relay: relay, passing: 0, made: made)
        let started = ContinuousClock.now

        await #expect(throws: HostServiceError.unreachable) {
            for try await _ in client(connecting, timeout: .milliseconds(300)).pair(
                invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member) {}
        }

        #expect(ContinuousClock.now - started < .seconds(10))
        try await waitUntil { (made.wire.withLock { $0?.closes ?? 0 }) >= 1 }
    }

    @Test("讀狀態卡在不理會取消的 receive:串流被放掉(取消)時關閉 wire")
    func cancellingWhileReadingStatusesClosesTheWire() async throws {
        let relay = FakePairingRelay(script: .statuses([.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")]))
        let made = WireBox()
        // 握手 2 次 receive + 1 個 pending 狀態通過,之後卡住。
        let connecting = Connecting(relay: relay, passing: 3, made: made)
        let stream = client(connecting, timeout: .seconds(30)).pair(
            invitation: try invitation(for: relay), deviceName: "iPhone", member: Self.member)
        let gotFirst = Mutex(false)
        let reader = Task {
            for try await _ in stream { gotFirst.withLock { $0 = true } }
        }
        try await waitUntil { gotFirst.withLock { $0 } }
        // 使用者離開畫面:讀取的 task 被取消,串流放掉、onTermination 取消內部 task。
        reader.cancel()
        _ = try? await reader.value

        try await waitUntil { (made.wire.withLock { $0?.closes ?? 0 }) >= 1 }
    }
}
