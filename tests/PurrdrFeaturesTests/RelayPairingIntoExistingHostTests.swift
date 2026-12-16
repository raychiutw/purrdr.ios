import Foundation
import Synchronization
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
                keyHash: String(repeating: "2b", count: 32), hostPublicKey: String(repeating: "ab", count: 32),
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

    @Test("重新配對(#1375):掃到的主機公鑰不是這組原本釘住的,拒絕、不存檔、權杖與金鑰不動")
    func repairRejectsADifferentHost() throws {
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key")
        let afterFirst = try #require(model.hosts.first)
        let relayID = try #require(afterFirst.connections.first { $0.connection.method == .relay }).id
        let otherHost = try #require(
            RelayAddress(
                keyHash: String(repeating: "2b", count: 32), hostPublicKey: String(repeating: "cd", count: 32),
                relayURL: "https://purrdr-relay.other.workers.dev"))

        #expect(throws: RelayHostSupportError.differentHost) {
            try model.applyRelayPairing(to: afterFirst, address: otherHost, deviceToken: "new-token", appKey: "new-key", selecting: false)
        }

        #expect(model.hosts.first == afterFirst)
        #expect(try tokens.deviceToken(for: https.id, connection: relayID) == "old-token")
        #expect(try appKeys.appKey(for: https.id) == "old-key")
    }

    /// 撤銷記錄:token、經哪個連線(位址)、當時帶的 app 金鑰。
    struct Revocation { var token: String; var via: HostConfiguration.Connection; var appKey: String? }

    func repairedModel() throws -> (model: HostsModel, afterFirst: HostConfiguration, newService: RelayAddress) {
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key")
        let afterFirst = try #require(model.hosts.first)
        let newService = try #require(
            RelayAddress(
                keyHash: String(repeating: "2b", count: 32), hostPublicKey: String(repeating: "ab", count: 32),
                relayURL: "https://purrdr-relay.other.workers.dev"))
        return (model, afterFirst, newService)
    }

    func relaySlot(_ host: HostConfiguration) -> ConnectionSlot {
        ConnectionSlot(host: host.id, connection: host.connections.first { $0.connection.method == .relay }!.id)
    }

    @Test("重新配對(#1375):配對完成後經新的中繼連線(新位址、新 app 金鑰)以舊權杖撤銷;失敗記進可能孤兒裝置")
    func repairRetiresTheOldTokenThroughTheNewConnection() async throws {
        let (model, afterFirst, newService) = try repairedModel()
        var calls: [Revocation] = []
        model.useCredentialAdapters(credentialRegistry { credential in
            calls.append(Revocation(token: credential.token, via: credential.via, appKey: credential.attachments.relayAppKey))
            return .attempt { throw HostServiceError.unreachable }
        })

        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false)
        for _ in 0..<200 where !model.possibleOrphanDevices.contains(https.id) { await Task.yield() }

        #expect(calls.count == 1)
        #expect(calls.first?.token == "old-token")
        #expect(calls.first?.appKey == "new-key")
        #expect(calls.first?.via.relay == newService)
        #expect(model.possibleOrphanDevices.contains(https.id))
    }

    @Test("重新配對(#1375):撤銷成功就不標孤兒;第一次新增(沒有舊的)不撤銷任何東西")
    func successfulRetirementLeavesNoOrphanAndAddingRetiresNothing() async throws {
        let model = makeModel(hosts: [https])
        var calls = 0
        model.useCredentialAdapters(credentialRegistry { _ in
            calls += 1
            return .attempt {}
        })
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key")
        #expect(calls == 0)
        let afterFirst = try #require(model.hosts.first)

        try model.applyRelayPairing(to: afterFirst, address: Self.address, deviceToken: "new-token", appKey: "new-key", selecting: false)
        for _ in 0..<50 { await Task.yield() }

        #expect(calls == 1)
        #expect(model.possibleOrphanDevices.isEmpty)
    }

    @Test("舊版「改用中繼」複製過權杖(#1331):舊權杖與其他連線方式的相同就不撤銷(免得把它們一起登出),也不標孤兒;中繼那組的權杖照樣換新")
    func sharedTokenIsNotRevoked() async throws {
        let model = makeModel(hosts: [https])
        try tokens.setDeviceToken("shared-token", for: https)
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "shared-token", appKey: "old-key")
        let afterFirst = try #require(model.hosts.first)
        let relayID = try #require(afterFirst.connections.first { $0.connection.method == .relay }).id
        var calls = 0
        model.useCredentialAdapters(credentialRegistry { _ in
            calls += 1
            return .attempt { throw HostServiceError.unreachable }
        })

        try model.applyRelayPairing(to: afterFirst, address: Self.address, deviceToken: "new-token", appKey: "new-key", selecting: false)
        for _ in 0..<50 { await Task.yield() }

        #expect(calls == 0)
        #expect(model.possibleOrphanDevices.isEmpty)
        #expect(try tokens.deviceToken(for: https.id, connection: relayID) == "new-token")
        #expect(try tokens.deviceToken(for: https) == "shared-token")
    }

    @Test("先撤銷、後重連(#1383):撤銷期間這把 app 金鑰的撥號被擋下(同一把金鑰同時連會被中繼以 4000 互踢);hosts 立刻是新設定;結束後放行並重建")
    func dialIsDeferredUntilTheRevocationEnds() async throws {
        let (model, afterFirst, newService) = try repairedModel()
        let (gate, release) = AsyncStream<Void>.makeStream()
        model.useCredentialAdapters(credentialRegistry { _ in
            .attempt { for await _ in gate { break } }
        })
        let slot = relaySlot(afterFirst)

        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false)
        for _ in 0..<50 { await Task.yield() }

        // 立刻是新設定(與存檔一致);撤銷期間撥號被擋。
        #expect(model.hosts.first?.connections.first { $0.connection.method == .relay }?.connection.relay == newService)
        #expect(throws: DialDeferred.self) { try model.connectionCredentials.dialPermit(for: slot, method: .relay) }

        release.yield(())
        for _ in 0..<500 {
            if (try? model.connectionCredentials.dialPermit(for: slot, method: .relay)) != nil { break }
            await Task.yield()
        }
        #expect(throws: Never.self) { try model.connectionCredentials.dialPermit(for: slot, method: .relay) }
        #expect(model.hasLiveConnection(for: https.id))
    }

    @Test("撤銷期間改名(#1375):存回去的是新位址,不會把舊位址寫回")
    func renamingDuringRevocationKeepsTheNewAddress() async throws {
        let (model, afterFirst, newService) = try repairedModel()
        let (gate, release) = AsyncStream<Void>.makeStream()
        model.useCredentialAdapters(credentialRegistry { _ in
            .attempt { for await _ in gate { break } }
        })
        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false)

        try model.rename(https.id, to: "新名字")

        #expect(store.hosts.first?.name == "新名字")
        #expect(store.hosts.first?.connections.first { $0.connection.method == .relay }?.connection.relay == newService)
        release.yield(())
    }

    @Test("被換掉的中繼那組不是目前使用的(#1383):撤銷期間 HTTPS 的撥號不受影響(互斥只在 app 金鑰上),hosts 立刻是新設定")
    func revokingAnUnusedRelayConnectionDoesNotBlockHTTPS() async throws {
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", selecting: false)
        let afterFirst = try #require(model.hosts.first)
        #expect(afterFirst.currentConnectionID == https.currentConnectionID)
        let newService = try #require(
            RelayAddress(
                keyHash: String(repeating: "2b", count: 32), hostPublicKey: String(repeating: "ab", count: 32),
                relayURL: "https://purrdr-relay.other.workers.dev"))
        let (gate, release) = AsyncStream<Void>.makeStream()
        model.useCredentialAdapters(credentialRegistry { _ in
            .attempt { for await _ in gate { break } }
        })
        let httpsSlot = ConnectionSlot(host: https.id, connection: https.currentConnectionID)

        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false)
        for _ in 0..<50 { await Task.yield() }

        #expect(throws: Never.self) { try model.connectionCredentials.dialPermit(for: httpsSlot, method: .https) }
        #expect(model.hasLiveConnection(for: https.id))
        #expect(model.hosts.first?.connections.first { $0.connection.method == .relay }?.connection.relay == newService)
        release.yield(())
    }

    @Test("撤銷期限(#1375):期限一到(注入的時鐘)就放棄撤銷、記孤兒、放行撥號,不等卡住的撤銷連線")
    func deadlineReleasesTheDialGateWithoutWaiting() async throws {
        let (model, afterFirst, newService) = try repairedModel()
        // 撤銷連線永遠卡住(不理會取消)。
        model.useCredentialAdapters(
            credentialRegistry { _ in
                .attempt { await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in } }
            },
            sleep: { _ in })
        let slot = relaySlot(afterFirst)

        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false)
        for _ in 0..<500 where !model.possibleOrphanDevices.contains(https.id) { await Task.yield() }

        #expect(model.possibleOrphanDevices.contains(https.id))
        #expect(throws: Never.self) { try model.connectionCredentials.dialPermit(for: slot, method: .relay) }
        #expect(model.hasLiveConnection(for: https.id))
    }

    @Test("第一次加中繼並選用(#1385):切換探測照跑,記 connection_switched")
    func firstRelayAdditionRecordsTheConnectionSwitch() async throws {
        let model = makeModel(hosts: [https])
        let codes = Mutex<[String]>([])
        model.diagnosticEvents = DiagnosticEvents(
            sink: nil, isEnabled: { false },
            console: { event in if case .relay(_, let code, _, _, _, _, _) = event { codes.withLock { $0.append(code) } } })

        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "relay-token", appKey: "relay-key")
        for _ in 0..<200 where !codes.withLock({ $0.contains("connection_switched") }) {
            await model.diagnosticEvents.flush()
            await Task.yield()
        }

        #expect(codes.withLock { $0 }.contains("connection_switched"))
    }

    @Test("丟掉別台主機的權杖(#1385):用的是還沒存下的另一把 app 金鑰,不鎖這台主機的中繼撥號、也不重建它的連線")
    func discardingAForeignTokenDoesNotLockTheHostsRelay() async throws {
        let (model, afterFirst, _) = try repairedModel()
        let (gate, release) = AsyncStream<Void>.makeStream()
        model.useCredentialAdapters(credentialRegistry(appKeys: appKeys) { _ in
            .attempt { for await _ in gate { break } }
        })
        let slot = relaySlot(afterFirst)
        let member = model.member(for: .host(https.id))

        model.connectionCredentials.discard(
            token: "foreign", at: slot, via: .relay(Self.address), attachments: .relay(appKey: "someone-elses-key"), reason: .wrongHost)
        for _ in 0..<50 { await Task.yield() }

        #expect(throws: Never.self) { try model.connectionCredentials.dialPermit(for: slot, method: .relay) }
        release.yield(())
        for _ in 0..<50 { await Task.yield() }
        #expect(model.member(for: .host(https.id)) === member)
    }

    @Test("整台刪除(#1385):目前使用是 SSH(清理不撤銷權杖),另一組 HTTPS 存同一把權杖:仍撤銷一次,不是 keptShared")
    func deletingAHostRevokesTheSharedTokenWhenCleanupWouldNot() async throws {
        let host = HostConfiguration(name: "Studio", connection: ConnectionMethodsModelTests.sshConnection)
            .addingConnection(.https(ConnectionMethodsModelTests.address))
        try tokens.setDeviceToken("same", for: host.id, connection: host.connections[0].id)
        try tokens.setDeviceToken("same", for: host.id, connection: host.connections[1].id)
        let model = makeModel(hosts: [host])
        var calls: [String] = []
        model.useCredentialAdapters(credentialRegistry { credential in
            calls.append(credential.token)
            return .attempt {}
        })

        _ = try await model.delete(host.id)
        for _ in 0..<50 { await Task.yield() }

        #expect(calls == ["same"])
    }
}
