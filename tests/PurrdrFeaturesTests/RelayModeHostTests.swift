import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

@MainActor
@Suite("中繼模式主機的判斷(任一組連線是中繼)")
struct RelayModeHostTests {
    static let relayConnection = HostConfiguration.Connection.relay(
        RelayAddress(keyHash: String(repeating: "a", count: 64), hostPublicKey: String(repeating: "b", count: 64))!)
    static let sshConnection = HostConfiguration.Connection.openSSH(
        .init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray")), authentication: .password)

    func makeModel(_ host: HostConfiguration) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: EphemeralHostSecretStore()),
            hostService: HostServiceAccess.ungated(tokens: InMemoryDeviceTokenStore()), makeChannel: ChannelFactory().make)
        model.migratesAgentSettingsOnLoad = false
        model.load()
        return model
    }

    @Test("目前使用的是中繼連線算中繼模式主機")
    func currentRelayConnectionCounts() {
        let host = HostConfiguration(name: "Studio", connection: Self.relayConnection)
        #expect(makeModel(host).usesRelayMode(host.id))
    }

    @Test("只有備援連線是中繼也算中繼模式主機")
    func relayAsAlternateCounts() {
        let host = HostConfiguration(name: "Studio", connection: Self.sshConnection).addingConnection(Self.relayConnection)
        #expect(makeModel(host).usesRelayMode(host.id))
    }

    @Test("沒有任何中繼連線:不算")
    func noRelayDoesNotCount() {
        let host = HostConfiguration(name: "Studio", connection: Self.sshConnection)
        let model = makeModel(host)
        #expect(!model.usesRelayMode(host.id))
        #expect(model.relayUsageSources().isEmpty)
    }
}
