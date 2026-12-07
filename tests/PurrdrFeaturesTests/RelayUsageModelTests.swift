#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 會員頁的中繼模式用量(#981):進頁讀一次、下拉再讀;沒開通完全不顯示;顯示文字與時區。
@MainActor
@Suite("中繼模式用量")
struct RelayUsageModelTests {
    static let utcMidnight = Date(timeIntervalSince1970: 1_795_824_000)  // 2026-11-28T00:00:00Z
    static let taipei = TimeZone(identifier: "Asia/Taipei")!
    static let english = Locale(identifier: "en_US")

    let backend = HTTPStub()
    let tokens = InMemoryTokenStore()

    init() throws {
        try tokens.setRefreshToken("refresh-1")
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-2", member: SubscriptionReplies.member)))
    }

    func model() -> RelayUsageModel {
        let session = MemberSession(
            transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens)
        return RelayUsageModel(session: session)
    }

    static func member(_ extra: String) -> String {
        #"{"member":{"id":"member-1","identities":[]\#(extra)}}"#
    }

    static let enabled = #","relayMode":true,"relayUsage":{"limit":1000,"used":250,"resetsAt":"2026-11-28T00:00:00.000Z","hosts":[{"name":"Studio Mac","devices":2,"deviceLimit":3}]}"#

    @Test("開通的會員:讀到用量")
    func loadsUsage() async throws {
        backend.on("GET", "/v1/members/me", .json(200, Self.member(Self.enabled)))
        let model = model()
        await model.load()
        let usage = try #require(model.usage)
        #expect(usage.used == 250)
        #expect(usage.hosts.count == 1)
        #expect(model.loadFailed == false)
    }

    @Test("沒開通:沒有用量,畫面整區不顯示")
    func notEnabledShowsNothing() async {
        backend.on("GET", "/v1/members/me", .json(200, Self.member(#","relayMode":false"#)))
        let model = model()
        await model.load()
        #expect(model.usage == nil)
        #expect(model.loadFailed == false)
    }

    @Test("用量為 0 與用完")
    func zeroAndExhausted() async throws {
        let zero = #","relayMode":true,"relayUsage":{"limit":1000,"used":0,"resetsAt":"2026-11-28T00:00:00.000Z","hosts":[]}"#
        backend.on("GET", "/v1/members/me", .json(200, Self.member(zero)))
        let model = model()
        await model.load()
        #expect(try #require(model.usage).level == .normal)

        let full = #","relayMode":true,"relayUsage":{"limit":1000,"used":1000,"resetsAt":"2026-11-28T00:00:00.000Z","hosts":[]}"#
        backend.on("GET", "/v1/members/me", .json(200, Self.member(full)))
        await model.load()
        #expect(try #require(model.usage).level == .exhausted)
    }

    @Test("讀不到:保留上次的值並標示失敗;之後讀成功就清掉")
    func failureKeepsLastValue() async throws {
        backend.on("GET", "/v1/members/me", .json(200, Self.member(Self.enabled)))
        let model = model()
        await model.load()
        backend.on("GET", "/v1/members/me", .json(500, #"{"error":{"code":"server_error","message":"x"}}"#))
        await model.load()
        #expect(model.usage?.used == 250)
        #expect(model.loadFailed)
        backend.on("GET", "/v1/members/me", .json(200, Self.member(Self.enabled)))
        await model.load()
        #expect(!model.loadFailed)
    }

    @Test("後來變成沒開通:清掉舊的用量")
    func disabledLaterClearsUsage() async {
        backend.on("GET", "/v1/members/me", .json(200, Self.member(Self.enabled)))
        let model = model()
        await model.load()
        backend.on("GET", "/v1/members/me", .json(200, Self.member(#","relayMode":false"#)))
        await model.load()
        #expect(model.usage == nil)
    }

    @Test("顯示文字:今日訊息數、用完、歸零時間(UTC 0:00 在台灣是 8:00)")
    func text() {
        let usage = RelayDailyUsage(limit: 1000, used: 250, resetsAt: Self.utcMidnight, hosts: [])
        let text = RelayUsageText(usage, timeZone: Self.taipei, locale: Self.english)
        #expect(text.summary == "Today 250 of 1,000 messages")
        #expect(text.resetTime.hasPrefix("8:00"))
        let full = RelayUsageText(
            RelayDailyUsage(limit: 1000, used: 1000, resetsAt: Self.utcMidnight, hosts: []), timeZone: Self.taipei, locale: Self.english)
        #expect(full.summary == "Paused for today")
    }

    @Test("主機列文字:名稱沒取時用預設名稱;裝置數 / 上限")
    func hostText() {
        let named = RelayHostUsageText(RelayHostUsage(name: "Studio Mac", devices: 2, deviceLimit: 3))
        #expect(named.title == "Studio Mac")
        #expect(named.devices == "2 of 3 devices")
        #expect(RelayHostUsageText(RelayHostUsage(name: nil, devices: 0, deviceLimit: 3)).title == "Unnamed host")
        #expect(RelayHostUsageText(RelayHostUsage(name: "  ", devices: 1, deviceLimit: 3)).title == "Unnamed host")
    }
}
#endif
