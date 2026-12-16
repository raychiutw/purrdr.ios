import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// #1383:撥號閘門(取憑證處)、備援與錯誤說明對「撥號被延後」的處理,以及刪除時沒有撤銷路徑的標示。
@MainActor
@Suite("連線方式憑證生命週期:撥號閘門與整合")
struct ConnectionCredentialsHostTests {
    static let address = RelayPairingIntoExistingHostTests.address

    @Test("取中繼憑證是唯一的撥號閘門:租約持有時丟 DialDeferred,釋放後照常給憑證")
    func relayCredentialsAreGatedByTheLease() async throws {
        let host = UUID()
        let appKeys = InMemoryRelayAppKeyStore()
        try appKeys.setAppKey("k", for: host)
        let leases = DialLeaseTable()
        let provider = StoredRelayCredentials(hostID: host, address: Self.address, appKeys: appKeys, leases: leases)

        // 別把金鑰(例如要丟掉的別台主機權杖用的)持有租約:這條撥號不受影響。
        leases.acquire(.appKey(host: host, value: "other"))
        _ = try await provider.credential()
        leases.release(.appKey(host: host, value: "other"))

        leases.acquire(.appKey(host: host, value: "k"))
        await #expect(throws: DialDeferred.self) { _ = try await provider.credential() }
        // 另一台主機的鍵不受影響。
        let other = StoredRelayCredentials(hostID: UUID(), address: Self.address, appKeys: appKeys, leases: leases)
        await #expect(throws: RelayEndpointError.self) { _ = try await other.credential() }

        leases.release(.appKey(host: host, value: "k"))
        let credential = try await provider.credential()
        #expect(credential.appKey == "k")
    }

    @Test("備援不把「撥號被延後」當成這組連不上:不計次、不換路")
    func failoverIgnoresDeferredDials() {
        #expect(FailoverClassifier.failure(of: DialDeferred(key: .appKey(host: UUID())), now: Date()) == nil)
        #expect(FailoverClassifier.failure(of: HostServiceError.unreachable, now: Date()) != nil)
    }

    @Test("撥號被延後有白話說明,不是通用的連不上")
    func deferredDialHasPlainMessage() {
        let text = HostErrorText.message(for: DialDeferred(key: .appKey(host: UUID())), connection: .https)
        #expect(text.contains("Reconnecting"))
    }

    @Test("刪除連線方式:沒有撤銷路徑(SSH 橋接權杖連不上主機)就標成可能孤兒,不是靜默略過")
    func removingAConnectionWithoutARevocationPathMarksAnOrphan() async throws {
        let tokens = InMemoryDeviceTokenStore()
        let host = HostConfiguration(name: "Studio", connection: ConnectionMethodsModelTests.sshConnection)
            .addingConnection(.https(ConnectionMethodsModelTests.address))
        let sshID = host.connections[0].id
        let httpsID = host.connections[1].id
        try tokens.setDeviceToken("bridge-token", for: host.id, connection: sshID)
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: EphemeralHostSecretStore()), hostService: HostServiceAccess(tokens: tokens),
            makeChannel: ChannelFactory().make)
        model.useCredentialAdapters(credentialRegistry { _ in .unavailable(.noRevocationPath) })
        model.load()
        _ = httpsID

        _ = try model.removeConnection(sshID, of: host.id)
        for _ in 0..<200 where !model.possibleOrphanDevices.contains(host.id) { await Task.yield() }

        #expect(model.possibleOrphanDevices.contains(host.id))
        #expect(try tokens.deviceToken(for: host.id, connection: sshID) == nil)
    }
}
