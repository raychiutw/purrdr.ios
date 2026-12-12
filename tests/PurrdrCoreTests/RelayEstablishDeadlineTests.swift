import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 中繼連線建立的取消與錯誤分類(#1068):外層取消立刻返回並關閉 wire(不等卡住的呼叫配合取消);
/// 握手失敗依確定性與否對應成不同的錯誤;期限與取消的競賽用注入的 `deadlineSleep` 決定性指定。
@Suite("中繼建立連線:取消、競賽與錯誤分類", .timeLimit(.minutes(1)))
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

        func connect(to url: URL, room: String, appKey: String) async throws -> any RelayWireSession { wire }
    }

    private func transport(
        _ relay: FakeRelay, credentials: (any RelayCredentialProviding)? = nil, connecting: (any RelayWireConnecting)? = nil,
        timeout: Duration
    ) -> RelayHostServiceTransport {
        RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, credentials: credentials ?? relay, connecting: connecting ?? relay, handshakeTimeout: timeout)
    }

    @Test("外層取消:立刻丟取消並關閉 wire")
    func cancellationClosesTheWire() async throws {
        let relay = FakeRelay()
        let wire = StubbornWire()
        let opening = Task {
            try await transport(relay, connecting: StubbornReceiveConnecting(wire: wire), timeout: .seconds(3600)).open(bearerToken: "t")
        }
        try await waitUntil { relay.log.credentialsIssued == 1 }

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

    @Test("完整競賽:握手協商完成、complete() 通過之後期限才搶到結果:wire 仍被關閉,不留名額(#1116)")
    func deadlineWinningAfterCompleteStillClosesTheWire() async throws {
        let relay = FakeRelay()
        let gate = Gate()
        let transport = RelayHostServiceTransport(
            hostPublicKey: relay.hostPublicKey, credentials: relay, connecting: relay, handshakeTimeout: .seconds(3600),
            deadlineSleep: { _ in await gate.wait() },
            afterComplete: {
                // complete() 已通過:此刻讓期限到,並等競賽把工作取消(期限贏了),closure 之後才返回 link。
                gate.release()
                await pollWhile { !Task.isCancelled }
            })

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
