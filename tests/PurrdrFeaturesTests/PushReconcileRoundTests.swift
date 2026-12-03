#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 推播對帳一輪(#760):撤銷、註冊、補名在同一輪完成,離線撤銷不遺失。
/// Seam:`PushService.reconcile()`;後台是 `HTTPStub`。
@MainActor
@Suite("推播對帳一輪")
struct PushReconcileRoundTests {
    static let registerPath = "/v1/members/me/push-pairings"
    static let studioHash = PushDevicesModelTests.studioHash
    static let staleHash = String(repeating: "9", count: 64)
    static var staleRevokePath: String { "\(registerPath)/\(staleHash)" }

    let backend = HTTPStub()
    let tokens = InMemoryTokenStore()
    let platform = FakePushPlatform()
    let store = InMemoryPushPairingStore()
    let pending = InMemoryPendingPushRevocations()

    init() throws {
        try tokens.setRefreshToken("refresh-1")
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-2", member: SubscriptionReplies.member)))
        platform.token = PushDevicesModelTests.token
        platform.status = .authorized
    }

    func service() -> PushService {
        PushService(
            session: MemberSession(transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens),
            platform: platform, store: store, device: PushDevicesModelTests.identity,
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production, pluginSource: "raychiutw/purrdr.host/host-plugin"),
            pendingRevocations: pending, isSignedIn: { true })
    }

    @Test("一輪:先撤銷待撤銷的,再註冊新配對並帶名稱,不另外補名")
    func revokesThenRegistersWithProfileInOneRound() async throws {
        store.setKeyHash(Self.studioHash, forHost: "studio")
        pending.add(Self.staleHash)
        backend.on("DELETE", Self.staleRevokePath, .empty(204))
        backend.on("POST", Self.registerPath, .json(201, #"{"registered":true}"#))
        let service = service()
        service.updateHostProfiles(["studio": PushHostProfile(name: "Studio Mac", icon: nil)])

        await service.reconcile()

        let paths = backend.requests.map { "\($0.method) \($0.path)" }.filter { $0.contains(Self.registerPath) }
        #expect(paths == ["DELETE \(Self.staleRevokePath)", "POST \(Self.registerPath)"])
        let registration = try #require(backend.requests(to: Self.registerPath).first?.json)
        #expect(registration["name"] as? String == "Studio Mac")
        #expect(pending.keyHashes.isEmpty)
        #expect(store.registeredTokens == [Self.studioHash: PushDevicesModelTests.tokenHex])
    }

    @Test("離線:撤銷與註冊都失敗,下一輪補上,不重複送已成功的")
    func offlineRoundIsCompletedNextRound() async {
        store.setKeyHash(Self.studioHash, forHost: "studio")
        pending.add(Self.staleHash)
        backend.on("DELETE", Self.staleRevokePath, .unreachable)
        backend.on("POST", Self.registerPath, .unreachable)
        let service = service()

        await service.reconcile()
        #expect(pending.keyHashes == [Self.staleHash])
        #expect(store.registeredTokens.isEmpty)

        backend.on("DELETE", Self.staleRevokePath, .empty(204))
        backend.on("POST", Self.registerPath, .json(201, #"{"registered":true}"#))
        await service.reconcile()
        #expect(pending.keyHashes.isEmpty)
        #expect(store.registeredTokens == [Self.studioHash: PushDevicesModelTests.tokenHex])

        await service.reconcile()
        #expect(backend.requests(to: Self.registerPath).count == 2)
        #expect(backend.requests(to: Self.staleRevokePath).count == 2)
    }

    static let activityPath = "/v1/members/me/live-activity-token"

    @Test("即時動態權杖(#763):和配對同一輪註冊;沒變不重送;沒有了就移除")
    func activityTokenRegisteredAndRemovedInRound() async throws {
        backend.on("PUT", Self.activityPath, .empty(204))
        backend.on("DELETE", Self.activityPath, .empty(204))
        let service = service()

        service.setActivityToken("act1")
        await service.reconcile()
        #expect(backend.requests(to: Self.activityPath).count == 1)
        let put = try #require(backend.requests(to: Self.activityPath).first)
        #expect(put.method == "PUT")
        #expect(put.json?["pushToken"] as? String == "act1")
        #expect(put.json?["environment"] as? String == "production")

        await service.reconcile()
        #expect(backend.requests(to: Self.activityPath).count == 1)

        service.setActivityToken(nil)
        await service.reconcile()
        #expect(backend.requests(to: Self.activityPath).map(\.method) == ["PUT", "DELETE"])
    }

    @Test("登出前移除即時動態權杖,連不上也不擋(後台會跟著工作階段清)")
    func removeActivityTokenIsBestEffort() async {
        backend.on("PUT", Self.activityPath, .empty(204))
        backend.on("DELETE", Self.activityPath, .unreachable)
        let service = service()
        service.setActivityToken("act1")
        await service.reconcile()
        await service.removeActivityToken()
        #expect(backend.requests(to: Self.activityPath).map(\.method) == ["PUT", "DELETE"])
    }
}
#endif
