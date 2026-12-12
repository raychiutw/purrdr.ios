import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 中繼模式的裝置已滿與沒綁定(#980):錯誤分類、重撥等待、領憑證的錯誤碼對應。
@Suite("中繼模式:裝置上限與沒綁定")
struct RelayLimitTests {
    @Test("限制類錯誤:裝置已滿、沒綁定;一般連線失敗與任何關閉碼都不是")
    func limitClassification() {
        let errors: [RelayConnectionError] = [.deviceLimit, .notBound]
        for error in errors {
            #expect(error.isLimit, "\(error)")
        }
        #expect(!RelayConnectionError.handshakeFailed.isLimit)
        #expect(!RelayConnectionError.closed(code: 1006).isLimit)
        #expect(!RelayConnectionError.closed(code: 4429).isLimit)
    }

    @Test("重撥等待:沒綁定 1 小時,裝置已滿與其他 300 秒")
    func retryDelays() {
        #expect(RelayConnectionError.notBound.retryDelay == 3600)
        #expect(RelayConnectionError.deviceLimit.retryDelay == 300)
        #expect(RelayConnectionError.closed(code: 4429).retryDelay == 300)
    }

    @Test("領憑證時沒登入:原樣丟 signedOut,不當成沒開通、不通知上層(#1067)")
    func signedOutIsNotNotBound() async throws {
        let backend = MemberSessionPushDevicesTests.FakeBackend([:])
        let session = MemberSession(transport: backend, tokenStore: InMemoryTokenStore())
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let notBoundCalls = Mutex<Int>(0)
        let tickets = MemberRelayTickets(
            session: session, keyHash: String(repeating: "ab", count: 32), deviceID: deviceID,
            onNotBound: { notBoundCalls.withLock { $0 += 1 } })

        await #expect(throws: BackendError.signedOut) { _ = try await tickets.ticket() }
        #expect(notBoundCalls.withLock { $0 } == 0)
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

    @Test("領憑證的錯誤碼對應:裝置已滿、沒綁定、配對失效;沒綁定時通知上層")
    func ticketErrorCodes() async throws {
        let table: [(String, Int, RelayConnectionError)] = [
            ("relay_device_limit", 409, .deviceLimit), ("relay_not_bound", 409, .notBound), ("relay_pairing_invalid", 404, .pairingInvalid),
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
            let notBoundCalls = Mutex<Int>(0)
            let tickets = MemberRelayTickets(
                session: session, keyHash: String(repeating: "ab", count: 32), deviceID: deviceID,
                onNotBound: { notBoundCalls.withLock { $0 += 1 } })
            await #expect(throws: expected) { _ = try await tickets.ticket() }
            let expectedCalls: Int = expected == .notBound ? 1 : 0
            #expect(notBoundCalls.withLock { $0 } == expectedCalls, "\(code)")
        }
    }
}
