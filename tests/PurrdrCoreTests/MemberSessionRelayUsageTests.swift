import Foundation
import PurrdrCore
import Testing

/// 中繼模式今日用量的 wire(#981,raychiutw/purrdr.server#76):併在會員快照 `GET /v1/members/me` 的 `relayUsage`。
@Suite("中繼模式用量：wire")
struct MemberSessionRelayUsageTests {
    typealias FakeBackend = MemberSessionPushDevicesTests.FakeBackend

    func makeSession(_ backend: FakeBackend) throws -> MemberSession {
        let tokens = InMemoryTokenStore()
        try tokens.setRefreshToken("refresh-1")
        return MemberSession(transport: backend, tokenStore: tokens)
    }

    func backend(_ extra: String) -> FakeBackend {
        FakeBackend(["GET /v1/members/me": MemberSessionPushDevicesTests.json(200, MemberSessionPushUsageTests.member(extra))])
    }

    static let usageJSON = #","relayMode":true,"relayUsage":{"limit":1000,"used":250,"resetsAt":"2026-11-28T00:00:00.000Z","hosts":[{"name":"Studio Mac","devices":2,"deviceLimit":3},{"name":null,"devices":0,"deviceLimit":3}]}"#

    @Test("開通的會員:解析今日上限、已用、歸零時間與各主機連線裝置數")
    func decodesUsage() async throws {
        let usage = try #require(try await makeSession(backend(Self.usageJSON)).relayUsage())
        #expect(usage.limit == 1000)
        #expect(usage.used == 250)
        #expect(usage.resetsAt == Date(timeIntervalSince1970: 1_795_824_000))
        let expected: [RelayHostUsage] = [
            RelayHostUsage(name: "Studio Mac", devices: 2, deviceLimit: 3),
            RelayHostUsage(name: nil, devices: 0, deviceLimit: 3),
        ]
        #expect(usage.hosts == expected)
    }

    @Test("沒開通(relayMode 為 false):即使後台帶了 relayUsage 也回 nil")
    func notEnabled() async throws {
        let json = #","relayMode":false,"relayUsage":{"limit":1000,"used":0,"resetsAt":"2026-11-28T00:00:00.000Z","hosts":[]}"#
        #expect(try await makeSession(backend(json)).relayUsage() == nil)
    }

    @Test("舊後台沒有 relayUsage:回 nil,不丟錯")
    func absentFromOldBackend() async throws {
        #expect(try await makeSession(backend("")).relayUsage() == nil)
        #expect(try await makeSession(backend(#","relayMode":true"#)).relayUsage() == nil)
    }

    @Test("relayUsage 壞掉:回 nil,不讓會員快照整份讀不到")
    func malformedDoesNotBreakMember() async throws {
        let session = try makeSession(backend(#","relayMode":true,"relayUsage":{"limit":"many"}"#))
        #expect(try await session.relayUsage() == nil)
        #expect(try await session.currentMember()?.relayMode == true)
    }

    @Test("一台主機的資料壞掉只略過那一台")
    func malformedHostIsSkipped() async throws {
        let json = #","relayMode":true,"relayUsage":{"limit":10,"used":1,"resetsAt":"2026-11-28T00:00:00.000Z","hosts":[{"name":"A","devices":"x"},{"name":"B","devices":1,"deviceLimit":3}]}"#
        let usage = try #require(try await makeSession(backend(json)).relayUsage())
        #expect(usage.hosts.map(\.name) == ["B"])
    }

    @Test("用量判斷:用完、接近上限(80%)與上限為 0")
    func thresholds() {
        let reset = Date(timeIntervalSince1970: 0)
        #expect(RelayDailyUsage(limit: 100, used: 0, resetsAt: reset, hosts: []).level == .normal)
        #expect(RelayDailyUsage(limit: 100, used: 79, resetsAt: reset, hosts: []).level == .normal)
        #expect(RelayDailyUsage(limit: 100, used: 80, resetsAt: reset, hosts: []).level == .nearLimit)
        #expect(RelayDailyUsage(limit: 100, used: 99, resetsAt: reset, hosts: []).level == .nearLimit)
        #expect(RelayDailyUsage(limit: 100, used: 100, resetsAt: reset, hosts: []).level == .exhausted)
        #expect(RelayDailyUsage(limit: 100, used: 150, resetsAt: reset, hosts: []).level == .exhausted)
        #expect(RelayDailyUsage(limit: 0, used: 0, resetsAt: reset, hosts: []).level == .exhausted)
    }

    @Test("主機連線裝置數:滿了才算用完,只差一台算接近")
    func hostLevel() {
        #expect(RelayHostUsage(name: "A", devices: 0, deviceLimit: 3).level == .normal)
        #expect(RelayHostUsage(name: "A", devices: 2, deviceLimit: 3).level == .nearLimit)
        #expect(RelayHostUsage(name: "A", devices: 3, deviceLimit: 3).level == .exhausted)
    }
}
