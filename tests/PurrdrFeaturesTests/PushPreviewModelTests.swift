#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 通知帶內容(#961、#953):每台主機一個開關,預設關;開關同時寫後台配對旗標(PATCH)與主機配對檔(`push.update_muted`)。
/// 後台以 `HTTPStub` 擋,主機是 `FakePushPluginHost`。
@MainActor
@Suite("通知帶內容:每台主機的開關")
struct PushPreviewModelTests {
    static let deviceID = PushDeviceID(rawValue: "6f1c2a4e-3b7d-4c8e-9a10-2b3c4d5e6f70")!
    static let registered = #"{"registered":true}"#

    let backend = HTTPStub()
    let tokens = InMemoryTokenStore()
    let platform = FakePushPlatform()
    let store = InMemoryPushPairingStore()
    let pluginHost = FakePushPluginHost()
    let pushService: PushService

    init() throws {
        try tokens.setRefreshToken("refresh-1")
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-2", member: SubscriptionReplies.member)))
        platform.token = Data(repeating: 0x5E, count: 32)
        platform.status = .authorized
        backend.on("POST", "/v1/members/me/push-pairings", .json(201, Self.registered))
        pushService = PushService(
            session: MemberSession(transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens),
            platform: platform, store: store, device: PushDeviceIdentity(id: Self.deviceID, name: "iPhone", model: .iPhone),
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production, pluginSource: "raychiutw/purrdr.host/host-plugin"),
            isSignedIn: { true })
    }

    /// 開啟通知、確認安裝,並查過一次狀態(畫面進來時會做,讀到主機有沒有支援)。
    func turnedOn(muted: Set<String> = []) async -> PushModel {
        let model = PushModel(
            service: pushService, hostID: "studio",
            installer: pushService.installer { [pluginHost] in pluginHost.installer(deviceID: $0) }, muted: { muted })
        await model.requestOn()
        await model.confirm()
        await model.refreshStatus()
        return model
    }

    func patchURL() throws -> String {
        "/v1/members/me/push-pairings/\(try #require(store.keyHash(forHost: "studio")))"
    }

    func stubPatch(includePreview: Bool, status: Int = 200) throws {
        let hash = try #require(store.keyHash(forHost: "studio"))
        backend.on("PATCH", try patchURL(), .json(status, #"{"pairing":{"keyHash":"\#(hash)","name":null,"icon":null,"kinds":["blocked","done"],"includePreview":\#(includePreview)}}"#))
    }

    var hostWrites: [String] { pluginHost.calls.filter { $0.hasPrefix("updateMuted") } }

    @Test("預設關:新開啟註冊不帶旗標,主機配對檔沒有 preview,開關是關的")
    func defaultsOff() async throws {
        let model = await turnedOn()

        #expect(model.includePreview == false)
        #expect(model.supportsPreview)
        let post = try #require(backend.requests(to: "/v1/members/me/push-pairings").first { $0.method == "POST" })
        #expect(post.json?["includePreview"] == nil)
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.includePreview == false)
    }

    @Test("打開:先 PATCH 後台旗標、再改主機配對檔;本機紀錄與開關跟著開")
    func enableWritesBackendThenHost() async throws {
        let model = await turnedOn(muted: ["s1"])
        try stubPatch(includePreview: true)

        await model.setIncludePreview(true)

        #expect(model.includePreview)
        #expect(model.problem == nil)
        let patch = try #require(backend.requests(to: try patchURL()).first)
        #expect(patch.method == "PATCH")
        #expect(patch.json?["includePreview"] as? Bool == true)
        #expect(patch.json?["kinds"] == nil)
        let file = try #require(pluginHost.pairing(deviceID: Self.deviceID))
        #expect(file.includePreview)
        #expect(file.muted == ["s1"])
        #expect(store.includePreview(forKeyHash: try #require(store.keyHash(forHost: "studio"))))
    }

    @Test("關閉:先改主機(不再送內容)、再 PATCH 後台")
    func disableWritesHostThenBackend() async throws {
        let model = await turnedOn()
        try stubPatch(includePreview: true)
        await model.setIncludePreview(true)
        try stubPatch(includePreview: false)

        await model.setIncludePreview(false)

        #expect(model.includePreview == false)
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.includePreview == false)
        let patches = try backend.requests(to: patchURL()).filter { $0.method == "PATCH" }
        #expect(patches.last?.json?["includePreview"] as? Bool == false)
        #expect(hostWrites.last == "updateMuted \(Self.deviceID.rawValue) preview=false")
    }

    @Test("主機寫入失敗:後台的旗標還原成關,開關維持關並說明")
    func hostFailureRollsBackBackend() async throws {
        let model = await turnedOn()
        try stubPatch(includePreview: true)
        pluginHost.setUpdateMutedFailure(HostServiceError.connectionLost)

        await model.setIncludePreview(true)

        #expect(model.includePreview == false)
        guard case .previewUpdateFailed? = model.problem else { Issue.record("沒有說明:\(String(describing: model.problem))"); return }
        let patches = try backend.requests(to: patchURL()).filter { $0.method == "PATCH" }
        #expect(patches.compactMap { $0.json?["includePreview"] as? Bool } == [true, false])
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.includePreview == false)
    }

    @Test("後台拒絕:主機配對檔不動,維持關並說明")
    func backendFailureLeavesHostUntouched() async throws {
        let model = await turnedOn()
        let hash = try #require(store.keyHash(forHost: "studio"))
        backend.on("PATCH", try patchURL(), .json(404, #"{"error":{"code":"pairing_not_found","message":"no"}}"#))
        _ = hash

        await model.setIncludePreview(true)

        #expect(model.includePreview == false)
        guard case .previewUpdateFailed? = model.problem else { Issue.record("沒有說明:\(String(describing: model.problem))"); return }
        #expect(hostWrites.isEmpty)
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.includePreview == false)
    }

    @Test("舊版主機服務(沒有 push_preview):不支援、不能開,什麼都不送")
    func oldHostServiceCannotEnable() async throws {
        pluginHost.setSupportsPreview(false)
        let model = await turnedOn()

        await model.setIncludePreview(true)

        #expect(model.supportsPreview == false)
        #expect(model.includePreview == false)
        #expect(hostWrites.isEmpty)
        #expect(try backend.requests(to: patchURL()).filter { $0.method == "PATCH" }.isEmpty)
    }

    @Test("重新讀後台配對:旗標以後台為準(重裝或別處改過),開關跟著")
    func backendFlagWins() async throws {
        let model = await turnedOn()
        let hash = try #require(store.keyHash(forHost: "studio"))
        backend.on("GET", "/v1/push-kinds", .json(200, #"{"kinds":[]}"#))
        backend.on("GET", "/v1/members/me/push-pairings", .json(200, #"{"pairings":[{"keyHash":"\#(hash)","kinds":["blocked","done"],"includePreview":true}]}"#))

        await model.refreshKindSettings()

        #expect(model.includePreview)
        #expect(store.includePreview(forKeyHash: hash))
    }

    @Test("改靜音不動「通知帶內容」:主機配對檔的旗標維持")
    func mutingKeepsPreview() async throws {
        let model = await turnedOn()
        try stubPatch(includePreview: true)
        await model.setIncludePreview(true)

        await model.syncMuted(["s9"])

        let file = try #require(pluginHost.pairing(deviceID: Self.deviceID))
        #expect(file.muted == ["s9"])
        #expect(file.includePreview)
    }

    @Test("關閉通知再開:旗標回到關(新配對預設關)")
    func turningOffResetsFlag() async throws {
        let model = await turnedOn()
        try stubPatch(includePreview: true)
        await model.setIncludePreview(true)
        let hash = try #require(store.keyHash(forHost: "studio"))
        backend.on("DELETE", "/v1/members/me/push-pairings/\(hash)", .empty(204))

        await model.turnOff()

        #expect(model.includePreview == false)
        #expect(store.includePreview(forKeyHash: hash) == false)
    }
}
#endif
