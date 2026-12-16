import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// mutation 驗證(PR #1385)找出原本沒人守的規則:寫入後讀回確認、真 adapter 的「沿用」表、刪主機的去重、備援使用中的組要重建。
@MainActor
@Suite("連線方式憑證生命週期:補強(mutation 找出的缺口)")
struct ConnectionCredentialsGapTests {
    /// 寫入被吞掉(讀回的值與寫入的不同):模擬 Keychain 沒真的寫進去。
    final class DroppingTokenStore: DeviceTokenStore, @unchecked Sendable {
        func deviceToken(for host: UUID, connection: ConnectionID) throws -> String? { "stale" }
        func setDeviceToken(_ token: String?, for host: UUID, connection: ConnectionID) throws {}
    }

    final class DroppingAppKeyStore: RelayAppKeyStore, @unchecked Sendable {
        func appKey(for host: UUID) throws -> String? { "stale" }
        func setAppKey(_ key: String?, for host: UUID) throws {}
    }

    static let relayA = RelayAddress(
        keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32), relayURL: "https://r.workers.dev")!
    static let httpsA = HostServiceAddress("a.tail1234.ts.net")!

    @Test("權杖寫入後讀回不一樣:install 丟錯、不呼叫 commit、不撤銷")
    func installFailsWhenTheTokenReadBackDiffers() async {
        let slot = ConnectionSlot(host: UUID(), connection: ConnectionID(UUID()))
        let adapter = InMemoryCredentialAdapter()
        let credentials = ConnectionCredentials(
            store: DroppingTokenStore(), adapters: CredentialAdapterRegistry { _ in adapter }, slotsOfHost: { _ in [] })
        var committed = false

        #expect(throws: CredentialInstallError.self) {
            try credentials.install(IssuedCredential(deviceToken: "new"), at: slot, via: .https(Self.httpsA)) { committed = true }
        }

        #expect(!committed)
        #expect(adapter.revocations.isEmpty)
    }

    @Test("中繼 app 金鑰寫入後讀回不一樣:stageAttachments 丟 readBackMismatch")
    func relayStageFailsWhenTheAppKeyReadBackDiffers() {
        let adapter = RelayCredentialAdapter(appKeys: DroppingAppKeyStore()) { _ in .unavailable(.noRevocationPath) }
        let slot = ConnectionSlot(host: UUID(), connection: ConnectionID(UUID()))

        #expect(throws: CredentialInstallError.self) { _ = try adapter.stageAttachments(.relay(appKey: "new"), at: slot) }
    }

    @Test("沿用表:HTTPS 看位址、SSH 看主機與埠、中繼看房間與公鑰;種類不同一律不沿用")
    func survivesTables() {
        let https = HTTPSCredentialAdapter { _ in .unavailable(.noRevocationPath) }
        let ssh = SSHCredentialAdapter { _ in .unavailable(.noRevocationPath) }
        let relay = RelayCredentialAdapter(appKeys: InMemoryRelayAppKeyStore()) { _ in .unavailable(.noRevocationPath) }

        let otherHTTPS = HostServiceAddress("b.tail1234.ts.net")!
        #expect(https.credentialSurvives(from: .https(Self.httpsA), to: .https(Self.httpsA)))
        #expect(!https.credentialSurvives(from: .https(Self.httpsA), to: .https(otherHTTPS)))
        #expect(!https.credentialSurvives(from: .https(Self.httpsA), to: ConnectionMethodsModelTests.sshConnection))

        let sshA = ConnectionMethodsModelTests.sshConnection
        let sshOtherHost = HostConfiguration.Connection.openSSH(
            .init(endpoint: SSHEndpoint(host: "other-mac", username: "ray")), authentication: .password)
        let sshOtherPort = HostConfiguration.Connection.openSSH(
            .init(endpoint: SSHEndpoint(host: "studio-mac", port: 2222, username: "ray")), authentication: .password)
        #expect(ssh.credentialSurvives(from: sshA, to: sshA))
        #expect(!ssh.credentialSurvives(from: sshA, to: sshOtherHost))
        #expect(!ssh.credentialSurvives(from: sshA, to: sshOtherPort))
        #expect(!ssh.credentialSurvives(from: sshA, to: .https(Self.httpsA)))

        let sameRoomOtherURL = RelayAddress(
            keyHash: Self.relayA.keyHash, hostPublicKey: Self.relayA.hostPublicKey, relayURL: "https://other.workers.dev")!
        let otherRoom = RelayAddress(
            keyHash: String(repeating: "2b", count: 32), hostPublicKey: Self.relayA.hostPublicKey, relayURL: "https://r.workers.dev")!
        let otherKey = RelayAddress(
            keyHash: Self.relayA.keyHash, hostPublicKey: String(repeating: "cd", count: 32), relayURL: "https://r.workers.dev")!
        #expect(relay.credentialSurvives(from: .relay(Self.relayA), to: .relay(sameRoomOtherURL)))
        #expect(!relay.credentialSurvives(from: .relay(Self.relayA), to: .relay(otherRoom)))
        #expect(!relay.credentialSurvives(from: .relay(Self.relayA), to: .relay(otherKey)))
        #expect(!relay.credentialSurvives(from: .relay(Self.relayA), to: .https(Self.httpsA)))
    }

    func makeModel(_ host: HostConfiguration, tokens: InMemoryDeviceTokenStore) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: EphemeralHostSecretStore()), hostService: HostServiceAccess(tokens: tokens),
            makeChannel: ChannelFactory().make)
        model.migratesAgentSettingsOnLoad = false
        model.load()
        return model
    }

    @Test("整台刪除:目前使用是 HTTPS(它的清理會撤銷那把)、另外兩組存同一把:不再重複撤銷;目前使用是 SSH:兩組同一把只撤銷一次")
    func hostRemovalRevokesEachSharedTokenOnce() async throws {
        let address = ConnectionMethodsModelTests.address
        let other = ConnectionMethodsModelTests.otherAddress
        // 目前使用 HTTPS。
        let a = HostConfiguration(name: "A", connection: .https(address)).addingConnection(.https(other)).addingConnection(.https(HostServiceAddress("c.tail1234.ts.net")!))
        let tokensA = InMemoryDeviceTokenStore()
        for entry in a.connections { try tokensA.setDeviceToken("same", for: a.id, connection: entry.id) }
        let modelA = makeModel(a, tokens: tokensA)
        var callsA: [String] = []
        modelA.useCredentialAdapters(credentialRegistry { callsA.append($0.token); return .attempt {} })
        _ = try await modelA.delete(a.id)
        for _ in 0..<50 { await Task.yield() }
        #expect(callsA.isEmpty)

        // 目前使用 SSH(清理不撤銷權杖):另外兩組 HTTPS 同一把,只撤銷一次。
        let b = HostConfiguration(name: "B", connection: ConnectionMethodsModelTests.sshConnection)
            .addingConnection(.https(address)).addingConnection(.https(other))
        let tokensB = InMemoryDeviceTokenStore()
        for entry in b.connections { try tokensB.setDeviceToken("same", for: b.id, connection: entry.id) }
        let modelB = makeModel(b, tokens: tokensB)
        var callsB: [String] = []
        modelB.useCredentialAdapters(credentialRegistry { callsB.append($0.token); return .attempt {} })
        _ = try await modelB.delete(b.id)
        for _ in 0..<50 { await Task.yield() }
        #expect(callsB == ["same"])
    }

    @Test("備援正在用的中繼組(不是存下的目前使用):退役結算後要重建它的連線")
    func settleRebuildsTheFailoverActiveRelayConnection() async throws {
        let relayConnection = HostFailoverModelTests.relayConnection
        var host = HostConfiguration(name: "Studio", connection: HostFailoverModelTests.sshConnection)
            .addingConnection(.https(HostFailoverModelTests.address)).addingConnection(relayConnection)
        host.automaticFailover = true
        host.allowsRelayFailover = true
        host.hostIdentityPin = HostFailoverModelTests.pin
        let tokens = InMemoryDeviceTokenStore()
        for entry in host.connections where entry.connection.method.usesHostService {
            try tokens.setDeviceToken("token", for: host.id, connection: entry.id)
        }
        let access = HostServiceAccess(tokens: tokens)
        try access.relayAppKeys.setAppKey("k", for: host.id)
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: EphemeralHostSecretStore()), hostService: access, makeChannel: ChannelFactory().make)
        model.migratesAgentSettingsOnLoad = false
        model.load()
        model.useCredentialAdapters(credentialRegistry(appKeys: access.relayAppKeys) { _ in .attempt {} })
        let relaySlot = ConnectionSlot(host: host.id, connection: host.connections[2].id)
        _ = model.member(for: .host(host.id))
        for _ in 0..<2 { model.agentList.list(for: .host(host.id))?.updates.failoverObserver?(.connectingStuck) }
        #expect(model.failoverStatus(of: host.id)?.activeID == relaySlot.connection)
        let before = model.member(for: .host(host.id))

        _ = await model.connectionCredentials.retire(
            RetiringCredential(slot: relaySlot, token: "old", via: relayConnection), reason: .replaced).outcome

        #expect(model.member(for: .host(host.id)) !== before)
    }
}
