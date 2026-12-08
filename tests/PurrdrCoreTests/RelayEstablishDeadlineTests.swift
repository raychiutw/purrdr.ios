import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 中繼連線建立的期限與錯誤分類(#1068):逾時涵蓋領憑證、連線與握手,到期立刻返回並關閉 wire(不等卡住的呼叫配合取消);
/// 握手失敗依確定性與否對應成不同的錯誤。
@Suite("中繼建立連線:逾時涵蓋全程、立刻返回、錯誤分類", .timeLimit(.minutes(1)))
struct RelayEstablishDeadlineTests {
    /// 不理會取消、直到 `release()` 才返回的閘門(模擬卡住又不回應取消的網路呼叫)。
    final class Gate: Sendable {
        private struct State {
            var released = false
            var waiting: CheckedContinuation<Void, Never>?
        }

        private let state = Mutex(State())

        func wait() async {
            await withCheckedContinuation { (waiting: CheckedContinuation<Void, Never>) in
                let resumeNow: Bool = state.withLock { state in
                    if state.released { return true }
                    state.waiting = waiting
                    return false
                }
                if resumeNow { waiting.resume() }
            }
        }

        func release() {
            let waiting: CheckedContinuation<Void, Never>? = state.withLock { state in
                state.released = true
                let current = state.waiting
                state.waiting = nil
                return current
            }
            waiting?.resume()
        }
    }

    /// 領憑證卡在閘門上;放行後才交給真的假中繼。
    struct StubbornTickets: RelayTicketProviding {
        let gate: Gate
        let relay: FakeRelay

        func ticket() async throws -> RelayTicketGrant {
            await gate.wait()
            return try await relay.ticket()
        }
    }

    /// 連線卡在閘門上;放行後才交給真的假中繼。
    struct StubbornConnecting: RelayWireConnecting {
        let gate: Gate
        let relay: FakeRelay

        func connect(to url: URL, ticket: String) async throws -> any RelayWireSession {
            await gate.wait()
            return try await relay.connect(to: url, ticket: ticket)
        }
    }

    /// 握手時 `receive()` 卡住、不理會取消,只有 `close()` 才會讓它返回(像真的 WebSocket)。
    final class StubbornWire: RelayWireSession, Sendable {
        private let gate = Gate()
        private let closeCount = Mutex(0)

        var closes: Int { closeCount.withLock { $0 } }

        func send(_ data: Data) async throws {}

        func receive() async throws -> RelayWireMessage {
            await gate.wait()
            return .closed(code: 1000)
        }

        func sendPing() async throws {}

        func close() async {
            closeCount.withLock { $0 += 1 }
            gate.release()
        }
    }

    struct StubbornReceiveConnecting: RelayWireConnecting {
        let wire: StubbornWire

        func connect(to url: URL, ticket: String) async throws -> any RelayWireSession { wire }
    }

    private func transport(
        _ relay: FakeRelay, tickets: (any RelayTicketProviding)? = nil, connecting: (any RelayWireConnecting)? = nil,
        timeout: Duration = .milliseconds(300)
    ) -> RelayHostServiceTransport {
        RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, tickets: tickets ?? relay, connecting: connecting ?? relay, handshakeTimeout: timeout)
    }

    @Test("領憑證卡住:逾時到就返回 unreachable(不等領憑證配合取消);放行後晚到的連線被關掉")
    func ticketStallIsBoundedByTheDeadline() async throws {
        let relay = FakeRelay()
        let gate = Gate()
        let started = ContinuousClock.now

        await #expect(throws: HostServiceError.unreachable) {
            _ = try await transport(relay, tickets: StubbornTickets(gate: gate, relay: relay)).open(bearerToken: "t")
        }

        #expect(ContinuousClock.now - started < .seconds(10))
        gate.release()
        // 晚到的憑證接著連上中繼,但這次建立已經放棄:那條 wire 要被關掉,不留名額。
        try await waitUntil { relay.log.closedByApp == 1 }
    }

    @Test("連線卡住:逾時到就返回 unreachable;放行後晚到的 wire 被關掉")
    func connectStallIsBoundedByTheDeadline() async throws {
        let relay = FakeRelay()
        let gate = Gate()

        await #expect(throws: HostServiceError.unreachable) {
            _ = try await transport(relay, connecting: StubbornConnecting(gate: gate, relay: relay)).open(bearerToken: "t")
        }

        gate.release()
        try await waitUntil { relay.log.closedByApp == 1 }
    }

    @Test("握手卡在不理會取消的 receive:到期立刻返回並關閉 wire(關閉才讓卡住的 receive 返回)")
    func stuckReceiveDoesNotDelayTheDeadline() async throws {
        let relay = FakeRelay()
        let wire = StubbornWire()
        let started = ContinuousClock.now

        await #expect(throws: HostServiceError.unreachable) {
            _ = try await transport(relay, connecting: StubbornReceiveConnecting(wire: wire)).open(bearerToken: "t")
        }

        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(wire.closes == 1)
    }

    @Test("外層取消:立刻丟取消並關閉 wire")
    func cancellationClosesTheWire() async throws {
        let relay = FakeRelay()
        let wire = StubbornWire()
        let opening = Task {
            try await transport(relay, connecting: StubbornReceiveConnecting(wire: wire), timeout: .seconds(3600)).open(bearerToken: "t")
        }
        try await waitUntil { relay.log.ticketsIssued == 1 }

        opening.cancel()

        await #expect(throws: CancellationError.self) { _ = try await opening.value }
        try await waitUntil { wire.closes == 1 }
    }

    @Test("確定性的握手失敗與可重試的明文錯誤用不同的錯誤區分", arguments: [
        ("relay_device_limit", RelayConnectionError.deviceLimit),
        ("relay_overloaded", RelayConnectionError.overloaded),
        ("relay_unsupported_suite", RelayConnectionError.unsupportedSuite),
        ("relay_unsupported_version", RelayConnectionError.unsupportedResumeVersion),
        ("relay_handshake_failed", RelayConnectionError.handshakeFailed),
    ])
    func plaintextErrorsAreClassified(code: String, expected: RelayConnectionError) async throws {
        let relay = FakeRelay()
        relay.enqueue(.rejectHello(code: code))

        await #expect(throws: expected) { _ = try await transport(relay, timeout: .seconds(5)).open(bearerToken: "t") }
        #expect(relay.log.closedByApp == 1)
    }

    @Test("握手剛完成(complete 之後)期限或取消才搶到結果:abandon 仍交出 wire 讓呼叫端關閉,不留名額")
    func abandonAfterCompleteStillHandsBackTheWire() async throws {
        let attempt = RelayEstablishAttempt()
        let wire = StubbornWire()
        #expect(attempt.attach(wire))
        #expect(attempt.complete())

        // complete 之後 closure 不會再丟錯;catch 走到就代表結果被期限或取消搶走、連線不會交給呼叫端。
        let handedBack = attempt.abandon()

        #expect(handedBack != nil)
        await handedBack?.close()
        #expect(wire.closes == 1)
    }

    /// 包住假中繼的 wire:收到第三則二進位資料(接回回覆,也就是 `negotiate` 的最後一步)時,
    /// 先讓期限到,等到這次競賽已經把握手工作取消(期限贏了),才把回覆交出去。
    /// 於是 closure 仍會走完 `complete()` 並返回 link,但結果已被期限搶走。
    final class DeadlineWinsAfterNegotiation: RelayWireSession, Sendable {
        private let inner: any RelayWireSession
        private let fireDeadline: @Sendable () -> Void
        private let binaryCount = Mutex(0)

        init(_ inner: any RelayWireSession, fireDeadline: @escaping @Sendable () -> Void) {
            self.inner = inner
            self.fireDeadline = fireDeadline
        }

        func send(_ data: Data) async throws { try await inner.send(data) }

        func receive() async throws -> RelayWireMessage {
            let message = try await inner.receive()
            guard case .binary = message else { return message }
            let count = binaryCount.withLock { value in
                value += 1
                return value
            }
            if count == 3 {
                fireDeadline()
                // 等期限的結果落定:競賽取消了這個工作(最多等 5 秒,避免測試卡死)。
                for _ in 0..<500 where !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            }
            return message
        }

        func sendPing() async throws { try await inner.sendPing() }
        func close() async { await inner.close() }
    }

    struct WrappingConnecting: RelayWireConnecting {
        let relay: FakeRelay
        let fireDeadline: @Sendable () -> Void

        func connect(to url: URL, ticket: String) async throws -> any RelayWireSession {
            DeadlineWinsAfterNegotiation(try await relay.connect(to: url, ticket: ticket), fireDeadline: fireDeadline)
        }
    }

    @Test("完整競賽:握手協商完成、complete() 通過之後期限才搶到結果:wire 仍被關閉,不留名額(#1116)")
    func deadlineWinningAfterCompleteStillClosesTheWire() async throws {
        let relay = FakeRelay()
        let gate = Gate()
        let transport = RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, tickets: relay,
            connecting: WrappingConnecting(relay: relay, fireDeadline: { gate.release() }),
            handshakeTimeout: .seconds(3600), deadlineSleep: { _ in await gate.wait() })

        await #expect(throws: HostServiceError.unreachable) { _ = try await transport.open(bearerToken: "t") }

        // 連線已握手成功(主機看到接回請求),但結果被期限搶走、沒有交給呼叫端:app 必須主動關閉。
        #expect(relay.log.resumeRequests.count == 1)
        try await waitUntil { relay.log.closedByApp == 1 }
    }

    @Test("主機的其他明文錯誤碼:可重試的連線中斷(不是確定性的握手失敗)")
    func unknownHostRejectionIsRetryable() async throws {
        let relay = FakeRelay()
        relay.enqueue(.rejectHello(code: "relay_something_new"))

        await #expect(throws: HostServiceError.connectionLost) { _ = try await transport(relay, timeout: .seconds(5)).open(bearerToken: "t") }
        #expect(relay.log.closedByApp == 1)
    }
}
