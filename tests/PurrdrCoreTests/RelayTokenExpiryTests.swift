import Foundation
import PurrdrCore
import Testing

/// Cloudflare API 權杖到期提醒(purrdr.ios#1313、#1329):提醒日期的計算,與每日查詢、依帳號排本機通知的串接。
@Suite("權杖到期提醒")
struct RelayTokenExpiryTests {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return calendar
    }

    /// 台北時間的日期時間。
    static func taipei(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: - 提醒日期

    @Test("到期前 30、7、1 天各一則,排在當天早上 10 點")
    func noticesAtThirtySevenAndOneDaysBefore() {
        let expiresAt = Self.taipei(2027, 2, 28, 8, 0)
        let notices = RelayTokenExpiryReminder.notices(accountID: "acct-a", expiresAt: expiresAt, now: Self.taipei(2026, 12, 12), calendar: Self.calendar)

        #expect(notices.map(\.daysBefore) == [30, 7, 1])
        #expect(notices.map(\.fireDate) == [Self.taipei(2027, 1, 29, 10), Self.taipei(2027, 2, 21, 10), Self.taipei(2027, 2, 27, 10)])
    }

    @Test("已經過了的提醒日不排")
    func skipsNoticesAlreadyInThePast() {
        let expiresAt = Self.taipei(2027, 1, 5, 8)
        let notices = RelayTokenExpiryReminder.notices(accountID: "acct-a", expiresAt: expiresAt, now: Self.taipei(2026, 12, 28, 12), calendar: Self.calendar)

        #expect(notices.map(\.daysBefore) == [7, 1])
    }

    @Test("沒設到期日的權杖不提醒")
    func noExpiryMeansNoNotices() {
        #expect(RelayTokenExpiryReminder.notices(accountID: "acct-a", expiresAt: nil, now: Self.taipei(2026, 12, 12), calendar: Self.calendar).isEmpty)
        #expect(RelayTokenExpiryReminder.status(expiresAt: nil, now: Self.taipei(2026, 12, 12), calendar: Self.calendar) == nil)
    }

    @Test("已過期不排通知")
    func expiredHasNoNotices() {
        let expiresAt = Self.taipei(2026, 12, 1)
        #expect(RelayTokenExpiryReminder.notices(accountID: "acct-a", expiresAt: expiresAt, now: Self.taipei(2026, 12, 12), calendar: Self.calendar).isEmpty)
    }

    @Test("通知識別碼固定且帶帳號 ID:同一帳號同一天數重排會蓋掉舊的,不同帳號互不覆蓋")
    func identifiersAreStablePerAccount() {
        let notices = RelayTokenExpiryReminder.notices(
            accountID: "acct-a", expiresAt: Self.taipei(2027, 2, 28, 8), now: Self.taipei(2026, 12, 12), calendar: Self.calendar)
        #expect(notices.map(\.identifier) == ["relay-token-expiry-acct-a-30", "relay-token-expiry-acct-a-7", "relay-token-expiry-acct-a-1"])
        #expect(notices.allSatisfy { $0.accountID == "acct-a" })
    }

    // MARK: - 畫面狀態

    @Test("30 天內顯示剩幾天,更久以前不顯示")
    func statusShowsOnlyWithinThirtyDays() {
        let expiresAt = Self.taipei(2027, 1, 10, 8)
        let now = Self.taipei(2026, 12, 12, 15)

        #expect(RelayTokenExpiryReminder.status(expiresAt: expiresAt, now: now, calendar: Self.calendar) == .upcoming(daysLeft: 29, expiresAt: expiresAt))
        #expect(RelayTokenExpiryReminder.status(expiresAt: Self.taipei(2027, 3, 1), now: now, calendar: Self.calendar) == nil)
        #expect(
            RelayTokenExpiryReminder.status(expiresAt: Self.taipei(2026, 12, 13, 8), now: now, calendar: Self.calendar)
                == .upcoming(daysLeft: 1, expiresAt: Self.taipei(2026, 12, 13, 8)))
    }

    @Test("已到期顯示已過期")
    func statusExpired() {
        let expiresAt = Self.taipei(2026, 12, 11)
        #expect(RelayTokenExpiryReminder.status(expiresAt: expiresAt, now: Self.taipei(2026, 12, 12), calendar: Self.calendar) == .expired(expiresAt))
    }

    // MARK: - 每日查詢

    static let api = "https://api.cloudflare.com/client/v4"
    static let verifyURL = "GET \(api)/user/tokens/verify"
    static let now = taipei(2026, 12, 12, 9)
    static let expiry = Date(timeIntervalSince1970: 1_803_772_800)

    /// - Parameter services: 清單裡的中繼服務(帳號 ID);`tokens` 是各帳號存的權杖。
    func makeMonitor(
        _ routes: [String: CloudflareResponse], services: [RelayService] = [RelayServiceTests.service("acct-a", tokenID: "old")],
        tokens: [String: String] = ["acct-a": "cf-secret"], log: InMemoryRelayTokenCheckLog = InMemoryRelayTokenCheckLog(),
        scheduler: RecordingExpiryScheduler = RecordingExpiryScheduler()
    ) -> (RelayTokenExpiryMonitor, FakeCloudflare, InMemoryRelayServiceStore, RecordingExpiryScheduler) {
        let cloudflare = FakeCloudflare(routes)
        let serviceStore = InMemoryRelayServiceStore()
        for service in services { serviceStore.upsert(service) }
        let tokenStore = InMemoryRelayTokenStore()
        for (accountID, token) in tokens { try? tokenStore.setToken(token, accountID: accountID) }
        let monitor = RelayTokenExpiryMonitor(
            transport: cloudflare, services: serviceStore, tokens: tokenStore, log: log, scheduler: scheduler, calendar: Self.calendar)
        return (monitor, cloudflare, serviceStore, scheduler)
    }

    static func verified(expiresOn: String?, status: String = "active") -> CloudflareResponse {
        let expires = expiresOn.map { #","expires_on":"\#($0)""# } ?? ""
        return CloudflareResponse(status: 200, body: Data(#"{"success":true,"errors":[],"messages":[],"result":{"id":"tok-1","status":"\#(status)"\#(expires)}}"#.utf8))
    }

    @Test("有權杖:查 tokens/verify、把新的到期日記進該中繼服務、排通知")
    func holderChecksStoresAndSchedules() async throws {
        let (monitor, cloudflare, services, scheduler) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")])

        let outcomes = await monitor.refresh(now: Self.now)

        #expect(outcomes == ["acct-a": .checked(expiresAt: Self.expiry)])
        #expect(await cloudflare.requests.map { "\($0.method) \($0.url.absoluteString)" } == [Self.verifyURL])
        #expect(await cloudflare.requests.first?.headers["Authorization"] == "Bearer cf-secret")
        #expect(services.load().first?.tokenID == "tok-1")
        #expect(services.load().first?.tokenExpiresAt == Self.expiry)
        #expect(await scheduler.lastNotices.map(\.daysBefore) == [30, 7, 1])
    }

    @Test("不會呼叫任何後台:只有 Cloudflare 的請求")
    func neverTouchesBackend() async {
        let (monitor, cloudflare, _, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: nil)])
        _ = await monitor.refresh(now: Self.now)
        #expect(await cloudflare.requests.allSatisfy { $0.url.host == "api.cloudflare.com" })
    }

    @Test("多個中繼服務:各用自己的權杖查,各自排通知(識別碼帶帳號)")
    func severalServicesAreCheckedWithTheirOwnTokens() async {
        let routes = [Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")]
        let (monitor, cloudflare, _, scheduler) = makeMonitor(
            routes, services: [RelayServiceTests.service("acct-a"), RelayServiceTests.service("acct-b")],
            tokens: ["acct-a": "token-a", "acct-b": "token-b"])

        let outcomes = await monitor.refresh(now: Self.now)

        #expect(Set(outcomes.keys) == ["acct-a", "acct-b"])
        #expect(await cloudflare.requests.compactMap { $0.headers["Authorization"] } == ["Bearer token-a", "Bearer token-b"])
        let identifiers = await scheduler.lastNotices.map(\.identifier)
        #expect(identifiers.count == 6)
        #expect(Set(identifiers).count == 6)
    }

    @Test("沒有權杖的中繼服務不查、不提醒(提醒只在存有權杖的手機)")
    func serviceWithoutTokenIsSkipped() async {
        let (monitor, cloudflare, _, scheduler) = makeMonitor(
            [:], services: [RelayServiceTests.service("acct-a", expiresAt: Self.expiry)], tokens: [:])

        let outcomes = await monitor.refresh(now: Self.now)

        #expect(outcomes.isEmpty)
        #expect(await cloudflare.requests.isEmpty)
        #expect(await scheduler.lastNotices.isEmpty)
        #expect(await scheduler.replaceCount == 1)
    }

    @Test("一天內不重複查:第二次直接用上次的結果,不打 Cloudflare")
    func atMostOneCheckPerDay() async {
        let (monitor, cloudflare, _, scheduler) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")])
        _ = await monitor.refresh(now: Self.now)

        let again = await monitor.refresh(now: Self.now.addingTimeInterval(3 * 3600))

        #expect(again == ["acct-a": .checked(expiresAt: Self.expiry)])
        #expect(await cloudflare.requests.count == 1)
        #expect(await scheduler.replaceCount == 2)
    }

    @Test("隔天再查一次")
    func checksAgainTheNextDay() async {
        let (monitor, cloudflare, _, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")])
        _ = await monitor.refresh(now: Self.now)

        _ = await monitor.refresh(now: Self.now.addingTimeInterval(25 * 3600))

        #expect(await cloudflare.requests.count == 2)
    }

    @Test("沒設到期日的權杖:到期日是空的、不排通知")
    func tokenWithoutExpiry() async {
        let (monitor, _, services, scheduler) = makeMonitor(
            [Self.verifyURL: Self.verified(expiresOn: nil)], services: [RelayServiceTests.service("acct-a", expiresAt: Self.expiry)])

        let outcomes = await monitor.refresh(now: Self.now)

        #expect(outcomes == ["acct-a": .checked(expiresAt: nil)])
        #expect(services.load().first?.tokenExpiresAt == nil)
        #expect(await scheduler.lastNotices.isEmpty)
    }

    @Test("權杖被撤銷(401):該帳號提示重建、不排通知,當天不再查")
    func revokedToken() async {
        let (monitor, cloudflare, _, scheduler) = makeMonitor([Self.verifyURL: RelayDeployerTests.failure(401, code: 1000)])

        let first = await monitor.refresh(now: Self.now)
        let second = await monitor.refresh(now: Self.now.addingTimeInterval(600))

        #expect(first == ["acct-a": .tokenInvalid])
        #expect(second == ["acct-a": .tokenInvalid])
        #expect(await cloudflare.requests.count == 1)
        #expect(await scheduler.lastNotices.isEmpty)
    }

    @Test("一個帳號的權杖失效不影響另一個帳號的提醒")
    func invalidTokenDoesNotAffectOtherAccount() async {
        let validRoutes = [Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")]
        let log = InMemoryRelayTokenCheckLog()
        let (monitor, _, _, scheduler) = makeMonitor(
            validRoutes, services: [RelayServiceTests.service("acct-a"), RelayServiceTests.service("acct-b")],
            tokens: ["acct-a": "token-a", "acct-b": "token-b"], log: log)
        log.record(RelayTokenCheck(checkedAt: Self.now, tokenDigest: RelayTokenExpiryMonitor.digest(of: "token-a"), invalid: true, expiresAt: nil), accountID: "acct-a")

        let outcomes = await monitor.refresh(now: Self.now.addingTimeInterval(60))

        #expect(outcomes["acct-a"] == .tokenInvalid)
        #expect(outcomes["acct-b"] == .checked(expiresAt: Self.expiry))
        #expect(await scheduler.lastNotices.allSatisfy { $0.accountID == "acct-b" })
        #expect(await scheduler.lastNotices.count == 3)
    }

    @Test("權杖已過期或停用(status 不是 active):提示重建")
    func inactiveToken() async {
        let (monitor, _, _, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2026-12-01T00:00:00Z", status: "expired")])
        #expect(await monitor.refresh(now: Self.now) == ["acct-a": .tokenInvalid])
    }

    @Test("換了新權杖,不沿用舊權杖失效的紀錄")
    func newTokenIgnoresOldInvalidRecord() async {
        let log = InMemoryRelayTokenCheckLog()
        let (oldMonitor, _, _, _) = makeMonitor([Self.verifyURL: RelayDeployerTests.failure(401, code: 1000)], log: log)
        _ = await oldMonitor.refresh(now: Self.now)

        let (newMonitor, cloudflare, _, _) = makeMonitor(
            [Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")], tokens: ["acct-a": "cf-new"], log: log)
        let outcomes = await newMonitor.refresh(now: Self.now.addingTimeInterval(600))

        #expect(outcomes == ["acct-a": .checked(expiresAt: Self.expiry)])
        #expect(await cloudflare.requests.count == 1)
    }

    @Test("連不上 Cloudflare:不記查過、不動已排的通知,下次再查")
    func unreachableKeepsEverythingAndRetries() async {
        let (monitor, cloudflare, _, scheduler) = makeMonitor([:])

        let outcomes = await monitor.refresh(now: Self.now)
        _ = await monitor.refresh(now: Self.now.addingTimeInterval(60))

        #expect(outcomes == ["acct-a": .unavailable])
        #expect(await cloudflare.requests.count == 2)
        #expect(await scheduler.replaceCount == 0)
    }

    @Test("一個帳號連不上、另一個查得到:連不上的沿用清單記的到期日排通知")
    func unreachableAccountFallsBackToStoredExpiry() async {
        let log = InMemoryRelayTokenCheckLog()
        let (monitor, _, _, scheduler) = makeMonitor(
            [:], services: [RelayServiceTests.service("acct-a", expiresAt: Self.expiry), RelayServiceTests.service("acct-b")],
            tokens: ["acct-a": "token-a", "acct-b": "token-b"], log: log)
        log.record(RelayTokenCheck(checkedAt: Self.now, tokenDigest: RelayTokenExpiryMonitor.digest(of: "token-b"), invalid: true, expiresAt: nil), accountID: "acct-b")

        let outcomes = await monitor.refresh(now: Self.now.addingTimeInterval(60))

        #expect(outcomes == ["acct-a": .unavailable, "acct-b": .tokenInvalid])
        #expect(await scheduler.lastNotices.count == 3)
        #expect(await scheduler.lastNotices.allSatisfy { $0.accountID == "acct-a" })
    }

    @Test("清掉:沒有任何中繼服務時排好的通知全清")
    func noServicesClearsNotices() async {
        let (monitor, _, services, scheduler) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")])
        _ = await monitor.refresh(now: Self.now)
        services.remove(accountID: "acct-a")

        _ = await monitor.refresh(now: Self.now.addingTimeInterval(60))

        #expect(await scheduler.lastNotices.isEmpty)
    }
}

actor RecordingExpiryScheduler: RelayExpiryNotificationScheduling {
    private(set) var lastNotices: [RelayTokenExpiryReminder.Notice] = []
    private(set) var replaceCount = 0

    func replace(with notices: [RelayTokenExpiryReminder.Notice]) async {
        lastNotices = notices
        replaceCount += 1
    }
}
