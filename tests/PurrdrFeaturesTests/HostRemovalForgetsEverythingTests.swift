#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// I11:刪除整台主機 = 本機不留這台主機任何一組的資料,**不論撤銷成敗、也不論位址有沒有確認**;
/// 本機清除只在 `HostsModel.forgetLocalData`,撤銷工作只做主機端的事。
@MainActor
@Suite("刪除主機:本機資料全清(I11)")
struct HostRemovalForgetsEverythingTests {
    static let pairingHash = String(repeating: "c", count: 64)

    let store = MemoryHostStore()
    let tokens = InMemoryDeviceTokenStore()
    let secrets = EphemeralHostSecretStore()
    let appKeys = InMemoryRelayAppKeyStore()
    let pairings = InMemoryPushPairingStore()
    let backend = HTTPStub()
    let sessionTokens = InMemoryTokenStore()
    let revoked = ConnectionMethodsModelTests.RevocationLog()
    let executor = ManualRetirementExecutor()

    func pushService() throws -> PushService {
        try sessionTokens.setRefreshToken("refresh-1")
        return PushService(
            session: MemberSession(
                transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: sessionTokens),
            platform: FakePushPlatform(), store: pairings,
            device: PushDeviceIdentity(id: PushDeviceID(rawValue: "6f1c2a4e-3b7d-4c8e-9a10-2b3c4d5e6f70")!, name: "iPhone", model: .iPhone),
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production,
                pluginSource: "raychiutw/purrdr.host/host-plugin"),
            isSignedIn: { true })
    }

    func makeModel(host: HostConfiguration) throws -> HostsModel {
        store.hosts = [host]
        revoked.result = true
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: secrets),
            hostService: HostServiceAccess.ungated(tokens: tokens, relayAppKeys: appKeys), push: try pushService(),
            credentialAdapters: revoked.adapters(appKeys: appKeys), retirementExecutor: executor, makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    func threeGroupHost(unconfirmed: Bool) throws -> HostConfiguration {
        var host = ConnectionMethodsModelTests().threeConnections()
        host.automaticFailover = true
        host = host.settingAllNeedReconfirmation(unconfirmed)
        for (index, entry) in host.connections.enumerated() { try tokens.setDeviceToken("token-\(index)", for: host.id, connection: entry.id) }
        try appKeys.setAppKey("app-key", for: host.id)
        try secrets.setSecret(.password("pw"), for: host.id)
        pairings.setKeyHash(Self.pairingHash, forHost: host.id.uuidString)
        return host
    }

    @Test("位址未確認的主機(沒有清理工作):本機推播配對紀錄、各組權杖、app 金鑰、祕密與記憶體狀態都清掉")
    func unconfirmedHostIsForgottenLocally() async throws {
        let host = try threeGroupHost(unconfirmed: true)
        let model = try makeModel(host: host)
        _ = model.failoverStatus(of: host.id)   // 備援引擎的記憶體狀態
        #expect(model.hasInMemoryState(for: host.id))

        _ = try await model.delete(host.id)

        #expect(pairings.keyHash(forHost: host.id.uuidString) == nil, "本機推播紀錄不能靠撤銷工作才清")
        for entry in host.connections { #expect(try tokens.deviceToken(for: host.id, connection: entry.id) == nil) }
        #expect(try appKeys.appKey(for: host.id) == nil)
        #expect(try secrets.secret(for: host.id) == nil)
        #expect(!model.hasInMemoryState(for: host.id))
        #expect(backend.requests.isEmpty, "位址未確認:不連主機、不呼叫後台")
    }

    @Test("已確認的主機:本機推播紀錄在撤銷工作之前就清掉,主機端移除仍由撤銷工作帶著排程時記下的雜湊去做")
    func confirmedHostClearsPairingRecordImmediately() async throws {
        let host = try threeGroupHost(unconfirmed: false)
        let model = try makeModel(host: host)

        _ = try await model.delete(host.id)

        #expect(pairings.keyHash(forHost: host.id.uuidString) == nil)
        #expect(!model.hasInMemoryState(for: host.id))
    }
}
#endif
