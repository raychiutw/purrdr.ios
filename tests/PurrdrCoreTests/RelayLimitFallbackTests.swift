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

    @Test("限制類錯誤不自動換路:請使用者到主機設定自己改(連 dial 都不往下試)")
    func limitsBlockAutomaticSwitching() {
        let errors: [RelayConnectionError] = [.quotaExhausted, .deviceLimit, .notEnabled, .closed(code: 4429)]
        for error in errors {
            #expect(ConnectionPathFailure.blocksFallback(error), "\(error)")
        }
        // 一般的中繼連線失敗(握手、關閉)維持原本的多路徑行為。
        #expect(!ConnectionPathFailure.blocksFallback(RelayConnectionError.handshakeFailed))
        #expect(!ConnectionPathFailure.blocksFallback(RelayConnectionError.closed(code: 1006)))
    }

    @Test("中繼額度用完:撥號丟出錯誤、不試備用連線")
    func dialDoesNotFallBackOnQuota() async {
        let selector = ConnectionPathSelector(now: { Self.tenAM })
        let tried = Mutex<[HostConfiguration.ConnectionMethod]>([])
        let attempt: ConnectionPathSelector.Attempt = { path in
            tried.withLock { $0.append(path.method) }
            if path.method == .relay { throw RelayConnectionError.quotaExhausted }
        }
        await #expect(throws: RelayConnectionError.quotaExhausted) {
            _ = try await selector.dial(paths: [Self.relay, Self.https], attempt: attempt)
        }
        #expect(tried.withLock { $0 } == [.relay])
    }

    @Test("冷卻時間:額度用完到下一個 UTC 0:00,沒開通 1 小時,裝置已滿與其他 300 秒")
    func cooldowns() {
        #expect(ConnectionPathFailure.cooldown(for: RelayConnectionError.quotaExhausted, now: Self.tenAM) == 14 * 3600)
        #expect(ConnectionPathFailure.cooldown(for: RelayConnectionError.closed(code: 4429), now: Self.tenAM) == 14 * 3600)
        #expect(ConnectionPathFailure.cooldown(for: RelayConnectionError.notEnabled, now: Self.tenAM) == 3600)
        #expect(ConnectionPathFailure.cooldown(for: RelayConnectionError.deviceLimit, now: Self.tenAM) == ConnectionPathPolicy.failureCooldown)
        #expect(ConnectionPathFailure.cooldown(for: HostServiceError.unreachable, now: Self.tenAM) == ConnectionPathPolicy.failureCooldown)
        let midnight = Date(timeIntervalSince1970: 1_796_601_600)
        #expect(ConnectionPathFailure.cooldown(for: RelayConnectionError.quotaExhausted, now: midnight) == 86_400)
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
