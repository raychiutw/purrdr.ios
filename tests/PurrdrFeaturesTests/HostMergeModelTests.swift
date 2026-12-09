import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 同一台主機用兩種連線方式各加一次(#780):認出、詢問、合併後設定與推播不遺失、拒絕後不再問。
@MainActor
@Suite("主機合併(HostsModel)")
struct HostMergeModelTests {
    nonisolated static let sharedHostID = "3f9a1c7e5b2d4a8f9c0e1b2a3d4c5e6f"
    static let claude = AgentID(herdrName: "claude")

    final class Recorder: HostChangeRecorder {
        var saved: [UUID] = []
        var deleted: [UUID] = []
        func hostSaved(_ id: UUID) { saved.append(id) }
        func hostDeleted(_ id: UUID) { deleted.append(id) }
    }

    let ssh = HostConfiguration(
        name: "Studio Mac", connection: .openSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray")), authentication: .password),
        operatingSystem: .macOS, enabledAgents: [HostMergeModelTests.claude])
    let https = HostConfiguration(name: "studio.tail1234.ts.net", hostService: HostServiceAddress("studio.tail1234.ts.net")!)
    let store = MemoryHostStore()
    let secrets = EphemeralHostSecretStore()
    let tokens = InMemoryDeviceTokenStore()
    let pairings = InMemoryPushPairingStore()
    let icons = InMemoryHostIconStore()
    let recorder = Recorder()

    let http = FakeHostServiceHTTP()

    func makeModel(hosts: [HostConfiguration], fileManagement: InMemoryFileManagementSettings = InMemoryFileManagementSettings()) -> HostsModel {
        store.hosts = hosts
        let service = PushService(
            session: MemberSession(
                transport: URLSessionBackendTransport(baseURL: URL(string: "https://backend.test")!), tokenStore: InMemoryTokenStore()),
            platform: QuietPushPlatform(), store: pairings,
            device: PushDeviceIdentity(id: PushDeviceID(rawValue: "0123456789abcdef")!, name: "iPhone", model: .iPhone),
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production,
                pluginSource: "raychiutw/purrdr.host/host-plugin"),
            isSignedIn: { true })
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: icons, credentials: HostCredentials(secrets: secrets),
            hostService: HostServiceAccess(tokens: tokens, pairing: HostServicePairing(http: http)), push: service, fileManagementSettings: fileManagement, makeChannel: ChannelFactory().make)
        model.changeRecorder = recorder
        model.load()
        return model
    }

    @Test("連線回報主機 ID 後存進那台主機")
    func learnedHostServiceIDIsPersisted() throws {
        let model = makeModel(hosts: [ssh])

        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)

        #expect(model.hosts.first?.hostServiceID == Self.sharedHostID)
        #expect(store.hosts.first?.hostServiceID == Self.sharedHostID)
        #expect(model.pendingMerge == nil)
    }

    @Test("第二台主機回報相同的主機 ID、連線方式不同:不自動合併，等使用者確認")
    func sameIDAsksInsteadOfMerging() throws {
        let model = makeModel(hosts: [ssh, https])

        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        #expect(model.hosts.count == 2)
        #expect(model.pendingMerge == PendingHostMerge(keptID: ssh.id, keptName: "Studio Mac", addedID: https.id, addedName: https.name))
    }

    @Test("確認合併:保留既有連線方式、不記備用連線、被併入的主機刪除、同步收到刪除")
    func confirmMergesAndDeletesRetiredHost() async throws {
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        try await model.confirmPendingMerge()

        let kept = try #require(model.hosts.first)
        #expect(model.hosts.count == 1)
        #expect(store.hosts.map(\.id) == [ssh.id])
        #expect(kept.connectionMethod == .openSSH)
        #expect(kept.alternateConnections.isEmpty)
        #expect(kept.enabledAgents == [Self.claude])
        #expect(model.pendingMerge == nil)
        #expect(recorder.deleted == [https.id])
        #expect(recorder.saved.contains(ssh.id))
    }

    @Test("兩台都有裝置權杖時,被併入主機的權杖要撤銷,不在主機上留下沒人用的已配對裝置(B9)")
    func retiredDeviceTokenIsRevokedWhenKeptHostHasItsOwn() async throws {
        try tokens.setDeviceToken("kept-token", for: ssh.id)
        try tokens.setDeviceToken("retired-token", for: https.id)
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        try await model.confirmPendingMerge()

        await pollWhile(interval: .milliseconds(20)) { http.requests.isEmpty }
        #expect(try tokens.deviceToken(for: ssh.id) == "kept-token")
        #expect(http.requests.map(\.bearerToken) == ["retired-token"], "被併入主機的權杖沒有撤銷")
        #expect(http.requests.first?.url.path() == "/v1/revoke")
    }

    @Test("確認合併後祕密、裝置權杖、推播配對與圖示都歸到留下的主機，不遺失")
    func confirmMovesSecretsTokenPushAndIcon() async throws {
        pairings.setKeyHash("hash-https", forHost: https.id.uuidString)
        pairings.setRegisteredToken("apns-token", forKeyHash: "hash-https")
        pairings.setKinds([.blocked], forKeyHash: "hash-https")
        try tokens.setDeviceToken("device-token", for: https.id)
        try secrets.setSecret(.password("hunter2"), for: ssh.id)
        icons.setIcon(.cloud, for: https.id)
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        try await model.confirmPendingMerge()

        #expect(try secrets.secret(for: ssh.id) == .password("hunter2"))
        #expect(try tokens.deviceToken(for: ssh.id) == "device-token")
        #expect(try tokens.deviceToken(for: https.id) == nil)
        #expect(pairings.keyHash(forHost: ssh.id.uuidString) == "hash-https")
        #expect(pairings.keyHash(forHost: https.id.uuidString) == nil)
        #expect(pairings.registeredTokens["hash-https"] == "apns-token")
        #expect(pairings.kinds(forKeyHash: "hash-https") == [.blocked])
        #expect(model.icon(for: ssh.id) == .cloud)
    }

    @Test("檔案管理:留下的主機沒有紀錄時沿用被併入的開關與同意;被併入的紀錄清掉")
    func confirmAdoptsFileManagementSettings() async throws {
        let retiredKey = HostSelection.host(https.id).storedValue
        let keptKey = HostSelection.host(ssh.id).storedValue
        let settings = InMemoryFileManagementSettings(on: [retiredKey], consented: [retiredKey])
        let model = makeModel(hosts: [ssh, https], fileManagement: settings)
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        try await model.confirmPendingMerge()

        #expect(settings.isOn(hostKey: keptKey))
        #expect(settings.hasConsent(hostKey: keptKey))
        #expect(!settings.isOn(hostKey: retiredKey))
        #expect(!settings.hasConsent(hostKey: retiredKey))
    }

    @Test("檔案管理:留下的主機自己有紀錄就不被蓋掉")
    func confirmKeepsOwnFileManagementSettings() async throws {
        let retiredKey = HostSelection.host(https.id).storedValue
        let keptKey = HostSelection.host(ssh.id).storedValue
        let settings = InMemoryFileManagementSettings(on: [retiredKey], consented: [keptKey, retiredKey])
        let model = makeModel(hosts: [ssh, https], fileManagement: settings)
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        try await model.confirmPendingMerge()

        #expect(settings.hasConsent(hostKey: keptKey))
        #expect(!settings.isOn(hostKey: keptKey))
        #expect(!settings.hasConsent(hostKey: retiredKey))
    }

    @Test("留下的主機自己的推播配對與設定不被蓋掉")
    func confirmKeepsExistingPairingAndSecret() async throws {
        pairings.setKeyHash("hash-ssh", forHost: ssh.id.uuidString)
        try secrets.setSecret(.password("mine"), for: ssh.id)
        try tokens.setDeviceToken("device-token", for: https.id)
        pairings.setKeyHash("hash-https", forHost: https.id.uuidString)
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        try await model.confirmPendingMerge()

        #expect(pairings.keyHash(forHost: ssh.id.uuidString) == "hash-ssh")
        #expect(try secrets.secret(for: ssh.id) == .password("mine"))
    }

    @Test("選擇不合併:兩台都留著、之後不再詢問")
    func declineKeepsBothAndStopsAsking() throws {
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        try model.declinePendingMerge()

        #expect(model.pendingMerge == nil)
        #expect(model.hosts.count == 2)
        #expect(store.hosts.first { $0.id == https.id }?.keepSeparate == true)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)
        #expect(model.pendingMerge == nil)
    }

    private struct IdentifiedConnection: ForwardingHostConnection {
        let base: any HostConnection = FakeHostConnection()
        func hostServiceID() async throws -> String? { HostMergeModelTests.sharedHostID }
    }

    @Test("存好新主機就自己讀主機 ID 並詢問合併，不靠哪個畫面出現")
    func savingAHostAsksToMergeWithoutAnyScreen() async throws {
        var known = ssh
        known.hostServiceID = Self.sharedHostID
        store.hosts = [known]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(),
            hostService: HostServiceAccess(
                tokens: InMemoryDeviceTokenStore(tokens: [https.id: "token"]), makeConnection: { _, _ in IdentifiedConnection() }),
            makeChannel: ChannelFactory().make)
        model.migratesAgentSettingsOnLoad = false
        model.load()

        try store.save(https)
        model.didSave(https)

        try await waitUntil { await model.pendingMerge != nil }
        #expect(model.pendingMerge?.keptID == known.id)
        #expect(model.pendingMerge?.addedID == https.id)
    }
}
