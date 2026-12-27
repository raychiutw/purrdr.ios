import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

final class DialCounter: @unchecked Sendable { var count = 0 }

struct NoNetworkHTTP: HostServiceHTTPSending {
    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
}

struct PairingHTTP: HostServiceHTTPSending {
    let host = PairingHostSide()
    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        guard let response = host.respond(to: url, body: body, deviceToken: "token-new") else { throw HostServiceError.unexpectedResponse }
        return response
    }
    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        try await post(url, bearerToken: bearerToken, body: nil)
    }
}

/// 連線方式頁審查修正(#1269):共用祕密、撤銷範圍、身分釘選、組別種類改變。
@MainActor
@Suite("連線方式頁:審查修正")
struct ConnectionMethodsReviewTests {
    typealias Base = ConnectionMethodsModelTests
    let store = MemoryHostStore()
    let tokens = InMemoryDeviceTokenStore()
    let secrets = EphemeralHostSecretStore()
    let revoked = Base.RevocationLog()
    let executor = ManualRetirementExecutor()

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

    func httpsFlow(existing host: HostConfiguration, target: HostConnectionTarget, identity: HostIdentityFixture? = nil,
        connectionCredentials: ConnectionCredentials? = nil
    ) async -> HostConnectionFlow {
        let provider: (@Sendable (String?) -> HostServiceProtocol.HostIdentity?)? = identity.map { fixture in
            { @Sendable (challenge: String?) -> HostServiceProtocol.HostIdentity? in fixture.identity(challenge: challenge) }
        }
        let service = await InMemoryHostService.serving(
            recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")], hostIdentity: provider)
        let access = HostServiceAccess.ungated(tokens: tokens, pairing: HostServicePairing.untimed(http: PairingHTTP()), deviceName: "iPhone") { _, _ in
            service.connection()
        }
        guard let connectionCredentials else {
            return HostConnectionFlow(
                store: store, existing: host, credentials: HostCredentials(secrets: secrets), hostService: access,
                target: target, makeChannel: ChannelFactory().make, sleep: approvalPollsImmediately)
        }
        let dependencies = HostConnectionDependencies(
            credentialLifecycle: connectionCredentials, hostService: access, sshCredentials: HostCredentials(secrets: secrets),
            makeChannel: ChannelFactory().make, leftoverClearers: HostLeftoverClearers.production)
        return HostConnectionFlow(store: store, existing: host, dependencies: dependencies, target: target, sleep: approvalPollsImmediately)
    }

    func sshDraft() -> HostConnectionDraft {
        HostConnectionDraft(
            name: "Studio",
            connection: .ssh(SSHConnectionDraft(
                settings: .init(
                    endpoint: SSHEndpoint(host: "studio-mac", port: 22, username: "ray"), herdr: HerdrInstallation(),
                    hostKeyPin: HostEditorModelTests.fingerprint))))
    }

    @Test("在已存 OpenSSH(有密碼)的主機加 Tailscale SSH 一組:共用的祕密還在")
    func addingTailscaleEntryKeepsSharedSecret() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection)
        try secrets.setSecret(.password("pw"), for: host.id)
        store.hosts = [host]
        let flow = HostConnectionFlow(
            store: store, existing: host, credentials: HostCredentials(secrets: secrets), hostService: HostServiceAccess.ungated(tokens: tokens),
            target: .add(ConnectionID(UUID())), makeChannel: ChannelFactory(await HostEditorModelTests.healthyHost()).make)
        let tested = sshDraft()
        await flow.test(tested)

        _ = try #require(flow.save(tested))

        #expect(try secrets.secret(for: host.id) == .password("pw"))
    }

    @Test("在已存 OpenSSH(有密碼)的主機加 HTTPS 一組:共用的祕密還在")
    func addingHTTPSEntryKeepsSharedSecret() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection)
        try secrets.setSecret(.password("pw"), for: host.id)
        store.hosts = [host]
        let flow = await httpsFlow(existing: host, target: .add(ConnectionID(UUID())))
        let draft = HostConnectionDraft(name: "Studio", connection: .https(Base.address, pairingCode: "K7QM-2XPA"))
        await flow.test(draft)

        _ = try #require(flow.save(draft))

        #expect(try secrets.secret(for: host.id) == .password("pw"))
    }

    @Test("新增一組跟現有 HTTPS 位址相同的連線:擋下、不存")
    func addingDuplicateHTTPSAddressIsRefused() async throws {
        let host = HostConfiguration(name: "Studio", hostService: Base.address)
        try tokens.setDeviceToken("token", for: host.id)
        store.hosts = [host]
        let flow = await httpsFlow(existing: host, target: .add(ConnectionID(UUID())))
        let draft = HostConnectionDraft(name: "Studio", connection: .https(Base.address, pairingCode: "K7QM-2XPA"))
        await flow.test(draft)

        #expect(flow.save(draft) == nil)
        #expect(store.hosts == [host])
    }

    @Test("編輯那組從 HTTPS 改成 SSH:那組鍵上的舊權杖本機刪掉")
    func editingHTTPSEntryToSSHClearsItsToken() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection).addingConnection(.https(Base.address))
        let httpsID = try host.connections.element(at: 1).id
        try tokens.setDeviceToken("token-https", for: host.id, connection: httpsID)
        store.hosts = [host]
        let flow = HostConnectionFlow(
            store: store, existing: host, credentials: HostCredentials(secrets: secrets), hostService: HostServiceAccess.ungated(tokens: tokens),
            target: .edit(httpsID), makeChannel: ChannelFactory(await HostEditorModelTests.healthyHost()).make)
        let tested = sshDraft()
        await flow.test(tested)

        let saved = try #require(flow.save(tested))

        #expect(try saved.connections.element(at: 1).connection.method == .tailscaleSSH)
        #expect(try tokens.deviceToken(for: host.id, connection: httpsID) == nil)
    }

    @Test("編輯非目前使用的 HTTPS 組並改位址:不拿別組的身分比對(J1),這一組重新記下自己的,別組的不動")
    func editingNonCurrentEntryAddressDoesNotCompareOtherGroupIdentity() async throws {
        let firstGroup = HostIdentityFixture()
        let newIdentity = HostIdentityFixture()
        var host = HostConfiguration(name: "Studio", hostService: Base.address).addingConnection(.https(Base.otherAddress))
        host = try host.settingIdentityPin(firstGroup.fingerprint, for: host.connections.element(at: 0).id)
        let secondID = try host.connections.element(at: 1).id
        let third = HostServiceAddress("studio-3.tail1234.ts.net")!
        store.hosts = [host]
        let draft = HostConnectionDraft(name: "Studio", connection: .https(third, pairingCode: "K7QM-2XPA"))

        let flow = await httpsFlow(existing: host, target: .edit(secondID), identity: newIdentity)
        await flow.test(draft)
        let saved = try #require(flow.save(draft))
        #expect(saved.identityPin(of: secondID) == newIdentity.fingerprint)
        #expect(try saved.identityPin(of: host.connections.element(at: 0).id) == firstGroup.fingerprint)
        #expect(try saved.connections.element(at: 1).connection.hostService == third)
        #expect(saved.currentConnectionID == host.currentConnectionID)
    }

    @Test("非目前使用的中繼組:編輯 sheet 仍列得出「中繼模式」")
    func editingNonCurrentRelayEntryShowsRelay() throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection).addingConnection(Base.relayConnection)
        let editor = try HostEditorModel(
            store: store, editing: host, hostService: HostServiceAccess.ungated(tokens: tokens), connectionTarget: .edit(host.connections.element(at: 1).id),
            makeChannel: ChannelFactory().make)

        #expect(editor.connectionMethod == .relay)
        #expect(editor.selectableMethods.contains(.relay))
    }

    @Test("刪掉最後一組 OpenSSH:共用祕密清掉;還有另一組 OpenSSH 時留著")
    func removingLastOpenSSHClearsSharedSecret() throws {
        let second = HostConfiguration.Connection.openSSH(
            .init(endpoint: SSHEndpoint(host: "studio-2", username: "ray")), authentication: .password)
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection).addingConnection(second)
            .addingConnection(.https(Base.address))
        try secrets.setSecret(.password("pw"), for: host.id)
        let model = makeModel(host)

        _ = try model.removeConnection(host.connections.element(at: 1).id, of: host.id)
        #expect(try secrets.secret(for: host.id) == .password("pw"), "還有一組 OpenSSH,祕密要留著")

        _ = try model.removeConnection(host.connections.element(at: 0).id, of: host.id)
        #expect(try secrets.secret(for: host.id) == nil, "最後一組 OpenSSH 沒了,祕密不該變孤兒")
    }

    @Test("還沒重新確認的主機:刪連線方式與刪主機都只刪本機權杖,不撤銷")
    func needsReconfirmationNeverRevokes() async throws {
        var host = HostConfiguration(name: "Studio", connection: .https(Base.address))
            .addingConnection(Base.sshConnection).addingConnection(.https(Base.otherAddress))
        host = host.settingAllNeedReconfirmation(true)
        try tokens.setDeviceToken("t1", for: host.id, connection: host.connections.element(at: 1).id)
        try tokens.setDeviceToken("t2", for: host.id, connection: host.connections.element(at: 2).id)
        let model = makeModel(host)

        _ = try model.removeConnection(host.connections.element(at: 1).id, of: host.id)
        _ = try await model.delete(host.id)

        #expect(revoked.calls.isEmpty)
        #expect(try tokens.deviceToken(for: host.id, connection: host.connections.element(at: 1).id) == nil)
        #expect(try tokens.deviceToken(for: host.id, connection: host.connections.element(at: 2).id) == nil)
    }

    /// I11:刪除整台主機 = 每一組都清;撤銷的成敗只影響孤兒提示,不影響本機清除。
    @Test("I11:整台刪除(三組,一組失敗、一組逾時):本機每個存放都找不到這台主機的資料,每組各一筆退役結果")
    func hostRemovalClearsEveryLocalCredentialRegardlessOfRevocation() async throws {
        let host = Base().threeConnections()
        let ids = host.connections.map(\.id)
        let appKeys = InMemoryRelayAppKeyStore()
        let hostKey = host.id.uuidString
        for (index, id) in ids.enumerated() { try tokens.setDeviceToken("token-\(index)", for: host.id, connection: id) }
        try appKeys.setAppKey("app-key", for: host.id)
        try secrets.setSecret(.password("pw"), for: host.id)
        store.hosts = [host]
        revoked.result = true
        let consent = InMemoryHostWriteConsentStore()
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(), hostConsent: consent,
            credentials: HostCredentials(secrets: secrets),
            hostService: HostServiceAccess.ungated(tokens: tokens, relayAppKeys: appKeys), credentialAdapters: revoked.adapters(appKeys: appKeys),
            retirementExecutor: executor, makeChannel: ChannelFactory().make)
        model.load()
        consent.grant(HostWriteFeatureID.authorizedKey, host: hostKey)

        _ = try await model.delete(host.id)
        let running = executor.runningIDs
        try #require(running.count == 3, "每一組各一筆退役")
        try executor.succeed(running.element(at: 0))
        try executor.fail(running.element(at: 1))
        try executor.fireDeadline(running.element(at: 2))

        #expect(store.hosts.isEmpty)
        for id in ids { #expect(try tokens.deviceToken(for: host.id, connection: id) == nil) }
        #expect(try tokens.deviceToken(for: host.id, connection: .legacy(for: host.id)) == nil)
        #expect(try appKeys.appKey(for: host.id) == nil)
        #expect(try secrets.secret(for: host.id) == nil)
        #expect(!consent.isGranted(HostWriteFeatureID.authorizedKey, host: hostKey))
        #expect(model.connectionCredentials.orphans.removedHostCount == 2, "失敗與逾時各記一次孤兒,不影響清除")
    }

    @Test("I11 反向:只刪其中一組連線方式:只清那一組的權杖,別組權杖、app 金鑰與祕密都還在")
    func removingOneConnectionLeavesTheOthers() throws {
        let host = Base().threeConnections()
        let ids = host.connections.map(\.id)
        let appKeys = InMemoryRelayAppKeyStore()
        for (index, id) in ids.enumerated() { try tokens.setDeviceToken("token-\(index)", for: host.id, connection: id) }
        try appKeys.setAppKey("app-key", for: host.id)
        try secrets.setSecret(.password("pw"), for: host.id)
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: secrets),
            hostService: HostServiceAccess.ungated(tokens: tokens, relayAppKeys: appKeys), credentialAdapters: revoked.adapters(appKeys: appKeys),
            retirementExecutor: executor, makeChannel: ChannelFactory().make)
        model.load()

        _ = try model.removeConnection(ids.element(at: 1), of: host.id)

        #expect(try tokens.deviceToken(for: host.id, connection: ids.element(at: 1)) == nil)
        #expect(try tokens.deviceToken(for: host.id, connection: ids.element(at: 0)) == "token-0")
        #expect(try tokens.deviceToken(for: host.id, connection: ids.element(at: 2)) == "token-2")
        #expect(try appKeys.appKey(for: host.id) == "app-key", "中繼那組還在,app 金鑰不能被清")
        #expect(try secrets.secret(for: host.id) == .password("pw"))
    }

    @Test("撤銷失敗:標記這台主機可能留有沒人用的裝置")
    func failedRevocationMarksPossibleOrphan() async throws {
        let host = HostConfiguration(name: "Studio", connection: .https(Base.address)).addingConnection(.https(Base.otherAddress))
        try tokens.setDeviceToken("t", for: host.id, connection: host.connections.element(at: 1).id)
        let model = makeModel(host)
        revoked.result = false

        _ = try model.removeConnection(host.connections.element(at: 1).id, of: host.id)
        await executor.runAll()

        #expect(model.possibleOrphanDevices.contains(host.id))
    }

    @Test("關閉自動備援:一併收回備援到中繼的同意")
    func turningFailoverOffResetsRelayConsent() throws {
        let host = Base().threeConnections()
        let model = makeModel(host)
        try model.setAutomaticFailover(true, of: host.id)
        try model.setRelayFailoverConsent(true, of: host.id)
        #expect(try store.hosts.element(at: 0).allowsRelayFailover)

        try model.setAutomaticFailover(false, of: host.id)
        try model.setAutomaticFailover(true, of: host.id)

        #expect(try !store.hosts.element(at: 0).allowsRelayFailover)
    }
}
