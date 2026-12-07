import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 中繼模式的額度用完與裝置已滿(#980):錯誤分類、冷卻、自動改走備用連線、領憑證的錯誤碼對應。
@Suite("中繼模式:額度與裝置上限")
struct RelayLimitFallbackTests {
    static let relay = HostConfiguration.Connection.relay(
        RelayAddress(keyHash: String(repeating: "ab", count: 32), hostPublicKey: String(repeating: "cd", count: 32))!)
    static let https = HostConfiguration.Connection.https(HostServiceAddress("studio.tail1234.ts.net")!)
    /// 2026-12-07 10:00:00 UTC
    static let tenAM = Date(timeIntervalSince1970: 1_796_637_600)

    @Test("連線被中繼以 4429 關閉也算額度用完")
    func closeCodeIsQuota() {
        #expect(RelayConnectionError.quotaExhausted.isQuotaExhausted)
        #expect(RelayConnectionError.closed(code: 4429).isQuotaExhausted)
        #expect(!RelayConnectionError.closed(code: 1006).isQuotaExhausted)
        #expect(!RelayConnectionError.deviceLimit.isQuotaExhausted)
    }

    @Test("限制類錯誤都不擋換路(換條路就可能通)")
    func doNotBlockFallback() {
        let errors: [RelayConnectionError] = [.quotaExhausted, .deviceLimit, .notEnabled, .closed(code: 4429)]
        for error in errors {
            #expect(!ConnectionPathFailure.blocksFallback(error), "\(error)")
        }
    }

    @Test("額度用完:冷卻到下一個 UTC 0:00,之後恢復;其他失敗維持預設冷卻")
    func quotaCooldownEndsAtUTCMidnight() {
        var book = ConnectionPathBook()
        book.recordFailure(.relay, now: Self.tenAM, error: RelayConnectionError.quotaExhausted)
        #expect(book.isCoolingDown(.relay, now: Self.tenAM.addingTimeInterval(13 * 3600 + 59 * 60)))
        #expect(!book.isCoolingDown(.relay, now: Self.tenAM.addingTimeInterval(14 * 3600)))

        var other = ConnectionPathBook()
        other.recordFailure(.relay, now: Self.tenAM, error: RelayConnectionError.deviceLimit)
        #expect(other.isCoolingDown(.relay, now: Self.tenAM.addingTimeInterval(ConnectionPathPolicy.failureCooldown - 1)))
        #expect(!other.isCoolingDown(.relay, now: Self.tenAM.addingTimeInterval(ConnectionPathPolicy.failureCooldown)))
    }

    @Test("沒開通中繼:冷卻一小時,不每分鐘重試")
    func notEnabledCooldown() {
        var book = ConnectionPathBook()
        book.recordFailure(.relay, now: Self.tenAM, error: RelayConnectionError.notEnabled)
        #expect(book.isCoolingDown(.relay, now: Self.tenAM.addingTimeInterval(3599)))
        #expect(!book.isCoolingDown(.relay, now: Self.tenAM.addingTimeInterval(3600)))
    }

    @Test("中繼額度用完時自動改走備用連線,且之後不再先撥中繼")
    func fallsBackFromRelayWhenQuotaExhausted() async throws {
        let selector = ConnectionPathSelector(now: { Self.tenAM })
        let tried = Mutex<[HostConfiguration.ConnectionMethod]>([])
        let attempt: ConnectionPathSelector.Attempt = { path in
            tried.withLock { $0.append(path.method) }
            if path.method == .relay { throw RelayConnectionError.quotaExhausted }
        }
        let chosen = try await selector.dial(paths: [Self.relay, Self.https], attempt: attempt)
        #expect(chosen.method == .https)
        #expect(tried.withLock { $0 } == [.relay, .https])

        tried.withLock { $0 = [] }
        _ = try await selector.dial(paths: [Self.relay, Self.https], attempt: attempt)
        #expect(tried.withLock { $0 } == [.https])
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
