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

    let executor = ManualRetirementExecutor()

    func makeModel(
        hosts: [HostConfiguration], revoke: (@MainActor (RetiringCredential) -> RevocationPlan)? = nil, relayPairing: RelayPairingModel.Pair? = nil
    ) -> HostsModel {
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
            hostService: HostServiceAccess.ungated(tokens: tokens, pairing: HostServicePairing.untimed(http: FakeHostServiceHTTP()), relayAppKeys: appKeys),
            push: service, fileManagementSettings: InMemoryFileManagementSettings(),
            relayPairing: relayPairing, credentialAdapters: revoke.map { .recording(appKeys: appKeys, revoke: $0) }, retirementExecutor: executor,
            makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    @Test("核准後存不進這支裝置:新增主機與既有主機新增中繼都經這次的中繼位址撤銷剛拿到的權杖,不留下任何東西", arguments: [false, true])
    func saveFailureRevokesTheFreshToken(intoExistingHost: Bool) async throws {
        let relay = FakeRelayPairing()
        relay.statuses = [.approved(deviceToken: "fresh-token", appKey: RelayPairingModelTests.appKey)]
        var revoked: [RetiringCredential] = []
        let model = makeModel(
            hosts: [https],
            revoke: { credential in
                revoked.append(credential)
                return .notNeeded(.revoked)
            },
            relayPairing: { relay.pair($0, $1, $2) })
        model.relayServices = RelaySetupModelTests.makeParts().binding
        let pairing = try #require(
            intoExistingHost ? model.screens.makeRelayConnectionSetup(for: https)?.pairing : model.screens.makeRelayPairing())
        store.saveError = CocoaError(.fileWriteUnknown)

        await pairing.run(try RelayPairingModelTests.invitation())

        #expect(pairing.phase == .problem(.saveFailed))
        #expect(revoked.map(\.token) == ["fresh-token"])
        #expect(revoked.first?.via.relay?.keyHash == RelayPairingModelTests.keyHash)
        #expect(revoked.first?.attachments.relayAppKey == RelayPairingModelTests.appKey)
        #expect(store.hosts == [https])
        #expect(try appKeys.appKey(for: https.id) == nil)
    }

    @Test("原主機沒有中繼:加一組中繼連線並切過去,原本的 HTTPS 連線與權杖保留,不多出新主機")
    func addsARelayConnectionToTheExistingHost() throws {
        try tokens.setDeviceToken("https-token", for: https)
        let model = makeModel(hosts: [https])

        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "relay-token", appKey: "relay-app-key", expectedIdentity: nil)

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
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", expectedIdentity: nil)
        let afterFirst = try #require(model.hosts.first)
        let relayID = try #require(afterFirst.connections.first { $0.connection.method == .relay }).id
        let other = try #require(
            RelayAddress(
                keyHash: String(repeating: "2b", count: 32), hostPublicKey: String(repeating: "ab", count: 32),
                relayURL: "https://purrdr-relay.other.workers.dev"))

        try model.applyRelayPairing(to: afterFirst, address: other, deviceToken: "new-token", appKey: "new-key", expectedIdentity: nil)

        let updated = try #require(model.hosts.first)
        #expect(updated.connections.count == 2)
        #expect(updated.connections.first { $0.connection.method == .relay }?.id == relayID)
        #expect(try tokens.deviceToken(for: https.id, connection: relayID) == "new-token")
        #expect(try appKeys.appKey(for: https.id) == "new-key")
    }

    @Test("重新配對(#1375):換掉同一組中繼連線,沿用識別,目前使用的連線不變")
    func repairKeepsTheSelection() throws {
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", expectedIdentity: nil)
        let afterFirst = try #require(model.hosts.first)
        let relayID = try #require(afterFirst.connections.first { $0.connection.method == .relay }).id
        let httpsID = try #require(afterFirst.connections.first { $0.connection.method == .https }).id
        let reselected = afterFirst.selectingConnection(httpsID)
        try store.save(reselected)
        model.load()

        try model.applyRelayPairing(to: reselected, address: Self.address, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)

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

        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "relay-token", appKey: "relay-app-key", selecting: false, expectedIdentity: nil)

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
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", expectedIdentity: nil)
        let afterFirst = try #require(model.hosts.first)
        let relayID = try #require(afterFirst.connections.first { $0.connection.method == .relay }).id
        let otherHost = try #require(
            RelayAddress(
                keyHash: String(repeating: "2b", count: 32), hostPublicKey: String(repeating: "cd", count: 32),
                relayURL: "https://purrdr-relay.other.workers.dev"))

        #expect(throws: RelayHostSupportError.differentHost) {
            try model.applyRelayPairing(to: afterFirst, address: otherHost, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)
        }

        #expect(model.hosts.first == afterFirst)
        #expect(try tokens.deviceToken(for: https.id, connection: relayID) == "old-token")
        #expect(try appKeys.appKey(for: https.id) == "old-key")
    }

    @Test("重新配對遇到主機重裝(使用者確認接受那一把公鑰後):只換這一組的身分,別組不動,新權杖與金鑰換上,備援對這組的身分封鎖要解除")
    func acceptedIdentityReplacesOnlyThisGroup() throws {
        try tokens.setDeviceToken("https-token", for: https)
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", expectedIdentity: nil)
        let afterFirst = try #require(model.hosts.first)
        let relayEntry = try #require(afterFirst.connections.first { $0.connection.method == .relay })
        let newKey = String(repeating: "cd", count: 32)
        let reinstalled = try #require(RelayAddress(keyHash: Self.address.keyHash, hostPublicKey: newKey, relayURL: Self.address.relayURL))
        let accepted = ExpectedHostIdentity.acceptedFingerprint(
            RelayPairingInvitation.fingerprint(ofHostPublicKey: try #require(HostIdentityVerifier.bytes(hex: newKey))))

        try model.applyRelayPairing(
            to: afterFirst, address: reinstalled, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: accepted)

        let updated = try #require(model.hosts.first)
        #expect(updated.connections.count == 2)
        let newRelay = try #require(updated.connections.first { $0.id == relayEntry.id })
        #expect(newRelay.identity == .relayPublicKey(newKey))
        #expect(newRelay.connection.relay == reinstalled)
        #expect(updated.connections.first { $0.connection.method == .https } == afterFirst.connections.first { $0.connection.method == .https })
        #expect(try tokens.deviceToken(for: self.https.id, connection: relayEntry.id) == "new-token")
        #expect(try tokens.deviceToken(for: self.https) == "https-token")
        #expect(try appKeys.appKey(for: self.https.id) == "new-key")
        #expect(HostFailover.Signature(afterFirst).replacedIdentities(in: HostFailover.Signature(updated)) == [relayEntry.id])
    }

    @Test("確認接受 A 之後存檔時出現第三把公鑰 B:擋下,什麼都不寫")
    func acceptedFingerprintRejectsAThirdKey() throws {
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", expectedIdentity: nil)
        let afterFirst = try #require(model.hosts.first)
        let keyA = String(repeating: "cd", count: 32)
        let keyB = String(repeating: "ef", count: 32)
        let accepted = ExpectedHostIdentity.acceptedFingerprint(
            RelayPairingInvitation.fingerprint(ofHostPublicKey: try #require(HostIdentityVerifier.bytes(hex: keyA))))
        let third = try #require(RelayAddress(keyHash: Self.address.keyHash, hostPublicKey: keyB, relayURL: Self.address.relayURL))

        #expect(throws: RelayHostSupportError.differentHost) {
            try model.applyRelayPairing(
                to: afterFirst, address: third, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: accepted)
        }
        #expect(model.hosts.first == afterFirst)
    }

    @Test("沒有確認(預期是釘住的身分)時換身分被擋:什麼都不寫")
    func unconfirmedIdentityChangeIsRejected() throws {
        let model = makeModel(hosts: [https])
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", expectedIdentity: nil)
        let afterFirst = try #require(model.hosts.first)
        let reinstalled = try #require(
            RelayAddress(keyHash: Self.address.keyHash, hostPublicKey: String(repeating: "cd", count: 32), relayURL: Self.address.relayURL))

        #expect(throws: RelayHostSupportError.differentHost) {
            try model.applyRelayPairing(
                to: afterFirst, address: reinstalled, deviceToken: "new-token", appKey: "new-key", selecting: false,
                expectedIdentity: .pinned(Self.address.hostIdentity))
        }
        #expect(model.hosts.first == afterFirst)
    }

    /// 撤銷記錄:token、經哪個連線(位址)、當時帶的 app 金鑰。
    struct Revocation { var token: String; var via: HostConfiguration.Connection; var appKey: String? }

    /// 先配對一次(舊權杖與舊 app 金鑰),之後的重新配對才有東西可撤銷。撤銷計畫由 `revoke` 決定;工作由 `executor` 手動驅動。
    func repairedModel(
        revoke: @escaping @MainActor (RetiringCredential) -> RevocationPlan
    ) throws -> (model: HostsModel, afterFirst: HostConfiguration, newService: RelayAddress) {
        let model = makeModel(hosts: [https], revoke: revoke)
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", expectedIdentity: nil)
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
        var calls: [Revocation] = []
        let (model, afterFirst, newService) = try repairedModel { credential in
            calls.append(Revocation(token: credential.token ?? "", via: credential.via, appKey: credential.attachments.relayAppKey))
            return .attempt({ _ in throw HostServiceError.unreachable })
        }

        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)
        await executor.runAll()

        #expect(calls.count == 1)
        #expect(calls.first?.token == "old-token")
        #expect(calls.first?.appKey == "new-key")
        #expect(calls.first?.via.relay == newService)
        #expect(model.possibleOrphanDevices.contains(https.id))
    }

    @Test("重新配對(#1375):撤銷成功就不標孤兒;第一次新增(沒有舊的)不撤銷任何東西")
    func successfulRetirementLeavesNoOrphanAndAddingRetiresNothing() async throws {
        var calls = 0
        let model = makeModel(hosts: [https]) { _ in
            calls += 1
            return .attempt({ _ in })
        }
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", expectedIdentity: nil)
        #expect(calls == 0)
        let afterFirst = try #require(model.hosts.first)

        try model.applyRelayPairing(to: afterFirst, address: Self.address, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)
        await executor.runAll()

        #expect(calls == 1)
        #expect(model.possibleOrphanDevices.isEmpty)
    }

    @Test("舊版「改用中繼」複製過權杖(#1331):舊權杖與其他連線方式的相同就不撤銷(免得把它們一起登出),也不標孤兒;中繼那組的權杖照樣換新")
    func sharedTokenIsNotRevoked() async throws {
        var calls = 0
        let model = makeModel(hosts: [https]) { _ in
            calls += 1
            return .attempt({ _ in throw HostServiceError.unreachable })
        }
        try tokens.setDeviceToken("shared-token", for: https)
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "shared-token", appKey: "old-key", expectedIdentity: nil)
        let afterFirst = try #require(model.hosts.first)
        let relayID = try #require(afterFirst.connections.first { $0.connection.method == .relay }).id

        try model.applyRelayPairing(to: afterFirst, address: Self.address, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)
        await executor.runAll()

        #expect(calls == 0)
        #expect(model.possibleOrphanDevices.isEmpty)
        #expect(try tokens.deviceToken(for: https.id, connection: relayID) == "new-token")
        #expect(try tokens.deviceToken(for: https) == "shared-token")
    }

    @Test("先撤銷、後撥號(#1383):撤銷期間這把 app 金鑰的撥號在閘門等待(同一把金鑰同時連會被中繼以 4000 互踢);hosts 立刻是新設定;撤銷結束後放行")
    func dialWaitsUntilTheRevocationEnds() async throws {
        let (model, afterFirst, newService) = try repairedModel { _ in .attempt({ _ in }) }
        let ref = ConnectionRef(slot: relaySlot(afterFirst), method: .relay)

        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)

        // 立刻是新設定(與存檔一致);撤銷期間撥號等待。
        #expect(model.hosts.first?.connections.first { $0.connection.method == .relay }?.connection.relay == newService)
        let dial = executor.dial { try await model.connectionCredentials.gate.permit(ref) }
        #expect(await executor.waitUntilDialWaiting(1))

        await executor.runAll()
        try await dial.value
        #expect(model.hasLiveConnection(for: https.id))
    }

    @Test("撤銷期間改名(#1375):存回去的是新位址,不會把舊位址寫回")
    func renamingDuringRevocationKeepsTheNewAddress() async throws {
        let (model, afterFirst, newService) = try repairedModel { _ in .attempt({ _ in }) }
        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)

        try model.rename(https.id, to: "新名字")

        #expect(store.hosts.first?.name == "新名字")
        #expect(store.hosts.first?.connections.first { $0.connection.method == .relay }?.connection.relay == newService)
    }

    @Test("被換掉的中繼那組不是目前使用的(#1383):撤銷期間 HTTPS 的撥號不受影響(互斥只在 app 金鑰上),hosts 立刻是新設定")
    func revokingAnUnusedRelayConnectionDoesNotBlockHTTPS() async throws {
        let model = makeModel(hosts: [https]) { _ in .attempt({ _ in }) }
        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "old-token", appKey: "old-key", selecting: false, expectedIdentity: nil)
        let afterFirst = try #require(model.hosts.first)
        #expect(afterFirst.currentConnectionID == https.currentConnectionID)
        let newService = try #require(
            RelayAddress(
                keyHash: String(repeating: "2b", count: 32), hostPublicKey: String(repeating: "ab", count: 32),
                relayURL: "https://purrdr-relay.other.workers.dev"))
        let httpsRef = ConnectionRef(slot: ConnectionSlot(host: https.id, connection: https.currentConnectionID), method: .https)

        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)

        try await model.connectionCredentials.gate.permit(httpsRef)
        #expect(executor.waitingDialCount == 0)
        #expect(model.hasLiveConnection(for: https.id))
        #expect(model.hosts.first?.connections.first { $0.connection.method == .relay }?.connection.relay == newService)
    }

    @Test("撤銷期限(#1375):期限一到就放棄撤銷、記孤兒、放行等待的撥號,不等卡住的撤銷連線")
    func deadlineReleasesTheDialGateWithoutWaiting() async throws {
        let (model, afterFirst, newService) = try repairedModel { _ in .attempt({ _ in }) }
        let ref = ConnectionRef(slot: relaySlot(afterFirst), method: .relay)

        try model.applyRelayPairing(to: afterFirst, address: newService, deviceToken: "new-token", appKey: "new-key", selecting: false, expectedIdentity: nil)
        let dial = executor.dial { try await model.connectionCredentials.gate.permit(ref) }
        #expect(await executor.waitUntilDialWaiting(1))
        executor.fireDeadline(try #require(executor.runningIDs.first))

        try await dial.value
        #expect(model.possibleOrphanDevices.contains(https.id))
        #expect(model.hasLiveConnection(for: https.id))
    }

    @Test("第一次加中繼並選用(#1385):切換探測照跑,記 connection_switched")
    func firstRelayAdditionRecordsTheConnectionSwitch() async throws {
        let model = makeModel(hosts: [https])
        let codes = Mutex<[String]>([])
        model.diagnosticEvents = DiagnosticEvents(
            sink: nil, isEnabled: { false },
            console: { event in if case .relay(_, let code, _, _, _, _, _) = event { codes.withLock { $0.append(code) } } })

        try model.applyRelayPairing(to: https, address: Self.address, deviceToken: "relay-token", appKey: "relay-key", expectedIdentity: nil)
        await model.switchRecord?.value
        await model.diagnosticEvents.flush()

        #expect(codes.withLock { $0 }.contains("connection_switched"))
    }

    @Test("丟掉別台主機的權杖(#1385):用的是還沒存下的另一把 app 金鑰,不鎖這台主機的中繼撥號、也不重建它的連線")
    func discardingAForeignTokenDoesNotLockTheHostsRelay() async throws {
        let (model, afterFirst, _) = try repairedModel { _ in .attempt({ _ in }) }
        let ref = ConnectionRef(slot: relaySlot(afterFirst), method: .relay)
        let member = model.member(for: .host(https.id))

        model.connectionCredentials.retire(
            .discarded(
                token: "foreign", slot: ref.slot, via: .relay(Self.address), attachments: .relay(appKey: "someone-elses-key"),
                isPendingApproval: false, reason: .wrongHost))

        try await model.connectionCredentials.gate.permit(ref)
        #expect(executor.waitingDialCount == 0)
        await executor.runAll()
        #expect(model.member(for: .host(https.id)) === member)
    }

    @Test("整台刪除(#1385):目前使用是 SSH,另一組 HTTPS 存同一把權杖:只撤銷一次,不是 keptShared")
    func deletingAHostRevokesTheSharedTokenOnce() async throws {
        let host = HostConfiguration(name: "Studio", connection: ConnectionMethodsModelTests.sshConnection)
            .addingConnection(.https(ConnectionMethodsModelTests.address))
        try tokens.setDeviceToken("same", for: host.id, connection: host.connections.element(at: 0).id)
        try tokens.setDeviceToken("same", for: host.id, connection: host.connections.element(at: 1).id)
        var calls: [String] = []
        let model = makeModel(hosts: [host]) { credential in
            guard let token = credential.token else { return .notNeeded(.revoked) }
            calls.append(token)
            return .attempt({ _ in })
        }

        _ = try await model.delete(host.id)
        await executor.runAll()

        #expect(calls == ["same"])
    }
}
