import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

@MainActor
@Suite("連線方式新增流程:中繼")
struct ConnectionAdditionsTests {
    let host = HostConfiguration(name: "公司桌機", hostService: HostServiceAddress("office.tail1234.ts.net")!)
    let other = HostConfiguration(name: "書房主機", hostService: HostServiceAddress("study.tail1234.ts.net")!)

    final class Built {
        var parts: [UUID: RelaySetupModelTests.Parts] = [:]
        var modes: [UUID: ConnectionAdditionMode] = [:]
    }

    func makeAdditions(built: Built = Built(), keepsOpen: Bool = true, statuses: [RelayPairingStatus] = []) -> ConnectionAdditions {
        ConnectionAdditions { method, mode, host in
            guard method == .relay else { return nil }
            built.modes[host.id] = mode
            let parts = RelaySetupModelTests.makeParts()
            parts.pairing.keepsOpen = keepsOpen
            parts.pairing.statuses = statuses
            built.parts[host.id] = parts
            return RelayConnectionAddition(setup: parts.setup)
        }
    }

    static let accountID = RelaySetupModelTests.accountID

    func scanQR(_ addition: ConnectionAddition) throws {
        let setup = try #require(addition.relaySetup)
        setup.select(accountID: Self.accountID)
        setup.finishInstall()
        let roomID = try #require(setup.setupCode?.roomID)
        setup.beginScanning()
        #expect(setup.pairing.scan(RelaySetupModelTests.invitationLink(roomID: roomID)))
    }

    @Test("開始新增中繼:流程在設定中,查得到這台主機進行中的新增;別台主機沒有")
    func beginningIsSettingUpAndQueryable() throws {
        let additions = makeAdditions()

        let addition = try #require(additions.begin(.relay, on: host))

        #expect(addition.phase == .settingUp)
        #expect(addition.method == .relay)
        #expect(addition.hostID == host.id)
        #expect(additions.inProgress(for: host.id) === addition)
        #expect(additions.inProgress(for: other.id) == nil)
    }

    @Test("取代這一組(重新配對):流程記下取代哪一組,adapter 拿到同一個模式;一般新增是新增模式")
    func replacingModeIsCarriedToTheAdapter() throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let relayID = ConnectionID(UUID())

        let repair = try #require(additions.begin(.relay, on: host, mode: .pairingAgain(relayID)))
        let adding = try #require(additions.begin(.relay, on: other))

        #expect(repair.mode == .pairingAgain(relayID))
        #expect(repair.mode.replacedConnection == relayID)
        #expect(built.modes[host.id] == .pairingAgain(relayID))
        #expect(adding.mode == .adding)
        #expect(adding.mode.replacedConnection == nil)
        #expect(ConnectionAdditionMode.settingUpAgain(relayID).replacedConnection == relayID)
    }

    @Test("沒有 adapter 的種類開不了新增")
    func unsupportedMethodHasNoAddition() {
        let additions = makeAdditions()

        #expect(additions.begin(.https, on: host) == nil)
        #expect(additions.inProgress(for: host.id) == nil)
    }

    @Test("進行中再開始新增:接回同一個流程,不另開")
    func beginningAgainResumes() throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let first = try #require(additions.begin(.relay, on: host))
        try scanQR(first)

        let again = try #require(additions.begin(.relay, on: host))

        #expect(again === first)
        #expect(built.parts.count == 1)
    }

    @Test("掃 QR 後依配對狀態前進:連線中 → 等核准(帶驗證碼與到期時間)")
    func phasesFollowThePairing() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let addition = try #require(additions.begin(.relay, on: host))
        try scanQR(addition)
        #expect(addition.phase == .connecting)

        let parts = try #require(built.parts[host.id])
        await RelayPairingModelTests.waitUntil { parts.pairing.invitations.count == 1 }
        parts.pairing.send(.pending(verificationCode: "482913", expiresAt: "2099-01-01T00:00:00Z"))
        await RelayPairingModelTests.waitUntil { addition.phase != .connecting }

        guard case .waitingForApproval(let code, let expiresAt) = addition.phase else {
            Issue.record("沒有進到等核准:\(addition.phase)")
            return
        }
        #expect(code == "482913")
        #expect(expiresAt != nil)
    }

    @Test("核准並存好:流程完成,不再算進行中")
    func approvalCompletes() async throws {
        let built = Built()
        let additions = makeAdditions(
            built: built, keepsOpen: false,
            statuses: [.pending(verificationCode: "482913", expiresAt: "2099-01-01T00:00:00Z"),
                       .approved(deviceToken: "relay-token", appKey: RelaySetupModelTests.appKey)])
        let addition = try #require(additions.begin(.relay, on: host))

        try scanQR(addition)
        await RelayPairingModelTests.waitUntil { addition.phase == .completed }

        #expect(addition.phase == .completed)
        #expect(built.parts[host.id]?.saved.hosts.count == 1)
        #expect(additions.inProgress(for: host.id) == nil)
    }

    @Test("配對失敗:帶原因;失敗的流程留著讓使用者看原因、重試或取消")
    func failureCarriesTheReason() async throws {
        let additions = makeAdditions(keepsOpen: false, statuses: [.denied])
        let addition = try #require(additions.begin(.relay, on: host))

        try scanQR(addition)
        await RelayPairingModelTests.waitUntil { addition.phase != .connecting }

        #expect(addition.phase == .failed(.relay(.denied)))
        #expect(additions.inProgress(for: host.id) === addition)
    }

    @Test("等核准時明確取消:流程結束、配對放掉,不再算進行中;之後再開始是新的流程")
    func cancelEndsTheFlow() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let addition = try #require(additions.begin(.relay, on: host))
        try scanQR(addition)
        let parts = try #require(built.parts[host.id])
        await RelayPairingModelTests.waitUntil { parts.pairing.invitations.count == 1 }
        parts.pairing.send(.pending(verificationCode: "482913", expiresAt: "2099-01-01T00:00:00Z"))
        await RelayPairingModelTests.waitUntil { addition.phase != .connecting }

        addition.cancel()

        #expect(addition.phase == .cancelled)
        #expect(additions.inProgress(for: host.id) == nil)
        parts.pairing.send(.approved(deviceToken: "late-token", appKey: RelaySetupModelTests.appKey))
        await parts.setup.pairing.settled()
        #expect(parts.saved.hosts.isEmpty, "取消後晚到的核准不存")
        let next = try #require(additions.begin(.relay, on: host))
        #expect(next !== addition)
    }

    @Test("沒有明確取消就不結束:畫面不呼叫任何東西時,流程與設定碼都還在")
    func onlyAnExplicitCancelEnds() throws {
        let additions = makeAdditions()
        let addition = try #require(additions.begin(.relay, on: host))
        let setup = try #require(addition.relaySetup)
        setup.select(accountID: Self.accountID)
        setup.finishInstall()

        let resumed = try #require(additions.inProgress(for: host.id))

        #expect(resumed === addition)
        #expect(resumed.relaySetup?.setupCode != nil)
        #expect(resumed.phase == .settingUp)
    }

    @Test("刪除主機:進行中的新增結束,暫存的設定碼丟掉;別台主機的新增不受影響")
    func removingTheHostEndsItsAddition() throws {
        let additions = makeAdditions()
        let addition = try #require(additions.begin(.relay, on: host))
        let otherAddition = try #require(additions.begin(.relay, on: other))
        let setup = try #require(addition.relaySetup)
        setup.select(accountID: Self.accountID)
        setup.finishInstall()
        #expect(setup.setupCode != nil)

        additions.hostRemoved(host.id)

        #expect(addition.phase == .cancelled)
        #expect(setup.setupCode == nil)
        #expect(additions.inProgress(for: host.id) == nil)
        #expect(additions.inProgress(for: other.id) === otherAddition)
    }

    @MainActor
    final class StubAddition: ConnectionAdditionAdapter {
        var phase: ConnectionAdditionPhase = .settingUp
        var approvalID: String? { nil }
        var approvalIDs: Set<String> { [] }
        var issuesApprovalRequests: Bool { true }
        private(set) var ended = false
        func end() { ended = true }
    }

    @MainActor
    final class Stubs {
        var made: [StubAddition] = []
    }

    @Test("失敗的新增換別種開始:結束失敗的那個、開使用者選的那種;同一種仍接回失敗的那個")
    func failedAdditionGivesWayToAnotherMethod() throws {
        let stubs = Stubs()
        let additions = ConnectionAdditions { _, _, _ in
            let stub = StubAddition()
            stubs.made.append(stub)
            return stub
        }
        let failed = try #require(additions.begin(.relay, on: host))
        stubs.made[0].phase = .failed(.relay(.denied))

        #expect(additions.begin(.relay, on: host) === failed)
        let https = try #require(additions.begin(.https, on: host))

        #expect(https !== failed)
        #expect(https.method == .https)
        #expect(failed.phase == .cancelled)
        #expect(stubs.made[0].ended)
        #expect(additions.inProgress(for: host.id) === https)
    }
}

@MainActor
@Suite("連線方式新增流程:主機清單持有")
struct ConnectionAdditionsHostsTests {
    @Test("主機清單持有新增流程;刪除主機時進行中的新增結束,設定碼丟掉")
    func deletingTheHostEndsItsAddition() async throws {
        let host = HostConfiguration(name: "公司桌機", hostService: HostServiceAddress("office.tail1234.ts.net")!)
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: HostServiceAccess.ungated(usesRelayFakes: true),
            makeChannel: ChannelFactory().make)
        model.relayServices = RelaySetupModelTests.makeParts().binding
        model.load()
        let addition = try #require(model.connectionAdditions.begin(.relay, on: host))
        let setup = try #require(addition.relaySetup)
        setup.select(accountID: RelaySetupModelTests.accountID)
        setup.finishInstall()
        #expect(setup.setupCode != nil)
        #expect(model.connectionAdditions.inProgress(for: host.id) === addition)

        try await model.delete(host.id)

        #expect(addition.phase == .cancelled)
        #expect(setup.setupCode == nil)
        #expect(model.connectionAdditions.inProgress(for: host.id) == nil)
    }

    func makeHosts(_ hosts: [HostConfiguration]) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = hosts
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: HostServiceAccess.ungated(usesRelayFakes: true),
            makeChannel: ChannelFactory().make)
        model.relayServices = RelaySetupModelTests.makeParts().binding
        model.load()
        return model
    }

    static let relayHost = HostConfiguration(name: "公司桌機", hostService: HostServiceAddress("office.tail1234.ts.net")!)
        .addingConnection(.relay(RelayPairingIntoExistingHostTests.address))

    @Test("重新配對經新增流程:從掃 QR 開始、更新既有那一組;畫面收起後仍在進行,刪除主機才結束")
    func pairingAgainRunsThroughTheModule() async throws {
        let host = Self.relayHost
        let relayID = try #require(host.connections.first { $0.connection.method == .relay }).id
        let model = makeHosts([host])

        let addition = try #require(model.connectionAdditions.begin(.relay, on: host, mode: .pairingAgain(relayID)))
        let setup = try #require(addition.relaySetup)

        #expect(setup.step == .scanning)
        #expect(setup.pairing.updatesExistingConnection)
        #expect(addition.mode == .pairingAgain(relayID))
        #expect(model.connectionAdditions.inProgress(for: host.id) === addition)

        try await model.delete(host.id)

        #expect(addition.phase == .cancelled)
    }

    @Test("換中繼服務經新增流程:從選中繼服務開始、更新既有那一組")
    func changingServiceRunsThroughTheModule() throws {
        let host = Self.relayHost
        let relayID = try #require(host.connections.first { $0.connection.method == .relay }).id
        let model = makeHosts([host])

        let addition = try #require(model.connectionAdditions.begin(.relay, on: host, mode: .settingUpAgain(relayID)))
        let setup = try #require(addition.relaySetup)

        #expect(setup.step == .chooseService)
        #expect(setup.pairing.updatesExistingConnection)
        #expect(addition.mode == .settingUpAgain(relayID))
    }

    @Test("刪掉被綁定的那一組:換服務與重新配對流程一起結束、續接列消失;新增與其他組的流程不受影響")
    func removingTheBoundConnectionEndsItsAddition() async throws {
        let host = Self.relayHost
        let relayID = try #require(host.connections.first { $0.connection.method == .relay }).id
        for mode in [ConnectionAdditionMode.settingUpAgain(relayID), .pairingAgain(relayID)] {
            let model = makeHosts([host])
            let addition = try #require(model.connectionAdditions.begin(.relay, on: host, mode: mode))
            let setup = try #require(addition.relaySetup)
            setup.select(accountID: RelaySetupModelTests.accountID)
            setup.finishInstall()

            try model.removeConnection(relayID, of: host.id)

            #expect(addition.phase == .cancelled)
            #expect(setup.setupCode == nil)
            #expect(model.connectionAdditions.inProgress(for: host.id) == nil)
        }
    }

    @Test("刪掉別組連線:綁在中繼那一組的流程不受影響")
    func removingAnotherConnectionKeepsTheAddition() throws {
        let host = Self.relayHost
        let relayID = try #require(host.connections.first { $0.connection.method == .relay }).id
        let httpsID = try #require(host.connections.first { $0.connection.method == .https }).id
        let model = makeHosts([host])
        let addition = try #require(model.connectionAdditions.begin(.relay, on: host, mode: .pairingAgain(relayID)))

        try model.removeConnection(httpsID, of: host.id)

        #expect(model.connectionAdditions.inProgress(for: host.id) === addition)
    }

    @Test("取代模式只接受這台主機既有的中繼那一組;沒有中繼的主機開不了")
    func replacingNeedsAnExistingRelayConnection() throws {
        let https = HostConfiguration(name: "書房主機", hostService: HostServiceAddress("study.tail1234.ts.net")!)
        let model = makeHosts([https, Self.relayHost])

        #expect(model.connectionAdditions.begin(.relay, on: https, mode: .pairingAgain(https.currentConnectionID)) == nil)
        #expect(model.connectionAdditions.begin(.relay, on: Self.relayHost, mode: .pairingAgain(Self.relayHost.currentConnectionID)) == nil)
    }
}
