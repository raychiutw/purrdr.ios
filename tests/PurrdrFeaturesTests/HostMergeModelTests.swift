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
            hostService: HostServiceAccess.ungated(tokens: tokens, pairing: HostServicePairing(http: http)), push: service, fileManagementSettings: fileManagement, makeChannel: ChannelFactory().make)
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
        #expect(
            model.pendingMerge
                == PendingHostMerge(
                    keptID: ssh.id, keptName: "Studio Mac", addedID: https.id, addedName: https.name, identity: .unverifiable))
    }

    @Test("確認加為連線方式:目前使用不變、被加的成為第二組、單獨的那筆主機刪除、同步收到刪除")
    func confirmMergesAndDeletesRetiredHost() async throws {
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        try await model.confirmPendingMerge()

        let kept = try #require(model.hosts.first)
        #expect(model.hosts.count == 1)
        #expect(store.hosts.map(\.id) == [ssh.id])
        #expect(kept.connectionMethod == .openSSH)
        #expect(kept.connections.map(\.connection.method) == [.openSSH, .https])
        #expect(kept.alternateConnections.isEmpty)
        #expect(kept.enabledAgents == [Self.claude])
        #expect(model.pendingMerge == nil)
        #expect(recorder.deleted == [https.id])
        #expect(recorder.saved.contains(ssh.id))
    }

    @Test("兩台都有裝置權杖時兩把都保留、不撤銷(ADR-0034):各自存在自己那組連線的鍵下")
    func bothTokensKeptAndNothingRevoked() async throws {
        try tokens.setDeviceToken("kept-token", for: ssh.id)
        try tokens.setDeviceToken("retired-token", for: https.id)
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)

        // 合併全程 await、`cleansUpHost: false` 不開背景撤銷任務,所以回來時就能斷言沒有任何請求。
        try await model.confirmPendingMerge()

        let kept = try #require(model.hosts.first)
        let httpsConnection = try #require(kept.connections.first { $0.connection.method == .https })
        #expect(try tokens.deviceToken(for: kept) == "kept-token")
        #expect(try tokens.deviceToken(for: ssh.id, connection: httpsConnection.id) == "retired-token")
        #expect(try tokens.deviceToken(for: https.id) == nil, "舊鍵要在搬到新鍵後才刪")
        #expect(http.requests.isEmpty, "不可撤銷任何權杖")
        #expect(model.possibleOrphanDevices.isEmpty)
    }

    @Test("權杖搬不過去(寫入失敗)就不刪舊鍵、被加的主機保留,可重試")
    func tokenMoveFailureLosesNothing() async throws {
        let flaky = FlakyHostTokenStore()
        try flaky.inner.setDeviceToken("retired-token", for: https.id)
        store.hosts = [ssh, https]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), credentials: HostCredentials(secrets: secrets),
            hostService: HostServiceAccess.ungated(tokens: flaky, pairing: HostServicePairing(http: http)), makeChannel: ChannelFactory().make)
        model.load()
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)
        flaky.failSet = true

        await #expect(throws: (any Error).self) { try await model.confirmPendingMerge() }

        #expect(try flaky.inner.deviceToken(for: https.id) == "retired-token")
        #expect(model.hosts.count == 2, "搬不過去時兩筆主機都留著")
        #expect(Set(store.hosts.map(\.id)) == Set([ssh.id, https.id]))
    }

    private func flakyModel(_ flaky: FlakyHostTokenStore, hosts: [HostConfiguration]) throws -> HostsModel {
        store.hosts = hosts
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), credentials: HostCredentials(secrets: secrets),
            hostService: HostServiceAccess.ungated(tokens: flaky, pairing: HostServicePairing(http: http)), makeChannel: ChannelFactory().make)
        model.load()
        try model.learnHostServiceID(Self.sharedHostID, for: hosts[0].id)
        try model.learnHostServiceID(Self.sharedHostID, for: hosts[1].id)
        return model
    }

    @Test("複製權杖失敗:提問回來、顯示白話原因,再試一次成功(可重試)")
    func failedConfirmCanBeRetried() async throws {
        let flaky = FlakyHostTokenStore()
        try flaky.inner.setDeviceToken("retired-token", for: https.id)
        let model = try flakyModel(flaky, hosts: [ssh, https])
        flaky.failSet = true

        await #expect(throws: (any Error).self) { try await model.confirmPendingMerge() }
        #expect(model.pendingMerge?.addedID == https.id, "失敗後提問要回來")
        #expect(model.mergeError != nil)

        flaky.failSet = false
        try await model.confirmPendingMerge()
        #expect(model.hosts.map(\.id) == [ssh.id])
        #expect(model.mergeError == nil)
        let httpsConnection = try #require(model.hosts.first?.connections.first { $0.connection.method == .https })
        #expect(try flaky.inner.deviceToken(for: ssh.id, connection: httpsConnection.id) == "retired-token")
    }

    @Test("被加那台有兩組連線、第二組複製失敗:已複製的第一組新鍵要清掉,不留孤兒")
    func partialCopyIsRolledBack() async throws {
        let flaky = FlakyHostTokenStore()
        let twoGroups = https.addingConnection(
            .tailscaleSSH(.init(endpoint: SSHEndpoint(host: "studio-ts", username: "ray"))))
        try flaky.inner.setDeviceToken("a", for: twoGroups.id, connection: twoGroups.connections[0].id)
        try flaky.inner.setDeviceToken("b", for: twoGroups.id, connection: twoGroups.connections[1].id)
        let model = try flakyModel(flaky, hosts: [ssh, twoGroups])
        flaky.failSetsAfter = 1

        await #expect(throws: (any Error).self) { try await model.confirmPendingMerge() }

        #expect(flaky.inner.storedConnections(for: ssh.id).isEmpty, "已複製到留下主機的新鍵必須清掉")
        #expect(try flaky.inner.deviceToken(for: twoGroups.id, connection: twoGroups.connections[0].id) == "a")
        #expect(try flaky.inner.deviceToken(for: twoGroups.id, connection: twoGroups.connections[1].id) == "b")
        #expect(model.hosts.count == 2)
    }

    @Test("權杖複製成功後存檔失敗:新鍵清掉、兩筆主機不變,錯誤排除後可重試")
    func saveFailureAfterCopyRollsBack() async throws {
        try tokens.setDeviceToken("retired-token", for: https.id)
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)
        struct Boom: Error {}
        store.saveError = Boom()

        await #expect(throws: Boom.self) { try await model.confirmPendingMerge() }
        #expect(tokens.storedConnections(for: ssh.id).isEmpty)
        #expect(try tokens.deviceToken(for: https.id) == "retired-token")
        #expect(model.pendingMerge != nil)

        store.saveError = nil
        try await model.confirmPendingMerge()
        #expect(model.hosts.map(\.id) == [ssh.id])
    }

    @Test("刪除被加那筆主機失敗(store.delete):它的權杖還在,重試後完成")
    func removeFailureKeepsTokensAndRetries() async throws {
        try tokens.setDeviceToken("retired-token", for: https.id)
        let model = makeModel(hosts: [ssh, https])
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)
        struct Boom: Error {}
        store.deleteError = Boom()

        await #expect(throws: Boom.self) { try await model.confirmPendingMerge() }
        #expect(try tokens.deviceToken(for: https.id) == "retired-token", "主機還在,權杖不能先不見")

        store.deleteError = nil
        try await model.confirmPendingMerge()
        #expect(model.hosts.map(\.id) == [ssh.id])
        #expect(try tokens.deviceToken(for: https.id) == nil)
    }

    @Test("兩邊身分釘選不同:擋下、不加為連線方式,並白話警告;被加的主機保留成獨立主機")
    func identityMismatchBlocks() throws {
        var pinnedSSH = ssh
        pinnedSSH.hostIdentityPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        var pinnedHTTPS = https
        pinnedHTTPS.hostIdentityPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
        let model = makeModel(hosts: [pinnedSSH, pinnedHTTPS])

        try model.learnHostServiceID(Self.sharedHostID, for: pinnedSSH.id)
        try model.learnHostServiceID(Self.sharedHostID, for: pinnedHTTPS.id)

        #expect(model.pendingMerge == nil)
        #expect(model.blockedMerge == BlockedHostMerge(keptName: "Studio Mac", addedName: https.name))
        #expect(model.hosts.count == 2)
        model.dismissBlockedMerge()
        #expect(model.blockedMerge == nil)
    }

    @Test("兩邊身分釘選相同:通過,不需要額外確認")
    func identityMatchAsksNormally() throws {
        let pin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        var pinnedSSH = ssh
        pinnedSSH.hostIdentityPin = pin
        var pinnedHTTPS = https
        pinnedHTTPS.hostIdentityPin = pin
        let model = makeModel(hosts: [pinnedSSH, pinnedHTTPS])

        try model.learnHostServiceID(Self.sharedHostID, for: pinnedSSH.id)
        try model.learnHostServiceID(Self.sharedHostID, for: pinnedHTTPS.id)

        #expect(model.pendingMerge?.identity == .matched)
        #expect(model.blockedMerge == nil)
    }

    @Test("確認加為連線方式後祕密、裝置權杖、推播配對與圖示都歸到留下的主機，不遺失")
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
        let httpsConnection = try #require(model.hosts.first?.connections.first { $0.connection.method == .https })
        #expect(try tokens.deviceToken(for: ssh.id, connection: httpsConnection.id) == "device-token")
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
            hostService: HostServiceAccess.ungated(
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

/// 可注入寫入失敗的權杖庫,給遷移失敗的測試。
final class FlakyHostTokenStore: DeviceTokenStore, @unchecked Sendable {
    struct Failure: Error {}
    let inner = InMemoryDeviceTokenStore()
    var failSet = false
    /// 有值時:再成功這麼多次寫入後,之後的寫入一律失敗。
    var failSetsAfter: Int?

    func deviceToken(for host: UUID, connection: ConnectionID) throws -> String? {
        try inner.deviceToken(for: host, connection: connection)
    }

    func setDeviceToken(_ token: String?, for host: UUID, connection: ConnectionID) throws {
        if token != nil, failSet { throw Failure() }
        if token != nil, let remaining = failSetsAfter {
            if remaining <= 0 { throw Failure() }
            failSetsAfter = remaining - 1
        }
        try inner.setDeviceToken(token, for: host, connection: connection)
    }
}
