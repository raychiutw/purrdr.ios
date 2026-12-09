#if os(macOS)
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 使用者選的即時動態清單送後台(#1228、ADR-0032、purrdr.server#92):整份取代、沒變不重送、
/// 空清單照送、後台移除權杖後補送、舊後台優雅退回、登出不送。Seam:`PushService.setActivityList`;後台是 `HTTPStub`。
@MainActor
@Suite("即時動態清單同步")
struct LiveActivityListSyncTests {
    static let listPath = "/v1/members/me/live-activity-list"
    static let tokenPath = "/v1/members/me/live-activity-token"
    static let a = PushActivityListItem(pairing: PushDevicesModelTests.studioHash, agentId: "w1:p1")
    static let b = PushActivityListItem(pairing: PushDevicesModelTests.studioHash, agentId: "w1:p2")

    let backend = HTTPStub()
    let tokens = InMemoryTokenStore()
    let platform = FakePushPlatform()
    let store = InMemoryPushPairingStore()

    init() throws {
        try tokens.setRefreshToken("refresh-1")
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-2", member: SubscriptionReplies.member)))
        platform.token = PushDevicesModelTests.token
        platform.status = .authorized
        backend.on("PUT", Self.listPath, .empty(204))
        backend.on("PUT", Self.tokenPath, .empty(204))
        backend.on("DELETE", Self.tokenPath, .empty(204))
    }

    func service() -> PushService {
        PushService(
            session: MemberSession(transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens),
            platform: platform, store: store, device: PushDevicesModelTests.identity,
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production, pluginSource: "raychiutw/purrdr.host/host-plugin"),
            isSignedIn: { true })
    }

    @Test("送出整份清單:帶這支裝置的 id 與項目(順序保留)")
    func sendsWholeList() async throws {
        let service = service()
        await service.setActivityList([Self.a, Self.b])?.value

        let puts = backend.requests(to: Self.listPath)
        #expect(puts.count == 1)
        let body = try #require(puts.first?.json)
        #expect(body["deviceId"] as? String == PushDevicesModelTests.identity.id.backendValue)
        let items = try #require(body["items"] as? [[String: String]])
        #expect(items == [["pairing": Self.a.pairing, "agentId": "w1:p1"], ["pairing": Self.b.pairing, "agentId": "w1:p2"]])
    }

    @Test("空清單也送(沒選任何聊天 = 後台不再顯示卡片)")
    func emptyListIsSent() async throws {
        let service = service()
        await service.setActivityList([])?.value

        let body = try #require(backend.requests(to: Self.listPath).first?.json)
        #expect((body["items"] as? [Any])?.isEmpty == true)
    }

    @Test("同一份清單不重送;改了才送")
    func unchangedListIsNotResent() async {
        let service = service()
        await service.setActivityList([Self.a])?.value
        #expect(service.setActivityList([Self.a]) == nil)
        await service.reconcile()
        #expect(backend.requests(to: Self.listPath).count == 1)

        await service.setActivityList([Self.a, Self.b])?.value
        #expect(backend.requests(to: Self.listPath).count == 2)
    }

    @Test("連不上:這輪失敗不丟,下一輪對帳補上")
    func failureIsRetriedNextRound() async {
        backend.on("PUT", Self.listPath, .unreachable)
        let service = service()
        await service.setActivityList([Self.a])?.value
        #expect(backend.requests(to: Self.listPath).count == 1)

        backend.on("PUT", Self.listPath, .empty(204))
        await service.reconcile(scope: .activityTokenOnly)
        #expect(backend.requests(to: Self.listPath).count == 2)
        await service.reconcile(scope: .activityTokenOnly)
        #expect(backend.requests(to: Self.listPath).count == 2)
    }

    @Test("後台移除活動權杖會連清單清掉:下一輪補送同一份清單")
    func tokenRemovalForcesResend() async {
        let service = service()
        service.setActivityToken("act1")
        await service.reconcile()
        await service.setActivityList([Self.a])?.value
        #expect(backend.requests(to: Self.listPath).count == 1)

        service.setActivityToken(nil)
        await service.reconcile()
        #expect(backend.requests(to: Self.tokenPath).map(\.method) == ["PUT", "DELETE"])

        service.setActivityToken("act2")
        await service.reconcile()
        #expect(backend.requests(to: Self.listPath).count == 2)
    }

    @Test("舊後台(404 not_found):不丟錯、通知退回自動挑選、之後不再送")
    func oldBackendFallsBack() async {
        backend.on("PUT", Self.listPath, .json(404, #"{"error":{"code":"not_found","message":"x"}}"#))
        let service = service()
        var supported: [Bool] = []
        service.onActivityListSupportChange = { supported.append($0) }

        await service.setActivityList([Self.a])?.value
        #expect(supported == [false])
        #expect(service.supportsActivityList == false)

        #expect(service.setActivityList([Self.b]) == nil)
        await service.reconcile(scope: .activityTokenOnly)
        #expect(backend.requests(to: Self.listPath).count == 1)
    }

    @Test("device_not_found 與 pairing_not_found 是介面在、但裝置或配對還沒登記:不當成舊後台,下一輪再試")
    func knownNotFoundIsNotAnOldBackend() async {
        backend.on("PUT", Self.listPath, .json(404, #"{"error":{"code":"pairing_not_found","message":"x"}}"#))
        let service = service()
        var supported: [Bool] = []
        service.onActivityListSupportChange = { supported.append($0) }

        await service.setActivityList([Self.a])?.value
        #expect(supported.isEmpty)
        #expect(service.supportsActivityList == nil)

        backend.on("PUT", Self.listPath, .empty(204))
        await service.reconcile(scope: .activityTokenOnly)
        #expect(backend.requests(to: Self.listPath).count == 2)
        #expect(supported == [true])
    }

    @Test("登出:移除權杖時不送清單,清單也忘掉;重新登入後會重送")
    func signOutDoesNotSendAndForgets() async {
        let service = service()
        service.setActivityToken("act1")
        await service.setActivityList([Self.a])?.value
        await service.removeActivityToken()
        #expect(backend.requests(to: Self.listPath).count == 1)

        await service.reconcile(scope: .activityTokenOnly)
        #expect(backend.requests(to: Self.listPath).count == 1)
        await service.setActivityList([Self.a])?.value
        #expect(backend.requests(to: Self.listPath).count == 2)
    }
}
#endif
