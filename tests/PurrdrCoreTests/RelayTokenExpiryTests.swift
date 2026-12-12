import Foundation
import PurrdrCore
import Testing

/// Cloudflare API 權杖到期提醒(purrdr.ios#1313):提醒日期的計算,與每日查詢、排通知、後台回報的串接。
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
        let notices = RelayTokenExpiryReminder.notices(expiresAt: expiresAt, now: Self.taipei(2026, 12, 12), calendar: Self.calendar)

        #expect(notices.map(\.daysBefore) == [30, 7, 1])
        #expect(notices.map(\.fireDate) == [Self.taipei(2027, 1, 29, 10), Self.taipei(2027, 2, 21, 10), Self.taipei(2027, 2, 27, 10)])
    }

    @Test("已經過了的提醒日不排")
    func skipsNoticesAlreadyInThePast() {
        let expiresAt = Self.taipei(2027, 1, 5, 8)
        let notices = RelayTokenExpiryReminder.notices(expiresAt: expiresAt, now: Self.taipei(2026, 12, 28, 12), calendar: Self.calendar)

        #expect(notices.map(\.daysBefore) == [7, 1])
    }

    @Test("沒設到期日的權杖不提醒")
    func noExpiryMeansNoNotices() {
        #expect(RelayTokenExpiryReminder.notices(expiresAt: nil, now: Self.taipei(2026, 12, 12), calendar: Self.calendar).isEmpty)
        #expect(RelayTokenExpiryReminder.status(expiresAt: nil, now: Self.taipei(2026, 12, 12), calendar: Self.calendar) == nil)
    }

    @Test("已過期不排通知")
    func expiredHasNoNotices() {
        let expiresAt = Self.taipei(2026, 12, 1)
        #expect(RelayTokenExpiryReminder.notices(expiresAt: expiresAt, now: Self.taipei(2026, 12, 12), calendar: Self.calendar).isEmpty)
    }

    @Test("通知識別碼固定,同一天數重排會蓋掉舊的")
    func identifiersAreStable() {
        let notices = RelayTokenExpiryReminder.notices(
            expiresAt: Self.taipei(2027, 2, 28, 8), now: Self.taipei(2026, 12, 12), calendar: Self.calendar)
        #expect(notices.map(\.identifier) == ["relay-token-expiry-30", "relay-token-expiry-7", "relay-token-expiry-1"])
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

    func makeMonitor(
        _ routes: [String: RelayDeployResponse], backend: ExpiryFakeBackend = ExpiryFakeBackend(), tokens: [String: String] = ["member-1": "cf-secret"],
        log: InMemoryRelayTokenCheckLog = InMemoryRelayTokenCheckLog(), scheduler: RecordingExpiryScheduler = RecordingExpiryScheduler()
    ) -> (RelayTokenExpiryMonitor, FakeCloudflare, ExpiryFakeBackend, RecordingExpiryScheduler, InMemoryRelayTokenCheckLog) {
        let cloudflare = FakeCloudflare(routes)
        let store = InMemoryRelayTokenStore()
        for (memberID, token) in tokens { try? store.setToken(token, memberID: memberID) }
        let monitor = RelayTokenExpiryMonitor(
            transport: cloudflare, backend: backend, tokens: store, log: log, scheduler: scheduler, calendar: Self.calendar)
        return (monitor, cloudflare, backend, scheduler, log)
    }

    static func verified(expiresOn: String?, status: String = "active") -> RelayDeployResponse {
        let expires = expiresOn.map { #","expires_on":"\#($0)""# } ?? ""
        return RelayDeployResponse(status: 200, body: Data(#"{"success":true,"errors":[],"messages":[],"result":{"id":"tok-1","status":"\#(status)"\#(expires)}}"#.utf8))
    }

    @Test("有權杖:查 tokens/verify、回報後台新的到期日、排通知")
    func holderChecksReportsAndSchedules() async throws {
        let (monitor, cloudflare, backend, scheduler, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")])

        let outcome = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)

        #expect(outcome == .checked(expiresAt: Date(timeIntervalSince1970: 1_803_772_800)))
        #expect(await cloudflare.requests.map { "\($0.method) \($0.url.absoluteString)" } == [Self.verifyURL])
        #expect(await cloudflare.requests.first?.headers["Authorization"] == "Bearer cf-secret")
        #expect(await backend.reports == [.init(tokenID: "tok-1", expiresAt: Date(timeIntervalSince1970: 1_803_772_800), deviceID: "device-1")])
        #expect(await scheduler.lastNotices.map(\.daysBefore) == [30, 7, 1])
    }

    @Test("一天內不重複查:第二次直接用上次的結果,不打 Cloudflare")
    func atMostOneCheckPerDay() async {
        let (monitor, cloudflare, _, scheduler, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")])
        _ = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)

        let again = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now.addingTimeInterval(3 * 3600))

        #expect(again == .checked(expiresAt: Date(timeIntervalSince1970: 1_803_772_800)))
        #expect(await cloudflare.requests.count == 1)
        #expect(await scheduler.replaceCount == 2)
    }

    @Test("隔天再查一次")
    func checksAgainTheNextDay() async {
        let (monitor, cloudflare, _, _, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")])
        _ = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)

        _ = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now.addingTimeInterval(25 * 3600))

        #expect(await cloudflare.requests.count == 2)
    }

    @Test("沒設到期日的權杖:回報沒有到期日、不排通知")
    func tokenWithoutExpiry() async {
        let (monitor, _, backend, scheduler, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: nil)])

        let outcome = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)

        #expect(outcome == .checked(expiresAt: nil))
        #expect(await backend.reports == [.init(tokenID: "tok-1", expiresAt: nil, deviceID: "device-1")])
        #expect(await scheduler.lastNotices.isEmpty)
    }

    @Test("權杖被撤銷(401):提示重建、清掉排好的通知,當天不再查")
    func revokedToken() async {
        let (monitor, cloudflare, _, scheduler, _) = makeMonitor([Self.verifyURL: RelayDeployerTests.failure(401, code: 1000)])

        let first = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)
        let second = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now.addingTimeInterval(600))

        #expect(first == .tokenInvalid)
        #expect(second == .tokenInvalid)
        #expect(await cloudflare.requests.count == 1)
        #expect(await scheduler.lastNotices.isEmpty)
    }

    @Test("權杖已過期或停用(status 不是 active):提示重建")
    func inactiveToken() async {
        let (monitor, _, backend, _, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2026-12-01T00:00:00Z", status: "expired")])

        #expect(await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now) == .tokenInvalid)
        #expect(await backend.reports.isEmpty)
    }

    @Test("換了新權杖,不沿用舊權杖失效的紀錄")
    func newTokenIgnoresOldInvalidRecord() async {
        let log = InMemoryRelayTokenCheckLog()
        let (oldMonitor, _, _, _, _) = makeMonitor([Self.verifyURL: RelayDeployerTests.failure(401, code: 1000)], log: log)
        _ = await oldMonitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)

        let (newMonitor, cloudflare, _, _, _) = makeMonitor(
            [Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")], tokens: ["member-1": "cf-new"], log: log)
        let outcome = await newMonitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now.addingTimeInterval(600))

        #expect(outcome == .checked(expiresAt: Date(timeIntervalSince1970: 1_803_772_800)))
        #expect(await cloudflare.requests.count == 1)
    }

    @Test("連不上 Cloudflare:不記查過、不動已排的通知,下次再查")
    func unreachableKeepsEverythingAndRetries() async {
        let (monitor, cloudflare, backend, scheduler, _) = makeMonitor([:])

        let outcome = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)
        _ = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now.addingTimeInterval(60))

        #expect(outcome == .unavailable)
        #expect(await cloudflare.requests.count == 2)
        #expect(await backend.reports.isEmpty)
        #expect(await scheduler.replaceCount == 0)
    }

    @Test("後台回報失敗也照樣排通知")
    func reportFailureStillSchedules() async {
        let (monitor, _, _, scheduler, _) = makeMonitor(
            [Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")], backend: ExpiryFakeBackend(reportFails: true))

        let outcome = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)

        #expect(outcome == .checked(expiresAt: Date(timeIntervalSince1970: 1_803_772_800)))
        #expect(await scheduler.lastNotices.count == 3)
    }

    // MARK: - 沒有權杖的手機

    @Test("沒有權杖:依後台記的到期日顯示並排通知,不連 Cloudflare")
    func deviceWithoutTokenUsesBackendExpiry() async {
        let binding = ExpiryFakeBackend.binding(tokens: [
            RelayBindingToken(tokenID: "t-old", expiresAt: Date(timeIntervalSince1970: 1_800_000_000), deviceID: "d"),
            RelayBindingToken(tokenID: "t-new", expiresAt: Date(timeIntervalSince1970: 1_803_772_800), deviceID: "d"),
        ])
        let (monitor, cloudflare, _, scheduler, _) = makeMonitor([:], backend: ExpiryFakeBackend(binding: binding), tokens: [:])

        let outcome = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)

        #expect(outcome == .fromBackend(expiresAt: Date(timeIntervalSince1970: 1_803_772_800)))
        #expect(await cloudflare.requests.isEmpty)
        #expect(await scheduler.lastNotices.map(\.daysBefore) == [30, 7, 1])
    }

    @Test("沒有權杖、後台也沒記到期日:不提醒")
    func deviceWithoutTokenAndNoBackendExpiry() async {
        let binding = ExpiryFakeBackend.binding(tokens: [RelayBindingToken(tokenID: "t", expiresAt: nil, deviceID: "d")])
        let (monitor, _, _, scheduler, _) = makeMonitor([:], backend: ExpiryFakeBackend(binding: binding), tokens: [:])

        #expect(await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now) == .fromBackend(expiresAt: nil))
        #expect(await scheduler.lastNotices.isEmpty)
    }

    @Test("沒綁定中繼或讀不到後台:不提醒、清掉通知")
    func noBindingOrBackendFailure() async {
        let (noBinding, _, _, schedulerA, _) = makeMonitor([:], backend: ExpiryFakeBackend(binding: nil), tokens: [:])
        #expect(await noBinding.refresh(memberID: "member-1", deviceID: "d", now: Self.now) == .fromBackend(expiresAt: nil))
        #expect(await schedulerA.lastNotices.isEmpty)

        let (failing, _, _, schedulerB, _) = makeMonitor([:], backend: ExpiryFakeBackend(readFails: true), tokens: [:])
        #expect(await failing.refresh(memberID: "member-1", deviceID: "d", now: Self.now) == .unavailable)
        #expect(await schedulerB.replaceCount == 0)
    }

    @Test("登出時清掉排好的通知")
    func clearRemovesNotices() async {
        let (monitor, _, _, scheduler, _) = makeMonitor([Self.verifyURL: Self.verified(expiresOn: "2027-02-28T00:00:00Z")])
        _ = await monitor.refresh(memberID: "member-1", deviceID: "device-1", now: Self.now)

        await monitor.clear()

        #expect(await scheduler.lastNotices.isEmpty)
    }
}

actor ExpiryFakeBackend: RelayBindingBackend {
    struct Report: Equatable {
        var tokenID: String
        var expiresAt: Date?
        var deviceID: String
    }

    private(set) var reports: [Report] = []
    private let binding: RelayBinding?
    private let reportFails: Bool
    private let readFails: Bool

    init(binding: RelayBinding? = nil, reportFails: Bool = false, readFails: Bool = false) {
        self.binding = binding
        self.reportFails = reportFails
        self.readFails = readFails
    }

    static func binding(tokens: [RelayBindingToken]) -> RelayBinding {
        RelayBinding(accountID: "acct", relayURL: "wss://r.example", relayVersion: "1.1.0", updatedDeviceID: "d", tokens: tokens)
    }

    func relayBinding() async throws -> RelayBinding? {
        if readFails { throw BackendError.invalidResponse }
        return binding
    }

    func bindRelay(accountID: String, relayURL: String, relayVersion: String, deviceID: String) async throws {}

    func unbindRelay() async throws {}

    func reportRelayToken(tokenID: String, expiresAt: Date?, deviceID: String) async throws {
        if reportFails { throw BackendError.invalidResponse }
        reports.append(Report(tokenID: tokenID, expiresAt: expiresAt, deviceID: deviceID))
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
