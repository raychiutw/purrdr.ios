import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

@MainActor
@Suite("中繼模式主機的判斷")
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
            hostService: HostServiceAccess(tokens: InMemoryDeviceTokenStore()), makeChannel: ChannelFactory().make)
        model.migratesAgentSettingsOnLoad = false
        model.load()
        return model
    }

    @Test("目前使用的是中繼連線才算中繼模式主機")
    func currentRelayConnectionCounts() {
        let host = HostConfiguration(name: "Studio", connection: Self.relayConnection)
        #expect(makeModel(host).usesRelayMode(host.id))
    }

    @Test("有中繼連線方式但目前用別組:不算中繼模式主機,也不讀用量")
    func relayAsAlternateDoesNotCount() {
        let host = HostConfiguration(name: "Studio", connection: Self.sshConnection).addingConnection(Self.relayConnection)
        let model = makeModel(host)
        #expect(!model.usesRelayMode(host.id))
        #expect(model.relayUsageSources().isEmpty)
    }
}
