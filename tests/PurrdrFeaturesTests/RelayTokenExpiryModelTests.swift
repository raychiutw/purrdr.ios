import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// 帳號頁的權杖到期提醒 model(purrdr.ios#1313、#1329):依帳號對應提醒、與會員登入狀態無關、讀取途中被新一輪取代就丟棄結果。
@MainActor
@Suite("權杖到期提醒:model")
struct RelayTokenExpiryModelTests {
    static let accountA = "acct-a"
    static let accountB = "acct-b"
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let tenDaysLater = now.addingTimeInterval(10 * 86_400)
    static let verifyURL = "https://api.cloudflare.com/client/v4/user/tokens/verify"

    static func verifyResponse(expiresAt: Date?, status: String = "active") -> CloudflareResponse {
        let expiry = expiresAt.map { #","expires_on":"\#(ISO8601DateFormatter().string(from: $0))""# } ?? ""
        return CloudflareResponse(status: 200, body: Data(#"{"success":true,"errors":[],"result":{"id":"tok-1","status":"\#(status)"\#(expiry)}}"#.utf8))
    }

    static let revoked = CloudflareResponse(status: 401, body: Data(#"{"success":false,"errors":[{"code":1000,"message":"bad"}]}"#.utf8))

    struct Parts {
        var model: RelayTokenExpiryModel
        var scheduler: ModelExpiryScheduler
        var services: InMemoryRelayServiceStore
        var tokens: InMemoryRelayTokenStore
        var clock: ClockBox
    }

    func makeModel(transport: any CloudflareTransport, accounts: [String] = [accountA]) throws -> Parts {
        let tokens = InMemoryRelayTokenStore()
        let services = InMemoryRelayServiceStore()
        for accountID in accounts {
            services.upsert(RelayService(accountID: accountID, relayURL: "wss://\(accountID).example", version: "1.1.0"))
            try tokens.setToken("token-\(accountID)", accountID: accountID)
        }
        let scheduler = ModelExpiryScheduler()
        let monitor = RelayTokenExpiryMonitor(
            transport: transport, services: services, tokens: tokens, log: InMemoryRelayTokenCheckLog(), scheduler: scheduler)
        let clock = ClockBox()
        return Parts(model: RelayTokenExpiryModel(monitor: monitor, now: { clock.date }), scheduler: scheduler, services: services, tokens: tokens, clock: clock)
    }

    @Test("有權杖:30 天內到期顯示剩幾天,沒有失效")
    func upcomingExpiryShowsReminder() async throws {
        let parts = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.verifyResponse(expiresAt: Self.tenDaysLater)]))

        await parts.model.refresh()

        guard case .upcoming(let daysLeft, _) = parts.model.reminder(for: Self.accountA) else {
            Issue.record("沒有到期提醒:\(String(describing: parts.model.reminder(for: Self.accountA)))")
            return
        }
        #expect(daysLeft == 10)
        #expect(parts.model.needsNewToken(accountID: Self.accountA) == false)
    }

    @Test("權杖被撤銷:該帳號標記失效、需要換新權杖、沒有提醒")
    func revokedTokenNeedsNewToken() async throws {
        let parts = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.revoked]))

        await parts.model.refresh()

        #expect(parts.model.isTokenInvalid(accountID: Self.accountA))
        #expect(parts.model.reminder(for: Self.accountA) == nil)
        #expect(parts.model.needsNewToken(accountID: Self.accountA))
    }

    @Test("已過期的到期日也算需要換新權杖")
    func expiredReminderNeedsNewToken() async throws {
        let parts = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.verifyResponse(expiresAt: Self.now.addingTimeInterval(-86_400))]))

        await parts.model.refresh()

        #expect(parts.model.needsNewToken(accountID: Self.accountA))
    }

    @Test("多個帳號各自一筆提醒,互不影響")
    func remindersAreKeyedByAccount() async throws {
        let parts = try makeModel(transport: SequencedCloudflare([Self.revoked, Self.verifyResponse(expiresAt: Self.tenDaysLater)]), accounts: [Self.accountA, Self.accountB])

        await parts.model.refresh()

        #expect(parts.model.isTokenInvalid(accountID: Self.accountA))
        #expect(parts.model.isTokenInvalid(accountID: Self.accountB) == false)
        #expect(parts.model.reminder(for: Self.accountB) == .upcoming(daysLeft: 10, expiresAt: Self.tenDaysLater))
        #expect(parts.model.reminder(for: Self.accountA) == nil)
    }

    @Test("查不到(連不上):保留原本的狀態")
    func unavailableKeepsState() async throws {
        let transport = FakeRoutes(["GET \(Self.verifyURL)": Self.verifyResponse(expiresAt: Self.tenDaysLater)])
        let parts = try makeModel(transport: transport)
        await parts.model.refresh()
        let before = parts.model.reminder(for: Self.accountA)
        await transport.replace([:])
        parts.clock.date.addTimeInterval(25 * 3600)
        await parts.model.refresh()

        #expect(before != nil)
        #expect(parts.model.reminder(for: Self.accountA) == before)
    }

    @Test("中繼服務移除後:不再顯示它的提醒,排好的通知也清掉")
    func removedServiceDropsReminder() async throws {
        let parts = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.revoked]))
        await parts.model.refresh()
        #expect(parts.model.needsNewToken(accountID: Self.accountA))

        parts.services.remove(accountID: Self.accountA)
        await parts.model.refresh()

        #expect(parts.model.needsNewToken(accountID: Self.accountA) == false)
        #expect(await parts.scheduler.lastNotices.isEmpty)
    }

    @Test("登出不影響:沒有任何會員參數,重新整理照常排通知")
    func independentOfMember() async throws {
        let parts = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.verifyResponse(expiresAt: Self.tenDaysLater)]))
        await parts.model.refresh()
        #expect(await parts.scheduler.lastNotices.map(\.accountID) == [Self.accountA, Self.accountA])
    }

    @Test("讀取途中又開始新一輪:舊一輪的結果丟棄")
    func staleRefreshIsDiscarded() async throws {
        let gated = GatedCloudflare(response: Self.revoked)
        let parts = try makeModel(transport: gated)
        let slowRefresh = Task { await parts.model.refresh() }
        try await waitUntil { await gated.arrived }

        parts.services.remove(accountID: Self.accountA)
        await parts.model.refresh()
        await gated.release()
        await slowRefresh.value

        #expect(parts.model.isTokenInvalid(accountID: Self.accountA) == false)
    }
}

/// 記錄最後一批排好的提醒。
actor ModelExpiryScheduler: RelayExpiryNotificationScheduling {
    private(set) var lastNotices: [RelayTokenExpiryReminder.Notice] = []
    private(set) var replaceCount = 0

    func replace(with notices: [RelayTokenExpiryReminder.Notice]) async {
        lastNotices = notices
        replaceCount += 1
    }
}

/// 依序回應(第幾個請求回第幾個回應),用來讓不同帳號得到不同結果。
actor SequencedCloudflare: CloudflareTransport {
    private var responses: [CloudflareResponse]

    init(_ responses: [CloudflareResponse]) { self.responses = responses }

    func send(_ request: CloudflareRequest) async throws -> CloudflareResponse {
        responses.isEmpty ? CloudflareResponse(status: 500, body: Data()) : responses.removeFirst()
    }
}

/// 第一個請求卡住,直到測試放行(模擬讀取途中又開始新的一輪)。
actor GatedCloudflare: CloudflareTransport {
    private let response: CloudflareResponse
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var arrived = false
    private var gateOpened = false

    init(response: CloudflareResponse) { self.response = response }

    func send(_ request: CloudflareRequest) async throws -> CloudflareResponse {
        guard !gateOpened, !arrived else { return response }
        arrived = true
        await withCheckedContinuation { continuation = $0 }
        return response
    }

    func release() {
        gateOpened = true
        continuation?.resume()
        continuation = nil
    }
}
