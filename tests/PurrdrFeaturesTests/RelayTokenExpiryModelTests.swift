import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 帳號頁的權杖到期提醒 model(purrdr.ios#1313):換會員與登出清狀態、查詢結果對應提醒、讀取途中換人就丟棄結果。
@MainActor
@Suite("權杖到期提醒:model")
struct RelayTokenExpiryModelTests {
    static let memberA = Member(id: "member-a", identities: [])
    static let memberB = Member(id: "member-b", identities: [])
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let tenDaysLater = now.addingTimeInterval(10 * 86_400)
    static let verifyURL = "https://api.cloudflare.com/client/v4/user/tokens/verify"

    static func verifyResponse(expiresAt: Date?, status: String = "active") -> RelayDeployResponse {
        let expiry = expiresAt.map { #","expires_on":"\#(ISO8601DateFormatter().string(from: $0))""# } ?? ""
        return RelayDeployResponse(status: 200, body: Data(#"{"success":true,"errors":[],"result":{"id":"tok-1","status":"\#(status)"\#(expiry)}}"#.utf8))
    }

    static let revoked = RelayDeployResponse(status: 401, body: Data(#"{"success":false,"errors":[{"code":1000,"message":"bad"}]}"#.utf8))

    func makeModel(
        transport: any RelayDeployTransport, binding: RelayBinding? = nil, tokenOfMemberA: String? = "cf-secret"
    ) throws -> (RelayTokenExpiryModel, ModelExpiryScheduler) {
        let tokens = InMemoryRelayTokenStore()
        if let tokenOfMemberA { try tokens.setToken(tokenOfMemberA, memberID: Self.memberA.id) }
        let scheduler = ModelExpiryScheduler()
        let monitor = RelayTokenExpiryMonitor(
            transport: transport, backend: FakeBinding(binding: binding), tokens: tokens, log: InMemoryRelayTokenCheckLog(), scheduler: scheduler)
        let now = Self.now
        let model = RelayTokenExpiryModel(monitor: monitor, deviceID: { "device-1" }, now: { now })
        return (model, scheduler)
    }

    @Test("有權杖:30 天內到期顯示剩幾天,沒有失效")
    func upcomingExpiryShowsReminder() async throws {
        let (model, _) = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.verifyResponse(expiresAt: Self.tenDaysLater)]))

        await model.refresh(for: Self.memberA)

        guard case .upcoming(let daysLeft, _) = model.reminder else {
            Issue.record("沒有到期提醒:\(String(describing: model.reminder))")
            return
        }
        #expect(daysLeft == 10)
        #expect(model.tokenInvalid == false)
        #expect(model.needsNewToken == false)
    }

    @Test("權杖被撤銷:標記失效、需要重建、沒有提醒")
    func revokedTokenNeedsNewToken() async throws {
        let (model, _) = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.revoked]))

        await model.refresh(for: Self.memberA)

        #expect(model.tokenInvalid)
        #expect(model.reminder == nil)
        #expect(model.needsNewToken)
    }

    @Test("沒有權杖:用後台記的到期日提醒,不連 Cloudflare")
    func withoutTokenUsesBackendExpiry() async throws {
        let transport = FakeRoutes([:])
        let binding = RelayBinding(
            accountID: "acct", relayURL: "wss://r.example", relayVersion: "1.1.0", updatedDeviceID: "d",
            tokens: [RelayBindingToken(tokenID: "t", expiresAt: Self.tenDaysLater, deviceID: "d")])
        let (model, _) = try makeModel(transport: transport, binding: binding, tokenOfMemberA: nil)

        await model.refresh(for: Self.memberA)

        #expect(model.reminder == .upcoming(daysLeft: 10, expiresAt: Self.tenDaysLater))
        #expect(await transport.requests.isEmpty)
    }

    @Test("查不到(連不上):保留原本的狀態")
    func unavailableKeepsState() async throws {
        let transport = FakeRoutes(["GET \(Self.verifyURL)": Self.verifyResponse(expiresAt: Self.tenDaysLater)])
        let (model, _) = try makeModel(transport: transport)
        await model.refresh(for: Self.memberA)
        let before = model.reminder
        await transport.replace([:])
        await model.refresh(for: Self.memberA)

        #expect(before != nil)
        #expect(model.reminder == before)
    }

    @Test("登出:清掉畫面狀態與排好的通知")
    func signOutClearsStateAndNotices() async throws {
        let (model, scheduler) = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.revoked]))
        await model.refresh(for: Self.memberA)
        #expect(model.tokenInvalid)
        let replacesBefore = await scheduler.replaceCount

        await model.refresh(for: nil)

        #expect(model.tokenInvalid == false)
        #expect(model.reminder == nil)
        #expect(await scheduler.replaceCount == replacesBefore + 1)
        #expect(await scheduler.lastNotices.isEmpty)
    }

    @Test("換登入其他會員:不帶著上一位會員的失效或提醒")
    func switchingMemberClearsPreviousState() async throws {
        let (model, _) = try makeModel(transport: FakeRoutes(["GET \(Self.verifyURL)": Self.revoked]))
        await model.refresh(for: Self.memberA)
        #expect(model.tokenInvalid)

        await model.refresh(for: Self.memberB)

        #expect(model.tokenInvalid == false)
        #expect(model.reminder == nil)
    }

    @Test("讀取途中換了會員:舊會員的結果丟棄")
    func resultOfPreviousMemberIsDiscarded() async throws {
        let gated = GatedCloudflare(response: Self.revoked)
        let (model, _) = try makeModel(transport: gated)
        let slowRefresh = Task { await model.refresh(for: Self.memberA) }
        while !(await gated.arrived) { await Task.yield() }

        await model.refresh(for: Self.memberB)
        await gated.release()
        await slowRefresh.value

        #expect(model.tokenInvalid == false)
        #expect(model.reminder == nil)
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

/// 第一個請求卡住,直到測試放行(模擬讀取途中使用者換了會員)。
actor GatedCloudflare: RelayDeployTransport {
    private let response: RelayDeployResponse
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var arrived = false

    init(response: RelayDeployResponse) { self.response = response }

    func send(_ request: RelayDeployRequest) async throws -> RelayDeployResponse {
        arrived = true
        await withCheckedContinuation { continuation = $0 }
        return response
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}
