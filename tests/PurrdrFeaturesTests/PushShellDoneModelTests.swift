#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// shell 指令完成推播可單獨關閉(purrdr.host#246):每台主機一個開關,預設開;只寫主機(後台不知道),
/// 主機是 `FakePushPluginHost`。
@MainActor
@Suite("指令完成推播:每台主機的開關")
struct PushShellDoneModelTests {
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

    func makeModel(muted: Set<String> = []) -> PushModel {
        PushModel(
            service: pushService, hostID: "studio",
            installer: pushService.installer { [pluginHost] in pluginHost.installer(deviceID: $0) }, muted: { muted })
    }

    /// 開啟通知、確認安裝,並查過一次狀態(畫面進來時會做,讀到主機有沒有支援)。
    func turnedOn(muted: Set<String> = []) async -> PushModel {
        let model = makeModel(muted: muted)
        await model.requestOn()
        await model.confirm()
        await model.refreshStatus()
        return model
    }

    var hostWrites: [String] { pluginHost.calls.filter { $0.hasPrefix("updateMuted") } }

    @Test("預設開:新開啟的主機配對檔不關閉,開關是開的、主機支援")
    func defaultsOn() async throws {
        let model = await turnedOn()

        #expect(model.supportsShellDone)
        #expect(model.notifyShellDone)
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.notifyShellDone == true)
    }

    @Test("關閉:只寫主機,帶 notifyShellDone=false,靜音與帶內容不動,沒有後台請求")
    func disableWritesOnlyHost() async throws {
        let model = await turnedOn(muted: ["s1"])
        let backendCalls = backend.requests(to: "/v1/members/me/push-pairings").count

        await model.setNotifyShellDone(false)

        #expect(model.notifyShellDone == false)
        #expect(model.problem == nil)
        let file = try #require(pluginHost.pairing(deviceID: Self.deviceID))
        #expect(file.notifyShellDone == false)
        #expect(file.muted == ["s1"])
        #expect(file.includePreview == false)
        #expect(hostWrites.last == "updateMuted \(Self.deviceID.rawValue) shellDone=false")
        #expect(backend.requests(to: "/v1/members/me/push-pairings").count == backendCalls)
    }

    @Test("再打開:回到開")
    func reEnable() async throws {
        let model = await turnedOn()
        await model.setNotifyShellDone(false)

        await model.setNotifyShellDone(true)

        #expect(model.notifyShellDone)
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.notifyShellDone == true)
    }

    @Test("主機寫入失敗:維持原狀並說明")
    func hostFailureKeepsSetting() async throws {
        let model = await turnedOn()
        pluginHost.setUpdateMutedFailure(HostServiceError.connectionLost)

        await model.setNotifyShellDone(false)

        #expect(model.notifyShellDone)
        guard case .shellDoneUpdateFailed? = model.problem else { Issue.record("沒有說明:\(String(describing: model.problem))"); return }
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.notifyShellDone == true)
    }

    @Test("舊版主機服務(沒有 push_shell_done):不支援、不能改,什麼都不送")
    func oldHostServiceCannotChange() async throws {
        pluginHost.setSupportsShellDone(false)
        let model = await turnedOn()

        await model.setNotifyShellDone(false)

        #expect(model.supportsShellDone == false)
        #expect(model.notifyShellDone)
        #expect(hostWrites.isEmpty)
    }

    @Test("改靜音不動「指令完成」:主機配對檔的設定維持")
    func mutingKeepsSetting() async throws {
        let model = await turnedOn()
        await model.setNotifyShellDone(false)

        await model.syncMuted(["s9"])

        let file = try #require(pluginHost.pairing(deviceID: Self.deviceID))
        #expect(file.muted == ["s9"])
        #expect(file.notifyShellDone == false)
    }

    @Test("以主機為準:別處改過(或重裝後)查狀態讀回,開關跟著")
    func statusReadBackWins() async throws {
        let model = await turnedOn()
        let other = pluginHost.installer(deviceID: Self.deviceID)
        try await other.updateMuted([], includePreview: nil, notifyShellDone: false)

        await model.refreshStatus()

        #expect(model.notifyShellDone == false)
    }

    @Test("重新配對時帶出使用者目前的設定:關掉後關閉通知再開,主機配對檔仍是關")
    func repairingCarriesCurrentSetting() async throws {
        let model = await turnedOn()
        await model.setNotifyShellDone(false)
        let hash = try #require(store.keyHash(forHost: "studio"))
        backend.on("DELETE", "/v1/members/me/push-pairings/\(hash)", .empty(204))
        await model.turnOff()

        await model.requestOn()
        await model.confirm()

        #expect(model.state == .on)
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.notifyShellDone == false)
        #expect(model.notifyShellDone == false)
    }

    @Test("主機上殘留舊配對(重裝 app):開啟前讀回主機的設定,重新配對不會悄悄變回開")
    func staleHostPairingSettingIsKept() async throws {
        // 先在主機上留下一份「指令完成」已關閉的配對,本機沒有紀錄。
        var stale = PushPairingFile(endpoint: URL(string: "https://backend.test/v1/push")!, key: .generate())
        stale.notifyShellDone = false
        try await pluginHost.installer(deviceID: Self.deviceID).install(stale)
        backend.on("DELETE", "/v1/members/me/push-pairings/\(stale.key.hash)", .empty(204))
        let model = makeModel()

        await model.requestOn()
        await model.confirm()

        #expect(model.state == .on)
        #expect(pluginHost.pairing(deviceID: Self.deviceID)?.notifyShellDone == false)
    }
}
#endif
