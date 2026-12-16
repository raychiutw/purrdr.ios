import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// 既有主機改用中繼、退回掃 QR 重新配對時(purrdr.ios#1331 熱修):配對得到的中繼連線併進**原本那台主機**當第二組連線方式,
/// 不另存成一台新主機(否則使用者在連線方式清單看不到中繼、主機清單多一台重複的主機)。
@MainActor
@Suite("改用中繼:掃 QR 重新配對併進原主機")
struct RelayPairingIntoExistingHostTests {
    static let address = RelayAddress(
        keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32),
        relayURL: "https://purrdr-relay.mysub.workers.dev")!

    let https = HostConfiguration(name: "書房主機", hostService: HostServiceAddress("study.tail1234.ts.net")!)
    let store = MemoryHostStore()
    let tokens = InMemoryDeviceTokenStore()
    let appKeys = InMemoryRelayAppKeyStore()

    func makeModel(hosts: [HostConfiguration]) -> HostsModel {
        store.hosts = hosts
        let service = PushService(
            session: MemberSession(
                transport: URLSessionBackendTransport(baseURL: URL(string: "https://backend.test")!), tokenStore: InMemoryTokenStore()),
            platform: QuietPushPlatform(), store: InMemoryPushPairingStore(),
            device: PushDeviceIdentity(id: PushDeviceID(rawValue: "0123456789abcdef")!, name: "iPhone", model: .iPhone),
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production,
                pluginSource: "raychiutw/purrdr.host/host-plugin"),
            isSignedIn: { true })
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: EphemeralHostSecretStore()),
            hostService: HostServiceAccess(tokens: tokens, pairing: HostServicePairing(http: FakeHostServiceHTTP()), relayAppKeys: appKeys),
            push: service, fileManagementSettings: InMemoryFileManagementSettings(), makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    @Test("原主機沒有中繼:加一組中繼連線並切過去,原本的 HTTPS 連線與權杖保留,不多出新主機")
    func addsARelayConnectionToTheExistingHost() throws {
        try tokens.setDeviceToken("https-token", for: https)
        let model = makeModel(hosts: [https])

        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "relay-token", appKey: "relay-app-key")

        #expect(model.hosts.count == 1)
        let updated = try #require(model.hosts.first)
        #expect(updated.id == https.id)
        #expect(updated.connections.count == 2)
        let relay = try #require(updated.connections.first { $0.connection.method == .relay })
        #expect(updated.currentConnectionID == relay.id)
        #expect(updated.connections.contains { $0.connection.method == .https })
        #expect(try tokens.deviceToken(for: https.id, connection: relay.id) == "relay-token")
        #expect(try tokens.deviceToken(for: https) == "https-token")
        #expect(try appKeys.appKey(for: https.id) == "relay-app-key")
        #expect(store.hosts.count == 1)
        #expect(store.hosts.first?.connections.count == 2)
    }

    @Test("原主機已有中繼連線:換掉那組的位址與權杖,不重複加")
    func replacesAnExistingRelayConnection() throws {
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key")
        let afterFirst = try #require(model.hosts.first)
        let relayID = try #require(afterFirst.connections.first { $0.connection.method == .relay }).id
        let other = try #require(
            RelayAddress(
                keyHash: String(repeating: "2b", count: 32), hostPublicKey: String(repeating: "cd", count: 32),
                relayURL: "https://purrdr-relay.other.workers.dev"))

        try model.applyRelayPairing(to: afterFirst, address: other, deviceToken: "new-token", appKey: "new-key")

        let updated = try #require(model.hosts.first)
        #expect(updated.connections.count == 2)
        #expect(updated.connections.first { $0.connection.method == .relay }?.id == relayID)
        #expect(try tokens.deviceToken(for: https.id, connection: relayID) == "new-token")
        #expect(try appKeys.appKey(for: https.id) == "new-key")
    }

    @Test("重新配對(#1375):換掉同一組中繼連線,沿用識別,目前使用的連線不變")
    func repairKeepsTheSelection() throws {
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key")
        let afterFirst = try #require(model.hosts.first)
        let relayID = try #require(afterFirst.connections.first { $0.connection.method == .relay }).id
        let httpsID = try #require(afterFirst.connections.first { $0.connection.method == .https }).id
        let reselected = afterFirst.selectingConnection(httpsID)
        try store.save(reselected)
        model.load()

        try model.applyRelayPairing(to: reselected, address: Self.address, deviceToken: "new-token", appKey: "new-key", selecting: false)

        let updated = try #require(model.hosts.first)
        #expect(updated.connections.count == 2)
        #expect(updated.currentConnectionID == httpsID)
        #expect(try tokens.deviceToken(for: https.id, connection: relayID) == "new-token")
        #expect(try appKeys.appKey(for: https.id) == "new-key")
    }

    @Test("新增連線方式選中繼(selecting: false):加一組中繼,目前使用的連線不變,原連線與權杖保留,不複製權杖")
    func addingKeepsTheSelection() throws {
        try tokens.setDeviceToken("https-token", for: https)
        let model = makeModel(hosts: [https])

        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "relay-token", appKey: "relay-app-key", selecting: false)

        let updated = try #require(model.hosts.first)
        #expect(updated.connections.count == 2)
        #expect(updated.currentConnectionID == https.currentConnectionID)
        let relay = try #require(updated.connections.first { $0.connection.method == .relay })
        #expect(try tokens.deviceToken(for: https.id, connection: relay.id) == "relay-token")
        #expect(try tokens.deviceToken(for: https) == "https-token")
    }
}
