#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 0.55 以前用 SSH 腳本裝的推播配對(主機上的 `~/.purrdr/push-<裝置 id>/pairing`)在改走主機服務後的相容(#944)。
/// 主機服務讀寫同一個路徑,所以舊配對仍有效;這裡守住 app 端:本機紀錄還在時不重新安裝、種類走後台 PATCH;
/// 本機紀錄不在時開啟會覆寫主機上的舊配對。
@MainActor
@Suite("舊 SSH 腳本配對的相容(#944)")
struct PushLegacyPairingTests {
    static let deviceID = PushDeviceID(rawValue: "6f1c2a4e-3b7d-4c8e-9a10-2b3c4d5e6f70")!
    static let endpoint = URL(string: "https://backend.test/v1/push")!

    let backend = HTTPStub()
    let tokens = InMemoryTokenStore()
    let platform = FakePushPlatform()
    let store = InMemoryPushPairingStore()
    let host = FakePushPluginHost(user: "ray")
    let pushService: PushService
    let pending = InMemoryPendingPushRevocations()

    init() throws {
        try tokens.setRefreshToken("refresh-1")
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-2", member: SubscriptionReplies.member)))
        platform.token = Data(repeating: 0x5E, count: 32)
        platform.status = .authorized
        let session = MemberSession(
            transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens)
        pushService = PushService(
            session: session, platform: platform, store: store, device: PushDeviceIdentity(id: Self.deviceID, name: "iPhone", model: .iPhone),
            configuration: PushConfiguration(endpoint: Self.endpoint, environment: .production, pluginSource: "raychiutw/purrdr.host/host-plugin"),
            pendingRevocations: pending, isSignedIn: { true })
    }

    /// 主機上留著舊腳本裝的配對與外掛;回傳舊配對的後台雜湊。
    func seedLegacyPairing() async throws -> String {
        let legacy = PushPairingKey.generate()
        host.installPluginOutsidePurrdr()
        try await host.installer(deviceID: Self.deviceID).install(PushPairingFile(endpoint: Self.endpoint, key: legacy, muted: []))
        return legacy.hash
    }

    func model() -> PushModel {
        PushModel(
            service: pushService, hostID: "studio",
            installer: pushService.installer { [host] in host.installer(deviceID: $0) }, muted: { [] })
    }

    static let catalog = #"""
        {"kinds":[
          {"code":"blocked","name":{"en":"Needs You"},"description":{"en":"Waiting."},"defaultOn":true,"transports":["ssh","https"],"order":10},
          {"code":"done","name":{"en":"Finished"},"description":{"en":"Done."},"defaultOn":false,"transports":["ssh","https"],"order":20}
        ]}
        """#

    @Test("本機紀錄還在、主機有舊配對:顯示開啟,切種類只走後台 PATCH,不重新安裝、不重註冊、不撤銷")
    func localRecordKeepsLegacyPairingOn() async throws {
        let legacyHash = try await seedLegacyPairing()
        store.setKeyHash(legacyHash, forHost: "studio")
        store.setKinds([.blocked], forKeyHash: legacyHash)
        backend.on("GET", "/v1/push-kinds", .json(200, Self.catalog))
        backend.on("GET", "/v1/members/me/push-pairings", .json(200, #"{"pairings":[]}"#))
        backend.on(
            "PATCH", "/v1/members/me/push-pairings/\(legacyHash)",
            .json(200, #"{"pairing":{"keyHash":"\#(legacyHash)","name":null,"icon":null,"kinds":["blocked","done"]}}"#))
        await pushService.settings.load()
        let callsBefore = host.calls.count

        let model = model()
        #expect(model.state == .on)
        #expect(model.isAvailable)
        await model.setKind(.done, isOn: true)

        #expect(model.kinds == [.blocked, .done])
        #expect(model.problem == nil)
        let patch = try #require(backend.requests(to: "/v1/members/me/push-pairings/\(legacyHash)").first)
        #expect(patch.method == "PATCH")
        #expect(backend.requests(to: "/v1/members/me/push-pairings").filter { $0.method == "POST" }.isEmpty)
        #expect(host.calls.dropFirst(callsBefore).filter { $0.hasPrefix("install") || $0.hasPrefix("remove") }.isEmpty)
        #expect(host.pairing(deviceID: Self.deviceID)?.key.hash == legacyHash)
    }

    @Test("本機紀錄不在(重裝)、主機有舊配對:開啟前先撤銷後台的舊雜湊,以新密鑰覆寫,外掛不重裝(#955)")
    func reinstallRevokesLegacyPairing() async throws {
        let legacyHash = try await seedLegacyPairing()
        backend.on("POST", "/v1/members/me/push-pairings", .json(201, #"{"registered":true}"#))
        backend.on("DELETE", "/v1/members/me/push-pairings/\(legacyHash)", .json(204, ""))
        let model = model()
        #expect(model.state == .off)

        await model.requestOn()
        #expect(model.state == .confirming(user: "ray"))
        await model.confirm()

        #expect(model.state == .on)
        let newHash = try #require(store.keyHash(forHost: "studio"))
        #expect(newHash != legacyHash)
        #expect(host.pairing(deviceID: Self.deviceID)?.key.hash == newHash)
        #expect(host.pluginInstalled)
        let revoke = try #require(backend.requests(to: "/v1/members/me/push-pairings/\(legacyHash)").first)
        #expect(revoke.method == "DELETE")
        #expect(backend.requests(to: "/v1/members/me/push-pairings/\(newHash)").isEmpty)
    }

    @Test("舊主機服務不回報雜湊:照舊覆寫,不撤銷(已知限制)")
    func hostWithoutKeyHashDoesNotRevoke() async throws {
        let legacyHash = try await seedLegacyPairing()
        host.setReportsKeyHash(false)
        backend.on("POST", "/v1/members/me/push-pairings", .json(201, #"{"registered":true}"#))
        let model = model()
        await model.requestOn()
        await model.confirm()

        #expect(model.state == .on)
        #expect(backend.requests(to: "/v1/members/me/push-pairings/\(legacyHash)").isEmpty)
    }

    @Test("撤銷舊雜湊失敗:不擋開啟,進待撤銷清單")
    func revokeFailureDoesNotBlockTurningOn() async throws {
        let legacyHash = try await seedLegacyPairing()
        backend.on("POST", "/v1/members/me/push-pairings", .json(201, #"{"registered":true}"#))
        backend.on("DELETE", "/v1/members/me/push-pairings/\(legacyHash)", .json(500, #"{"error":"boom"}"#))
        let model = model()
        await model.requestOn()
        await model.confirm()

        #expect(model.state == .on)
        #expect(pending.keyHashes.contains(legacyHash))
    }
}
#endif
