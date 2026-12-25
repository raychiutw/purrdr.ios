import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 連線方式頁的 model 規則(#1269):排序、目前使用、自動備援開關與同意、刪除與權杖撤銷、新增與改位址的權杖處理。
@MainActor
@Suite("連線方式頁(HostsModel)")
struct ConnectionMethodsModelTests {
    nonisolated static let sshConnection = HostConfiguration.Connection.openSSH(
        .init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray")), authentication: .password)
    nonisolated static let address = HostServiceAddress("studio.tail1234.ts.net")!
    nonisolated static let otherAddress = HostServiceAddress("studio-2.tail1234.ts.net")!
    nonisolated static let relayConnection = HostConfiguration.Connection.relay(
        RelayAddress(keyHash: String(repeating: "a", count: 64), hostPublicKey: String(repeating: "b", count: 64))!)

    let store = MemoryHostStore()
    let tokens = InMemoryDeviceTokenStore()
    let secrets = EphemeralHostSecretStore()
    let revoked = RevocationLog()
    let executor = ManualRetirementExecutor()

    @MainActor
    final class RevocationLog {
        var calls: [(connection: HostConfiguration.Connection, token: String)] = []
        /// 撤銷的結果(nil = 沒有結果可看)。
        var result: Bool?
    }

    func makeModel(_ host: HostConfiguration) -> HostsModel {
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: secrets),
            hostService: HostServiceAccess.ungated(tokens: tokens), credentialAdapters: revoked.adapters(), retirementExecutor: executor,
            makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    /// SSH(舊式識別)加 HTTPS 加中繼三組;目前使用是第一組。
    func threeConnections() -> HostConfiguration {
        HostConfiguration(name: "Studio", connection: Self.sshConnection)
            .addingConnection(.https(Self.address)).addingConnection(Self.relayConnection)
    }

    @Test("連線方式列:順序、目前使用與位址")
    func rows() throws {
        let host = threeConnections()
        let model = makeModel(host)

        let rows = model.connectionRows(of: host.id)

        #expect(rows.map(\.method) == [.openSSH, .https, .relay])
        #expect(rows.map(\.isCurrent) == [true, false, false])
        #expect(try rows.element(at: 1).detail.contains("studio.tail1234.ts.net"))
    }

    @Test("拖拉排序:新的順序存下來,目前使用不變")
    func reorderPersists() throws {
        let host = threeConnections()
        let model = makeModel(host)
        let ids = host.connections.map(\.id)

        try model.reorderConnections(of: host.id, to: [ids.element(at: 2), ids.element(at: 0), ids.element(at: 1)])

        #expect(try store.hosts.element(at: 0).connections.map(\.id) == [ids.element(at: 2), ids.element(at: 0), ids.element(at: 1)])
        #expect(try store.hosts.element(at: 0).currentConnectionID == ids.element(at: 0))
        #expect(model.connectionRows(of: host.id).map(\.method) == [.relay, .openSSH, .https])
    }

    @Test("不是現有識別的排列:不動")
    func reorderRejectsForeignIDs() throws {
        let host = threeConnections()
        let model = makeModel(host)
        let ids = host.connections.map(\.id)

        try model.reorderConnections(of: host.id, to: [ids.element(at: 0), ids.element(at: 1)])

        #expect(try store.hosts.element(at: 0).connections.map(\.id) == ids)
    }

    @Test("指定目前使用:存下來;其他組設定保留;重複選同一組不動")
    func selectCurrent() throws {
        let host = threeConnections()
        let model = makeModel(host)
        let https = try host.connections.element(at: 1).id

        try model.selectConnection(https, of: host.id)

        #expect(try store.hosts.element(at: 0).currentConnectionID == https)
        #expect(try store.hosts.element(at: 0).connections == host.connections)
        #expect(model.connectionRows(of: host.id).map(\.isCurrent) == [false, true, false])
    }

    @Test("改用這組連線:目前使用那組不提供;改用後換成它(#1498)")
    func useConnectionOffer() throws {
        let host = threeConnections()
        let model = makeModel(host)
        let ids = host.connections.map(\.id)
        #expect(try !model.canUseConnection(ids.element(at: 0), of: host.id))
        #expect(try model.canUseConnection(ids.element(at: 1), of: host.id))
        try model.selectConnection(ids.element(at: 1), of: host.id)
        #expect(try !model.canUseConnection(ids.element(at: 1), of: host.id))
        #expect(try model.canUseConnection(ids.element(at: 0), of: host.id))
        #expect(!model.canUseConnection(ConnectionID(UUID()), of: host.id))
    }

    @Test("改用這組連線:成功回 true 並換成那組(畫面據此退回連線方式頁);目前使用或不存在回 false(#1498)")
    func useConnectionReportsSwitch() throws {
        let host = threeConnections()
        let model = makeModel(host)
        let ids = host.connections.map(\.id)
        #expect(try model.useConnection(ids.element(at: 0), of: host.id) == false)
        #expect(try model.useConnection(ids.element(at: 2), of: host.id) == true)
        #expect(model.connectionRows(of: host.id).map(\.isCurrent) == [false, false, true])
        #expect(try model.useConnection(ids.element(at: 2), of: host.id) == false)
    }

    @Test("儲存編輯非目前使用那組:目前使用不變(#1498)")
    func savingEditOfOtherConnectionKeepsCurrent() throws {
        let host = threeConnections()
        let model = makeModel(host)
        let ids = host.connections.map(\.id)
        let edited = try host.replacingConnection(ids.element(at: 1), with: .https(Self.otherAddress))
        try store.save(edited)  // 編輯器先存檔,再通知 model
        model.didSave(edited, selectingHost: false)
        #expect(try store.hosts.element(at: 0).currentConnectionID == ids.element(at: 0))
        #expect(model.connectionRows(of: host.id).map(\.isCurrent) == [true, false, false])
    }

    @Test("指定目前使用:合併列表立刻換成新連線的成員,不留著舊連線")
    func selectCurrentRebuildsMergedListSource() throws {
        let host = HostConfiguration(name: "Studio", connection: Self.relayConnection).addingConnection(Self.sshConnection)
        let model = makeModel(host)
        model.select(.host(host.id))
        let before = try #require(model.agentList.list(for: .host(host.id)))

        try model.selectConnection(host.connections.element(at: 1).id, of: host.id)

        let after = try #require(model.agentList.list(for: .host(host.id)))
        #expect(after !== before)
    }

    @Test("自動備援:只有 2 組以上才開得起來,預設關;存下來")
    func failoverNeedsTwoConnections() throws {
        let single = HostConfiguration(name: "Studio", connection: Self.sshConnection)
        let model = makeModel(single)
        try model.setAutomaticFailover(true, of: single.id)
        #expect(try !store.hosts.element(at: 0).automaticFailover)

        let host = threeConnections()
        let multi = makeModel(host)
        #expect(try !store.hosts.element(at: 0).automaticFailover)
        try multi.setAutomaticFailover(true, of: host.id)
        #expect(try store.hosts.element(at: 0).automaticFailover)
        try multi.setAutomaticFailover(false, of: host.id)
        #expect(try !store.hosts.element(at: 0).automaticFailover)
    }

    @Test("備援到中繼的同意:要有中繼那一組才能同意;刪掉中繼後同意清除")
    func relayConsentRequiresRelayEntry() throws {
        let noRelay = HostConfiguration(name: "Studio", connection: Self.sshConnection).addingConnection(.https(Self.address))
        let model = makeModel(noRelay)
        try model.setRelayFailoverConsent(true, of: noRelay.id)
        #expect(try !store.hosts.element(at: 0).allowsRelayFailover)

        let host = threeConnections()
        let multi = makeModel(host)
        try multi.setAutomaticFailover(true, of: host.id)
        try multi.setRelayFailoverConsent(true, of: host.id)
        #expect(try store.hosts.element(at: 0).allowsRelayFailover)
        let relayID = try host.connections.element(at: 2).id
        try multi.removeConnection(relayID, of: host.id)
        #expect(try !store.hosts.element(at: 0).allowsRelayFailover)
    }

    @Test("刪一組:設定與權杖清掉,並請主機撤銷那一組的權杖;其他組的權杖不動")
    func removeRevokesThatEntryOnly() throws {
        let host = threeConnections()
        let https = try host.connections.element(at: 1).id
        try tokens.setDeviceToken("token-ssh", for: host.id, connection: host.connections.element(at: 0).id)
        try tokens.setDeviceToken("token-https", for: host.id, connection: https)
        let model = makeModel(host)

        let removed = try model.removeConnection(https, of: host.id)

        #expect(removed)
        #expect(try store.hosts.element(at: 0).connections.map(\.connection.method) == [.openSSH, .relay])
        #expect(try tokens.deviceToken(for: host.id, connection: https) == nil)
        #expect(try tokens.deviceToken(for: host.id, connection: host.connections.element(at: 0).id) == "token-ssh")
        #expect(revoked.calls.map(\.token) == ["token-https"])
        #expect(revoked.calls.first?.connection == .https(Self.address))
    }

    @Test("刪掉非目前使用的 SSH 組與中繼組:也請主機撤銷(不是只刪本機)")
    func removeRevokesSSHAndRelayEntries() throws {
        let host = HostConfiguration(name: "Studio", connection: .https(Self.address))
            .addingConnection(Self.sshConnection).addingConnection(Self.relayConnection)
        let sshID = try host.connections.element(at: 1).id
        let relayID = try host.connections.element(at: 2).id
        try tokens.setDeviceToken("token-bridge", for: host.id, connection: sshID)
        try tokens.setDeviceToken("token-relay", for: host.id, connection: relayID)
        let model = makeModel(host)

        try model.removeConnection(sshID, of: host.id)
        try model.removeConnection(relayID, of: host.id)

        #expect(revoked.calls.map(\.token) == ["token-bridge", "token-relay"])
        #expect(try revoked.calls.element(at: 0).connection == Self.sshConnection)
        #expect(try revoked.calls.element(at: 1).connection == Self.relayConnection)
        #expect(try tokens.deviceToken(for: host.id, connection: sshID) == nil)
    }

    @Test("刪除整台主機:非目前使用的 HTTPS、SSH 橋接與中繼組的權杖都請主機撤銷")
    func deletingHostRevokesEveryNonCurrentEntry() async throws {
        let host = HostConfiguration(name: "Studio", connection: .https(Self.address))
            .addingConnection(Self.sshConnection).addingConnection(Self.relayConnection)
        try tokens.setDeviceToken("token-bridge", for: host.id, connection: host.connections.element(at: 1).id)
        try tokens.setDeviceToken("token-relay", for: host.id, connection: host.connections.element(at: 2).id)
        let model = makeModel(host)

        _ = try await model.delete(host.id)

        #expect(revoked.calls.map(\.token) == ["token-bridge", "token-relay"])
        #expect(try tokens.deviceToken(for: host.id, connection: host.connections.element(at: 1).id) == nil)
    }

    @Test("沒有權杖的那組(例如純 SSH 登入)刪除時不撤銷任何東西")
    func removeWithoutTokenRevokesNothing() throws {
        let host = threeConnections()
        let model = makeModel(host)

        try model.removeConnection(host.connections.element(at: 1).id, of: host.id)

        #expect(revoked.calls.isEmpty)
    }

    @Test("最後一組不能刪")
    func cannotRemoveLast() throws {
        let host = HostConfiguration(name: "Studio", connection: Self.sshConnection)
        let model = makeModel(host)

        #expect(try !model.removeConnection(host.currentConnectionID, of: host.id))
        #expect(try store.hosts.element(at: 0).connections.count == 1)
    }

    @Test("編輯頁的刪除連線:有兩組以上才可刪,刪到只剩一組就不再顯示")
    func canRemoveOnlyWhenMoreThanOneLeft() throws {
        let host = threeConnections()
        let model = makeModel(host)
        let ids = host.connections.map(\.id)

        #expect(try model.canRemoveConnection(ids.element(at: 1), of: host.id))
        #expect(!model.canRemoveConnection(ConnectionID(UUID()), of: host.id))
        try model.removeConnection(ids.element(at: 1), of: host.id)
        try model.removeConnection(ids.element(at: 2), of: host.id)
        #expect(try !model.canRemoveConnection(ids.element(at: 0), of: host.id))
    }

    @Test("刪這一組會發生什麼(#1628):最後一組連主機一起移除,兩組以上只刪那一組", arguments: [
        ConnectionMethodsModelTests.sshConnection,
        .tailscaleSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray"))),
        .https(ConnectionMethodsModelTests.address),
        ConnectionMethodsModelTests.relayConnection,
    ])
    func removalOutcome(connection: HostConfiguration.Connection) async throws {
        let single = HostConfiguration(name: "Studio", connection: connection)
        let model = makeModel(single)
        #expect(
            model.connectionRemoval(of: single.currentConnectionID, on: single.id)
                == .wholeHost(HostDeletionRequest(id: single.id, name: "Studio")))
        #expect(model.connectionRemoval(of: ConnectionID(UUID()), on: single.id) == nil)
        #expect(model.connectionRemoval(of: single.currentConnectionID, on: UUID()) == nil)
        #expect(store.hosts == [single], "只問會發生什麼,什麼都不能動")

        let double = single.addingConnection(.https(Self.otherAddress))
        let other = makeModel(double)
        #expect(double.connections.allSatisfy { other.connectionRemoval(of: $0.id, on: double.id) == .connectionOnly })
    }

    @Test("確認移除最後一組:主機從名冊消失")
    func removingLastRemovesTheHost() async throws {
        let host = HostConfiguration(name: "Studio", connection: Self.sshConnection)
        let model = makeModel(host)
        guard case .wholeHost(let request)? = model.connectionRemoval(of: host.currentConnectionID, on: host.id) else {
            Issue.record("最後一組沒有要求移除主機")
            return
        }
        _ = try await model.delete(request.id, removingHostService: false)
        #expect(store.hosts.isEmpty)
        #expect(model.hosts.isEmpty)
    }

    @Test("刪掉目前使用那組:改用第一組;剩 1 組時自動備援關閉")
    func removingCurrentFallsBackAndTurnsFailoverOff() throws {
        let host = HostConfiguration(name: "Studio", connection: Self.sshConnection).addingConnection(.https(Self.address))
        let model = makeModel(host)
        try model.setAutomaticFailover(true, of: host.id)
        try model.selectConnection(host.connections.element(at: 1).id, of: host.id)

        try model.removeConnection(host.connections.element(at: 1).id, of: host.id)

        #expect(try store.hosts.element(at: 0).currentConnectionID == host.connections.element(at: 0).id)
        #expect(try !store.hosts.element(at: 0).automaticFailover)
    }

    @Test("刪掉中繼那組:這支裝置在這台主機的 app 金鑰經退役一併清掉;還有別組中繼時留著")
    func removingRelayEntryClearsTheAppKey() throws {
        let appKeys = InMemoryRelayAppKeyStore()
        let host = threeConnections()
        let relayID = try host.connections.element(at: 2).id
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: secrets),
            hostService: HostServiceAccess.ungated(tokens: tokens, relayAppKeys: appKeys), credentialAdapters: revoked.adapters(),
            retirementExecutor: executor, makeChannel: ChannelFactory().make)
        model.load()
        try appKeys.setAppKey("app-key", for: host.id)

        try model.removeConnection(relayID, of: host.id)

        #expect(try appKeys.appKey(for: host.id) == nil)
    }

    @Test("刪掉舊式那組:舊式權杖鍵清空(舊版 app 讀不到別組的權杖)")
    func removingLegacyEntryClearsLegacyTokenSlot() throws {
        let host = HostConfiguration(name: "Studio", connection: .https(Self.address)).addingConnection(.https(Self.otherAddress))
        try tokens.setDeviceToken("token-legacy", for: host.id)
        let model = makeModel(host)

        try model.removeConnection(.legacy(for: host.id), of: host.id)

        #expect(try tokens.deviceToken(for: host.id) == nil)
        #expect(revoked.calls.map(\.token) == ["token-legacy"])
    }

    // MARK: - 編輯與新增

    @Test("改位址:一定要重新配對,舊權杖不能送到新位址")
    func changingAddressRequiresPairing() async throws {
        let host = HostConfiguration(name: "Studio", hostService: Self.address)
        try tokens.setDeviceToken("token-old", for: host.id)
        let editor = HostEditorModel(
            store: store, editing: host, hostService: HostServiceAccess.ungated(tokens: tokens), makeChannel: ChannelFactory().make)
        #expect(!editor.needsPairingCode)

        editor.address = "studio-2.tail1234.ts.net"

        #expect(editor.needsPairingCode)
        #expect(!editor.canTest, "沒填配對碼不能測試,更不會拿舊權杖去連新位址")
    }

    @Test("位址沒變、只改名稱:仍沿用存著的權杖,不用配對碼")
    func sameAddressKeepsToken() throws {
        let host = HostConfiguration(name: "Studio", hostService: Self.address)
        try tokens.setDeviceToken("token-old", for: host.id)
        let editor = HostEditorModel(
            store: store, editing: host, hostService: HostServiceAccess.ungated(tokens: tokens), makeChannel: ChannelFactory().make)

        editor.name = "Studio Mac"

        #expect(!editor.needsPairingCode)
    }

    @Test("流程層也擋:沒有配對碼、位址和已存的不同,不用存著的權杖測試(沒有任何連線嘗試)")
    func flowRefusesStoredTokenAtNewAddress() async throws {
        let host = HostConfiguration(name: "Studio", hostService: Self.address)
        try tokens.setDeviceToken("token-old", for: host.id)
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let dialed = DialCounter()
        let access = HostServiceAccess.ungated(tokens: tokens, pairing: HostServicePairing.untimed(http: NoNetworkHTTP()), deviceName: "iPhone") { _, _ in
            dialed.count += 1
            return service.connection()
        }
        let flow = HostConnectionFlow(
            store: store, existing: host, credentials: HostCredentials(), hostService: access, makeChannel: ChannelFactory().make)

        await flow.test(HostConnectionDraft(name: "Studio", connection: .https(Self.otherAddress, pairingCode: nil)))

        guard case .failed = flow.phase else { Issue.record("不該用舊權杖連新位址:\(flow.phase)"); return }
        #expect(dialed.count == 0, "改了位址卻拿舊權杖去連線")
    }

    @Test("新增一組連線方式:附在最後、不改目前使用與其他組;權杖存在新組自己的鍵")
    func addingEntryKeepsOthers() async throws {
        let host = HostConfiguration(name: "Studio", hostService: Self.address)
        try tokens.setDeviceToken("token-https", for: host.id)
        store.hosts = [host]
        let newID = ConnectionID(UUID())
        let factory = ChannelFactory(await HostEditorModelTests.healthyHost())
        let flow = HostConnectionFlow(
            store: store, existing: host, credentials: HostCredentials(), hostService: HostServiceAccess.ungated(tokens: tokens),
            target: .add(newID), makeChannel: factory.make)
        let endpoint = SSHEndpoint(host: "studio-mac", port: 22, username: "ray")
        let tested = HostConnectionDraft(
            name: "Studio",
            connection: .ssh(SSHConnectionDraft(
                settings: .init(endpoint: endpoint, herdr: HerdrInstallation(), hostKeyPin: HostEditorModelTests.fingerprint))))
        await flow.test(tested)
        let saved = try #require(flow.save(tested))

        #expect(saved.id == host.id)
        #expect(saved.connections.count == 2)
        #expect(try saved.connections.element(at: 0) == host.connections.element(at: 0))
        #expect(try saved.connections.element(at: 1).id == newID)
        #expect(try saved.connections.element(at: 1).connection.method == .tailscaleSSH)
        #expect(saved.currentConnectionID == host.currentConnectionID)
        #expect(store.hosts == [saved])
        #expect(try tokens.deviceToken(for: host.id) == "token-https")
    }

    @Test("編輯多組中的一組:只換那一組,其他組、順序與目前使用不變")
    func editingOneEntryKeepsOthers() async throws {
        let host = HostConfiguration(name: "Studio", connection: Self.sshConnection).addingConnection(.https(Self.address))
        let httpsID = try host.connections.element(at: 1).id
        store.hosts = [host]
        let editor = HostEditorModel(
            store: store, editing: host, hostService: HostServiceAccess.ungated(tokens: tokens), connectionTarget: .edit(httpsID),
            makeChannel: ChannelFactory().make)

        #expect(editor.connectionMethod == .https)
        #expect(editor.address == "studio.tail1234.ts.net")
        #expect(!editor.selectableMethods.contains(.relay))
    }
}
