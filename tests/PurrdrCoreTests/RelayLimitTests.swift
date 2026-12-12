import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 中繼模式的額度用完與裝置已滿(#980):錯誤分類、重撥等待、領憑證的錯誤碼對應。
@Suite("中繼模式:額度與裝置上限")
struct RelayLimitTests {
    /// 2026-12-07 10:00:00 UTC
    static let tenAM = Date(timeIntervalSince1970: 1_796_637_600)

    @Test("連線被中繼以 4429 關閉也算額度用完")
    func closeCodeIsQuota() {
        #expect(RelayConnectionError.quotaExhausted.isQuotaExhausted)
        #expect(RelayConnectionError.closed(code: 4429).isQuotaExhausted)
        #expect(!RelayConnectionError.closed(code: 1006).isQuotaExhausted)
        #expect(!RelayConnectionError.deviceLimit.isQuotaExhausted)
    }

    @Test("限制類錯誤:額度用完、裝置已滿、沒開通、4429 關閉;一般連線失敗不是")
    func limitClassification() {
        let errors: [RelayConnectionError] = [.quotaExhausted, .deviceLimit, .notEnabled, .closed(code: 4429)]
        for error in errors {
            #expect(error.isLimit, "\(error)")
        }
        #expect(!RelayConnectionError.handshakeFailed.isLimit)
        #expect(!RelayConnectionError.closed(code: 1006).isLimit)
    }

    @Test("重撥等待:額度用完到下一個 UTC 0:00,沒開通 1 小時,裝置已滿與其他 300 秒")
    func retryDelays() {
        #expect(RelayConnectionError.quotaExhausted.retryDelay(now: Self.tenAM) == 14 * 3600)
        #expect(RelayConnectionError.closed(code: 4429).retryDelay(now: Self.tenAM) == 14 * 3600)
        #expect(RelayConnectionError.notEnabled.retryDelay(now: Self.tenAM) == 3600)
        #expect(RelayConnectionError.deviceLimit.retryDelay(now: Self.tenAM) == 300)
        let midnight = Date(timeIntervalSince1970: 1_796_601_600)
        #expect(RelayConnectionError.quotaExhausted.retryDelay(now: midnight) == 86_400)
    }

    @Test("領憑證時沒登入:原樣丟 signedOut,不當成沒開通、不通知上層(#1067)")
    func signedOutIsNotNotEnabled() async throws {
        let backend = MemberSessionPushDevicesTests.FakeBackend([:])
        let session = MemberSession(transport: backend, tokenStore: InMemoryTokenStore())
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let notEnabledCalls = Mutex<Int>(0)
        let tickets = MemberRelayTickets(
            session: session, keyHash: String(repeating: "ab", count: 32), deviceID: deviceID,
            onNotEnabled: { notEnabledCalls.withLock { $0 += 1 } })

        await #expect(throws: BackendError.signedOut) { _ = try await tickets.ticket() }
        #expect(notEnabledCalls.withLock { $0 } == 0)
    }

    @Test("領憑證時後台標註需要更新:通知上層(purrdr.ios#1312);沒標註不通知")
    func updateRequiredTicketNotifiesCaller() async throws {
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let flaggedBody = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z","updateRequired":true,"minRelayVersion":"1.2.0"}"#
        let plainBody = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z"}"#
        for (body, expectedCalls) in [(flaggedBody, 1), (plainBody, 0)] {
            let backend = MemberSessionPushDevicesTests.FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(200, body)])
            let tokens = InMemoryTokenStore()
            try tokens.setRefreshToken("refresh-1")
            let updateCalls = Mutex<Int>(0)
            let tickets = MemberRelayTickets(
                session: MemberSession(transport: backend, tokenStore: tokens), keyHash: String(repeating: "ab", count: 32), deviceID: deviceID,
                onUpdateRequired: { updateCalls.withLock { $0 += 1 } })

            let grant = try await tickets.ticket()
            #expect(grant.ticket == "t.k.n")
            #expect(updateCalls.withLock { $0 } == expectedCalls)
        }
    }

    @Test("領憑證時被取消:丟 CancellationError,不轉成連不上(#1067)")
    func cancellationIsNotUnreachable() async throws {
        struct Cancelling: BackendTransport {
            func send(_ request: BackendRequest) async throws -> BackendResponse { throw CancellationError() }
        }
        let tokens = InMemoryTokenStore()
        try tokens.setRefreshToken("refresh-1")
        let session = MemberSession(transport: Cancelling(), tokenStore: tokens)
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let tickets = MemberRelayTickets(session: session, keyHash: String(repeating: "ab", count: 32), deviceID: deviceID)

        await #expect(throws: CancellationError.self) { _ = try await tickets.ticket() }
    }

    @Test("領憑證的錯誤碼對應:額度、裝置已滿、沒開通、配對失效;沒開通時通知上層")
    func ticketErrorCodes() async throws {
        let table: [(String, Int, RelayConnectionError)] = [
            ("relay_quota_exhausted", 429, .quotaExhausted), ("relay_device_limit", 409, .deviceLimit),
            ("relay_not_enabled", 403, .notEnabled), ("relay_pairing_invalid", 404, .pairingInvalid),
        ]
        for (code, status, expected) in table {
            let body = #"{"error":{"code":"\#(code)","message":"x"}}"#
            let backend = MemberSessionPushDevicesTests.FakeBackend([
                "POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(status, body)
            ])
            let tokens = InMemoryTokenStore()
            try tokens.setRefreshToken("refresh-1")
            let session = MemberSession(transport: backend, tokenStore: tokens)
            let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
            let notEnabledCalls = Mutex<Int>(0)
            let tickets = MemberRelayTickets(
                session: session, keyHash: String(repeating: "ab", count: 32), deviceID: deviceID,
                onNotEnabled: { notEnabledCalls.withLock { $0 += 1 } })
            await #expect(throws: expected) { _ = try await tickets.ticket() }
            let expectedCalls: Int = expected == .notEnabled ? 1 : 0
            #expect(notEnabledCalls.withLock { $0 } == expectedCalls, "\(code)")
        }
    }
}
