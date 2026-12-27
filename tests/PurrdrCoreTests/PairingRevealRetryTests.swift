import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 揭露亂數(`POST /v1/pair/reveal`)的重送與期限:暫時失敗以同一個亂數重送,收到主機亂數 25 秒後不再送、30 秒後結束。
/// 離開時作廢(`POST /v1/revoke`)最多再試一次。
@Suite("配對:揭露的重送")
struct PairingRevealRetryTests {
    enum Answer: Sendable { case unreachable, hangs, status(Int, retryAfter: Int? = nil), accepted }

    private final class RevealHTTP: HostServiceHTTPSending {
        let host = PairingHostSide()
        private let state: Mutex<(answers: [Answer], bodies: [Data?])>
        init(_ answers: [Answer]) { state = Mutex((answers, [])) }
        var bodies: [Data?] { state.withLock { $0.bodies } }

        func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
        func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
            guard url.path() == "/v1/pair/reveal" else {
                return try #require(host.respond(to: url, body: body, deviceToken: "tok"))
            }
            let answer = try state.withLock { state in
                state.bodies.append(body)
                return try state.answers.count > 1 ? state.answers.removeFirst() : state.answers.element(at: 0)
            }
            switch answer {
            case .unreachable: throw HostServiceError.unreachable
            case .hangs:
                try await suspendUntilCancelled()
                throw CancellationError()
            case .status(let status, let retryAfter): return HostServiceHTTPResponse(status: status, body: Data(), retryAfterSeconds: retryAfter)
            case .accepted: return try #require(host.respond(to: url, body: body, deviceToken: "tok"))
            }
        }
    }

    private let clock = SimulatedClock()

    private func start(_ http: RevealHTTP) -> Task<PairedDevice, any Error> {
        let start = ContinuousClock.now
        let now = clock.now
        let pairing = HostServicePairing(http: http, sleep: clock.sleep) {
            start + .seconds(now().timeIntervalSince(SimulatedClock.start))
        }
        return Task { try await pairing.pair(address: PairingCodeBindingTests.address, pairingCode: "K7QM-2XPA", deviceName: "iPhone") }
    }

    /// 等到送了 `sends` 次、最早的等待在 `deadline`,再把時間推到那裡。
    private func advance(_ http: RevealHTTP, sends: Int, to deadline: Duration) async throws {
        try await pollWhile { [clock] in
            let next = await clock.nextDeadline
            return http.bodies.count != sends || next != deadline
        }
        #expect(http.bodies.count == sends)
        await clock.advance(to: deadline)
    }

    @Test("連不上、限流(照 Retry-After)、主機忙:以同一個亂數重送,收下後交出驗證碼")
    func retriesWithTheSameNonce() async throws {
        let http = RevealHTTP([.unreachable, .status(429, retryAfter: 3), .status(503), .accepted])
        let pairing = start(http)

        try await advance(http, sends: 1, to: .seconds(1))
        try await advance(http, sends: 2, to: .seconds(4))
        try await advance(http, sends: 3, to: .seconds(5))
        let device = try await pairing.value

        #expect(http.bodies.count == 4)
        #expect(Set(http.bodies).count == 1)
        #expect(PairingCodeBindingTests.shownCode(device) == http.host.verificationCode)
    }

    @Test("限流沒說要等多久:等 5 秒")
    func rateLimitedWithoutRetryAfterWaitsFiveSeconds() async throws {
        let http = RevealHTTP([.status(429), .accepted])
        let pairing = start(http)

        try await advance(http, sends: 1, to: .seconds(5))

        #expect(PairingCodeBindingTests.shownCode(try await pairing.value) != nil)
    }

    @Test("要等到 25 秒之後才能再送:直接結束,不重新配對")
    func doesNotSendAfterTheLimit() async {
        let http = RevealHTTP([.status(429, retryAfter: 60)])

        await #expect(throws: HostPairingError.timedOut) { _ = try await start(http).value }

        #expect(http.bodies.count == 1)
    }

    private static func error(_ code: String) -> Data { Data(#"{"type":"error","code":"\#(code)","message":"x"}"#.utf8) }

    private func discard(_ http: DeviceApprovalPairingTests.RecordingHTTP) async throws {
        try await HostServicePairing.untimed(http: http).discardPending(address: PairingCodeBindingTests.address, deviceToken: "tok")
    }

    @Test("離開時作廢:主機作廢了、已作廢過、不認得這把權杖都算完成,只送一次", arguments: [
        (204, ""), (401, "device_token_revoked"), (401, "device_token_invalid"),
    ])
    func discardIsDone(status: Int, code: String) async throws {
        let http = DeviceApprovalPairingTests.RecordingHTTP([HostServiceHTTPResponse(status: status, body: code.isEmpty ? Data() : Self.error(code))])
        try await discard(http)
        #expect(http.requests.map(\.url.path) == ["/v1/revoke"])
    }

    @Test("離開時作廢:舊版主機服務不支援、轉址或看不懂:不重試", arguments: [(401, "device_pending_approval"), (307, ""), (404, "")])
    func discardIsNotRetried(status: Int, code: String) async {
        let http = DeviceApprovalPairingTests.RecordingHTTP([HostServiceHTTPResponse(status: status, body: code.isEmpty ? Data() : Self.error(code))])
        await #expect(throws: (any Error).self) { try await discard(http) }
        #expect(http.requests.count == 1)
    }

    @Test("離開時作廢:主機忙就再試一次,最多兩次", arguments: [500, 503])
    func discardRetriesOnce(status: Int) async throws {
        let busy = HostServiceHTTPResponse(status: status, body: Data())
        let recovers = DeviceApprovalPairingTests.RecordingHTTP([busy, HostServiceHTTPResponse(status: 204, body: Data())])
        try await discard(recovers)
        #expect(recovers.requests.count == 2)

        let stuck = DeviceApprovalPairingTests.RecordingHTTP([busy, busy, busy])
        await #expect(throws: HostServiceError.unreachable) { try await discard(stuck) }
        #expect(stuck.requests.count == 2)
    }

    private final class LostHTTP: HostServiceHTTPSending {
        let hangs: Bool
        private let state = Mutex<[TLSKeyFingerprint?]>([])
        init(hangs: Bool) { self.hangs = hangs }
        var pins: [TLSKeyFingerprint?] { state.withLock { $0 } }
        func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
        func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
            try await post(url, bearerToken: bearerToken, body: body, tlsPin: nil)
        }
        func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
            state.withLock { $0.append(tlsPin) }
            if hangs { try await suspendUntilCancelled() }
            throw HostServiceError.connectionLost
        }
    }

    @Test("離開時作廢:斷線或沒有回應再試一次,兩次都釘同一把 TLS 金鑰", arguments: [false, true])
    func discardRetriesAfterLosingTheConnection(hangs: Bool) async throws {
        let http = LostHTTP(hangs: hangs)
        var address = PairingCodeBindingTests.address
        address.tlsPin = TLSPinningTests.pinA
        let pairing = HostServicePairing(http: http, sleep: clock.sleep)
        let discarding = Task { [address] in try await pairing.discardPending(address: address, deviceToken: "tok") }

        for deadline: Duration in hangs ? [.seconds(4), .seconds(5), .seconds(9)] : [.seconds(1)] {
            try await pollWhile { [clock] in await clock.nextDeadline != deadline }
            await clock.advance(to: deadline)
        }

        await #expect(throws: HostServiceError.unreachable) { try await discarding.value }
        #expect(http.pins == [TLSPinningTests.pinA, TLSPinningTests.pinA])
    }

    @Test("一直沒有回應:每次請求 10 秒、隔 1 秒重送,30 秒結束")
    func endsAtThirtySeconds() async throws {
        let http = RevealHTTP([.hangs])
        let pairing = start(http)

        try await advance(http, sends: 1, to: .seconds(10))
        try await advance(http, sends: 1, to: .seconds(11))
        try await advance(http, sends: 2, to: .seconds(21))
        try await advance(http, sends: 2, to: .seconds(22))
        try await advance(http, sends: 3, to: .seconds(30))

        await #expect(throws: HostPairingError.timedOut) { _ = try await pairing.value }
        #expect(http.bodies.count == 3)
    }
}
