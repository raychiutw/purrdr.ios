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

    // MARK: - 移除與對帳並行(MemberPartitionTests 登出偶發紅燈的根因)

    func service(transport: GatedBackendTransport) -> PushService {
        PushService(
            session: MemberSession(transport: transport, tokenStore: tokens),
            platform: platform, store: store, device: PushDevicesModelTests.identity,
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production, pluginSource: "raychiutw/purrdr.host/host-plugin"),
            pendingRevocations: pending, isSignedIn: { true })
    }

    @Test("移除即時動態權杖時又有一輪對帳:後台只收到一次移除")
    func removalDuringReconcileSendsOneDelete() async {
        backend.on("PUT", Self.activityPath, .empty(204))
        backend.on("DELETE", Self.activityPath, .empty(204))
        let gate = GatedBackendTransport(
            base: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), holding: "DELETE", path: Self.activityPath)
        let service = service(transport: gate)
        service.setActivityToken("act1")
        await service.reconcile()

        let removal = Task { await service.removeActivityToken() }
        await gate.waitForArrival()
        // 移除還在路上時,另一個對帳(例如活動權杖變更觸發的)開始。
        let round = Task { await service.reconcile() }
        for _ in 0..<50 { await Task.yield() }
        gate.release()
        await removal.value
        await round.value

        #expect(backend.requests(to: Self.activityPath).map(\.method) == ["PUT", "DELETE"])
    }

    @Test("對帳還在註冊權杖時登出移除:等那輪做完再移除,後台不留下權杖")
    func removalWaitsForRegistrationInFlight() async {
        backend.on("PUT", Self.activityPath, .empty(204))
        backend.on("DELETE", Self.activityPath, .empty(204))
        let gate = GatedBackendTransport(
            base: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), holding: "PUT", path: Self.activityPath)
        let service = service(transport: gate)
        service.setActivityToken("act1")
        let round = Task { await service.reconcile() }
        await gate.waitForArrival()

        let removal = Task { await service.removeActivityToken() }
        for _ in 0..<50 { await Task.yield() }
        gate.release()
        await removal.value
        await round.value

        #expect(backend.requests(to: Self.activityPath).map(\.method) == ["PUT", "DELETE"])
    }
}

/// 擋住指定路徑與方法的請求,直到 `release()`;其餘照送。
final class GatedBackendTransport: BackendTransport, @unchecked Sendable {
    private let base: any BackendTransport
    private let method: String
    private let path: String
    private let lock = NSLock()
    private var released = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private let arrivals: AsyncStream<Void>
    private let arrived: AsyncStream<Void>.Continuation

    init(base: any BackendTransport, holding method: String, path: String) {
        self.base = base
        self.method = method
        self.path = path
        (arrivals, arrived) = AsyncStream<Void>.makeStream()
    }

    func send(_ request: BackendRequest) async throws -> BackendResponse {
        if request.method == method, request.path == path {
            await withCheckedContinuation { continuation in
                let resumeNow = lock.withLock {
                    if released { return true }
                    held.append(continuation)
                    return false
                }
                arrived.yield()
                if resumeNow { continuation.resume() }
            }
        }
        return try await base.send(request)
    }

    /// 等第一個被擋的請求到達。
    func waitForArrival() async {
        for await _ in arrivals { return }
    }

    func release() {
        let waiting = lock.withLock {
            released = true
            defer { held = [] }
            return held
        }
        for continuation in waiting { continuation.resume() }
    }
}
#endif
