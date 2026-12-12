import Foundation
import PurrdrCore
import Testing

/// 中繼綁定的後台 wire(purrdr.server#98):`/v1/members/me/relay-binding` 與 `/tokens`。
@Suite("中繼綁定:wire")
struct MemberSessionRelayBindingTests {
    typealias FakeBackend = MemberSessionPushDevicesTests.FakeBackend

    func makeSession(_ backend: FakeBackend) throws -> MemberSession {
        let tokens = InMemoryTokenStore()
        try tokens.setRefreshToken("refresh-1")
        return MemberSession(transport: backend, tokenStore: tokens)
    }

    static let bindingJSON = #"""
    {"binding":{"accountId":"0123456789abcdef0123456789abcdef","relayUrl":"wss://purrdr-relay.mysub.workers.dev","relayVersion":"1.1.0",
     "updatedDeviceId":"dev-1","updatedAt":"2026-12-12T01:02:03.000Z","sharedWithOtherMembers":true,"updateRequired":true,"minRelayVersion":"1.2.0",
     "tokens":[{"tokenId":"tok-1","expiresAt":"2027-01-31T00:00:00Z","deviceId":"dev-1","reportedAt":"2026-12-12T01:02:03.000Z"},
               {"tokenId":"tok-2","expiresAt":null,"deviceId":"dev-2","reportedAt":"2026-12-12T01:02:03.000Z"}]}}
    """#

    @Test("讀綁定:解析帳號、網址、版本、更新需求與權杖到期日")
    func decodesBinding() async throws {
        let backend = FakeBackend(["GET /v1/members/me/relay-binding": MemberSessionPushDevicesTests.json(200, Self.bindingJSON)])
        let binding = try #require(try await makeSession(backend).relayBinding())
        #expect(binding.accountID == "0123456789abcdef0123456789abcdef")
        #expect(binding.relayURL == "wss://purrdr-relay.mysub.workers.dev")
        #expect(binding.relayVersion == "1.1.0")
        #expect(binding.updatedDeviceID == "dev-1")
        #expect(binding.sharedWithOtherMembers)
        #expect(binding.updateRequired)
        #expect(binding.minRelayVersion == "1.2.0")
        #expect(binding.tokens.map(\.tokenID) == ["tok-1", "tok-2"])
        #expect(binding.latestTokenExpiry == Date(timeIntervalSince1970: 1_801_353_600))
    }

    @Test("沒綁定:回 nil")
    func decodesUnbound() async throws {
        let backend = FakeBackend(["GET /v1/members/me/relay-binding": MemberSessionPushDevicesTests.json(200, #"{"binding":null}"#)])
        #expect(try await makeSession(backend).relayBinding() == nil)
    }

    @Test("綁定與回報權杖:送出後台要的欄位,沒有到期日送 null")
    func sendsBindingAndToken() async throws {
        let backend = FakeBackend([:])
        let session = try makeSession(backend)
        try await session.bindRelay(accountID: "acc", relayURL: "wss://r.example", relayVersion: "1.1.0", deviceID: "dev-1")
        try await session.reportRelayToken(tokenID: "tok-1", expiresAt: nil, deviceID: "dev-1")

        let bind = try #require(backend.requests.first)
        #expect(bind.method == "PUT")
        #expect(bind.path == "/v1/members/me/relay-binding")
        let boundBody = try #require(bind.body)
        let bound = try #require(try JSONSerialization.jsonObject(with: boundBody) as? [String: String])
        #expect(bound == ["accountId": "acc", "relayUrl": "wss://r.example", "relayVersion": "1.1.0", "deviceId": "dev-1"])

        let report = try #require(backend.requests.last)
        #expect(report.path == "/v1/members/me/relay-binding/tokens")
        let reportBody = try #require(report.body)
        let reported = try #require(try JSONSerialization.jsonObject(with: reportBody) as? [String: Any])
        #expect(reported["tokenId"] as? String == "tok-1")
        #expect(reported["deviceId"] as? String == "dev-1")
        #expect(reported["expiresAt"] is NSNull)
    }

    @Test("解綁:DELETE 綁定,不帶 body")
    func sendsUnbind() async throws {
        let backend = FakeBackend([:])
        try await makeSession(backend).unbindRelay()

        let request = try #require(backend.requests.last)
        #expect(request.method == "DELETE")
        #expect(request.path == "/v1/members/me/relay-binding")
        #expect(request.body == nil)
    }
}
