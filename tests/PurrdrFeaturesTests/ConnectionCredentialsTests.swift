import Foundation
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

@testable import PurrdrFeatures

/// 連線方式憑證生命週期(#1383):只經 `ConnectionCredentials` 的 interface(install、retire、gate、orphans)、記憶體 adapter 與
/// `ManualRetirementExecutor`。交錯順序全由測試明確指定,不睡、不輪詢、不靠 `Task.yield`。
@MainActor
@Suite("連線方式憑證生命週期(ConnectionCredentials)")
struct ConnectionCredentialsTests {
    let host = UUID()
    let relaySlot: ConnectionSlot
    let httpsSlot: ConnectionSlot
    let sshSlot: ConnectionSlot
    let store = InMemoryDeviceTokenStore()
    let relay = InMemoryCredentialAdapter(family: .relay, exclusive: true)
    let https = InMemoryCredentialAdapter(family: .https)
    let ssh = InMemoryCredentialAdapter(family: .ssh)
    let executor = ManualRetirementExecutor()
    let address = RelayAddress(keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32), relayURL: "https://r.workers.dev")!
    let httpsAddress = HostServiceAddress("study.tail1234.ts.net")!

    init() {
        relaySlot = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
        httpsSlot = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
        sshSlot = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
    }

    var relayVia: HostConfiguration.Connection { .relay(address) }
    var httpsVia: HostConfiguration.Connection { .https(httpsAddress) }

    /// 這台主機:中繼加 HTTPS 兩組(共用權杖檢查掃它們)。
    var topology: HostConfiguration {
        HostConfiguration(id: host, name: "Studio", connection: httpsVia)
            .replacingConnection(HostConfiguration(id: host, name: "Studio", connection: httpsVia).currentConnectionID, with: httpsVia)
            .addingConnection(relayVia, id: relaySlot.connection)
            .addingConnection(httpsVia, id: httpsSlot.connection)
    }

    func makeCredentials(policy: RetirementPolicy = .standard) -> ConnectionCredentials {
        ConnectionCredentials.assemble(
            store: store, adapters: CredentialAdapters(https: https, ssh: ssh, relay: relay), executor: executor, policy: policy)
    }

    // MARK: - 退役規則

    @Test("共用權杖:同主機另一組存著同一把,只清本組的鍵、不撤銷(不開任何工作),另一組的鍵還在")
    func sharedTokenIsKeptNotRevoked() throws {
        try store.setDeviceToken("T", for: host, connection: relaySlot.connection)
        try store.setDeviceToken("T", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()

        let retirement = credentials.retire(.connectionRemoved(slot: relaySlot, connection: relayVia, secret: nil, in: topology)).first

        #expect(retirement?.settledOutcome == .keptShared)
        #expect(relay.revocations.isEmpty)
        #expect(executor.runningIDs.isEmpty)
        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == nil)
        #expect(try store.deviceToken(for: host, connection: httpsSlot.connection) == "T")
        #expect(credentials.orphans.hosts.isEmpty && credentials.orphans.removedHostCount == 0)
    }

    @Test("成功撤銷:工作跑完結果 revoked,不標孤兒")
    func revokeSucceeds() async throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()
        let retirement = try #require(credentials.retire(.connectionRemoved(slot: httpsSlot, connection: httpsVia, secret: nil, in: topology)).first)
        #expect(retirement.settledOutcome == nil)
        await executor.runAll()
        #expect(retirement.settledOutcome == .revoked)
        #expect(https.log.all == ["revoke:old"])
        #expect(credentials.orphans.hosts.isEmpty && credentials.orphans.removedHostCount == 0)
    }

    @Test("撤銷失敗:標孤兒;之後在已配對裝置撤銷任一筆就 acknowledge")
    func failureIsOrphanUntilAcknowledged() async throws {
        https.behavior = .fail
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()
        let retirement = try #require(credentials.retire(.connectionRemoved(slot: httpsSlot, connection: httpsVia, secret: nil, in: topology)).first)
        await executor.runAll()
        #expect(retirement.settledOutcome == .orphaned(.failed(code: "Failure")))
        #expect(credentials.orphans.hosts == [host])
        credentials.orphans.acknowledge(host: host)
        #expect(credentials.orphans.hosts.isEmpty)
    }

    @Test("沒有撤銷管道:一律孤兒,不再無聲略過")
    func unavailablePathIsOrphan() throws {
        relay.behavior = .unavailable(.noRevocationPath)
        try store.setDeviceToken("old", for: host, connection: relaySlot.connection)
        let credentials = makeCredentials()
        let retirement = credentials.retire(.connectionRemoved(slot: relaySlot, connection: relayVia, secret: nil, in: topology)).first
        #expect(retirement?.settledOutcome == .orphaned(.noRevocationPath))
        #expect(credentials.orphans.hosts == [host])
    }

    @Test("位址未確認:永不呼叫 adapter(不送出權杖),標孤兒")
    func unconfirmedHostNeverSendsToken() throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let unconfirmed = topology.settingNeedsReconfirmation(true, for: httpsSlot.connection)
        let credentials = makeCredentials()
        let retirement = credentials.retire(.connectionRemoved(slot: httpsSlot, connection: httpsVia, secret: nil, in: unconfirmed)).first
        #expect(retirement?.settledOutcome == .orphaned(.hostUnconfirmed))
        #expect(https.revocations.isEmpty)
    }

    @Test("還在等核准的 HTTPS 配對:請主機作廢;主機拒絕或連不上就等它自己作廢,不算孤兒")
    func pendingApprovalIsRevokedQuietly() async {
        let credentials = makeCredentials()
        let revoked = credentials.retire(
            .discarded(token: "pending", slot: httpsSlot, via: httpsVia, attachments: .none, isPendingApproval: true, reason: .unsavedPairing)
        ).first
        await executor.runAll()
        #expect(revoked?.settledOutcome == .revoked)

        https.behavior = .fail
        let refused = credentials.retire(
            .discarded(token: "pending-2", slot: httpsSlot, via: httpsVia, attachments: .none, isPendingApproval: true, reason: .unsavedPairing)
        ).first
        await executor.runAll()
        #expect(refused?.settledOutcome == .expiresOnHost)
        #expect(https.revocations.count == 2)
        #expect(credentials.orphans.hosts.isEmpty && credentials.orphans.removedHostCount == 0)
    }

    @Test("同主機同權杖重複退役:只撤銷一次,回同一個把手")
    func retireIsIdempotent() async {
        let credentials = makeCredentials()
        let intent = RetireIntent.discarded(token: "old", slot: httpsSlot, via: httpsVia, attachments: .none, isPendingApproval: false, reason: .repaired)
        let first = credentials.retire(intent).first
        let second = credentials.retire(intent).first
        #expect(first === second)
        await executor.runAll()
        #expect(first?.settledOutcome == .revoked)
        #expect(https.log.all.filter { $0.hasPrefix("revoke:") }.count == 1)
    }

    @Test("退役時清掉本組的鍵(它存的就是這把);存的是別把就不動")
    func retireClearsOnlyItsOwnKey() throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        try store.setDeviceToken("new", for: host, connection: relaySlot.connection)
        let credentials = makeCredentials()
        credentials.retire(.connectionRemoved(slot: httpsSlot, connection: httpsVia, secret: nil, in: topology))
        credentials.retire(.discarded(token: "stale", slot: relaySlot, via: relayVia, attachments: .none, isPendingApproval: false, reason: .repaired))
        #expect(try store.deviceToken(for: host, connection: httpsSlot.connection) == nil)
        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == "new")
    }

    // MARK: - 排程與期限

    @Test("同一個 slot 連續兩次退役(互斥鍵不同):第二筆等第一筆結算才開始,不同時撤銷")
    func sameSlotRetirementsRunOneAtATime() async {
        let credentials = makeCredentials()
        credentials.retire(.discarded(token: "a", slot: relaySlot, via: relayVia, attachments: .relay(appKey: "k1"), isPendingApproval: false, reason: .repaired))
        credentials.retire(.discarded(token: "b", slot: relaySlot, via: relayVia, attachments: .relay(appKey: "k2"), isPendingApproval: false, reason: .repaired))
        #expect(executor.runningIDs == [0])
        executor.succeed(0)
        #expect(executor.runningIDs == [1])
    }

    @Test("期限:到了就取消、標孤兒並返回,不等卡住的撤銷;期限依原因(一般 10 秒、刪除主機 20 秒)")
    func deadlineOrphansWithoutWaiting() async throws {
        let credentials = makeCredentials()
        let retirement = try #require(credentials.retire(.discarded(token: "old", slot: httpsSlot, via: httpsVia, attachments: .none, isPendingApproval: false, reason: .repaired)).first)
        #expect(executor.deadline(of: 0) == .seconds(10))
        executor.fireDeadline(0)
        #expect(retirement.settledOutcome == .orphaned(.deadlineExceeded))
        #expect(credentials.orphans.hosts == [host])

        try store.setDeviceToken("gone", for: host, connection: httpsSlot.connection)
        credentials.retire(.hostRemoved(topology, secret: nil, cleanup: nil))
        #expect(executor.deadline(of: 1) == .seconds(20))
    }

    @Test("期限(正式的 TaskRetirementExecutor,注入 sleep):到了就取消卡住的撤銷、標孤兒")
    func realExecutorCancelsWorkAtDeadline() async throws {
        https.behavior = .hang
        let (expiry, expire) = AsyncStream<Void>.makeStream()
        let requested = Mutex<[Duration]>([])
        let real = TaskRetirementExecutor(sleep: { duration in
            requested.withLock { $0.append(duration) }
            var iterator = expiry.makeAsyncIterator()
            _ = await iterator.next()
            try Task.checkCancellation()
        })
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let credentials = ConnectionCredentials.assemble(
            store: store, adapters: CredentialAdapters(https: https, ssh: ssh, relay: relay), executor: real, policy: .standard)
        let retirement = try #require(credentials.retire(.discarded(
            token: "old", slot: httpsSlot, via: httpsVia, attachments: .none, isPendingApproval: false, reason: .repaired)).first)
        try await pollWhile { !https.log.all.contains("revoke:old") }
        #expect(retirement.settledOutcome == nil)

        expire.yield()
        #expect(await retirement.outcome == .orphaned(.deadlineExceeded))
        try await pollWhile { !https.log.all.contains("cancelled:old") }
        #expect(requested.withLock { $0 } == [.seconds(10)])
        #expect(credentials.orphans.hosts == [host])
    }

    @Test("結算後晚到的結果丟掉:不改結果、不重複標孤兒")
    func lateResultAfterDeadlineIsIgnored() throws {
        let credentials = makeCredentials()
        let retirement = credentials.retire(.discarded(token: "old", slot: httpsSlot, via: httpsVia, attachments: .none, isPendingApproval: false, reason: .repaired)).first
        executor.fireDeadline(0)
        executor.succeed(0)
        #expect(retirement?.settledOutcome == .orphaned(.deadlineExceeded))
    }

    // MARK: - 撥號閘門

    @Test("閘門:沒有互斥(HTTPS、SSH)或沒有租約時立刻通過")
    func gatePassesWhenNothingIsLeased() async throws {
        let credentials = makeCredentials()
        try await credentials.gate.permit(ConnectionRef(slot: httpsSlot, method: .https))
        try await credentials.gate.permit(ConnectionRef(slot: relaySlot, method: .relay))
    }

    @Test("閘門:中繼退役持有租約時撥號等待,租約釋放後前進(不丟錯、不靠重連)")
    func gateWaitsUntilTheLeaseIsReleased() async throws {
        let credentials = makeCredentials()
        credentials.retire(.discarded(token: "old", slot: relaySlot, via: relayVia, attachments: .none, isPendingApproval: false, reason: .repaired))
        let dial = executor.dial { try await credentials.gate.permit(ConnectionRef(slot: relaySlot, method: .relay)) }

        #expect(await executor.waitUntilDialWaiting(1))
        executor.succeed(0)

        try await dial.value
        #expect(executor.waitingDialCount == 0)
    }

    @Test("閘門:期限到(撤銷卡住)也放行等待的撥號")
    func gateProceedsAfterDeadline() async throws {
        let credentials = makeCredentials()
        credentials.retire(.discarded(token: "old", slot: relaySlot, via: relayVia, attachments: .none, isPendingApproval: false, reason: .repaired))
        let dial = executor.dial { try await credentials.gate.permit(ConnectionRef(slot: relaySlot, method: .relay)) }
        #expect(await executor.waitUntilDialWaiting(1))
        executor.fireDeadline(0)
        try await dial.value
    }

    @Test("閘門:不同互斥鍵(撤銷用的是別把 app 金鑰)或別種連線方式的撥號不被擋")
    func gateOnlyBlocksTheSameKey() async throws {
        let credentials = makeCredentials()
        credentials.retire(.discarded(token: "old", slot: relaySlot, via: relayVia, attachments: .relay(appKey: "foreign"), isPendingApproval: false, reason: .wrongHost))
        try await credentials.gate.permit(ConnectionRef(slot: relaySlot, method: .relay))
        try await credentials.gate.permit(ConnectionRef(slot: httpsSlot, method: .https))
        #expect(executor.waitingDialCount == 0)
    }

    @Test("閘門:等待的撥號被取消就離開,不佔著等待者")
    func cancelledDialLeavesTheQueue() async {
        let credentials = makeCredentials()
        credentials.retire(.discarded(token: "old", slot: relaySlot, via: relayVia, attachments: .none, isPendingApproval: false, reason: .repaired))
        let dial = executor.dial { try await credentials.gate.permit(ConnectionRef(slot: relaySlot, method: .relay)) }
        #expect(await executor.waitUntilDialWaiting(1))

        dial.cancel()
        #expect(await executor.waitUntilDialWaiting(0))

        let result = await dial.result
        #expect(throws: CancellationError.self) { try result.get() }
        // 取消的等待者沒有留在佇列:租約釋放時不會再去喚醒它(重複 resume 續體會直接崩潰)。
        executor.succeed(0)
    }

    @Test("閘門:同一把鍵兩筆退役,第一筆結算後撥號仍等,全部結算才前進(租約計數)")
    func gateWaitsForEveryLeaseOnTheKey() async throws {
        let credentials = makeCredentials()
        credentials.retire(.discarded(token: "a", slot: relaySlot, via: relayVia, attachments: .none, isPendingApproval: false, reason: .repaired))
        credentials.retire(.discarded(token: "b", slot: sshSlot, via: relayVia, attachments: .none, isPendingApproval: false, reason: .repaired))
        let dial = executor.dial { try await credentials.gate.permit(ConnectionRef(slot: relaySlot, method: .relay)) }
        #expect(await executor.waitUntilDialWaiting(1))

        executor.succeed(0)
        #expect(executor.waitingDialCount == 1)
        executor.succeed(1)
        try await dial.value
    }

    // MARK: - install(Saga)

    @Test("install 順序:寫入附屬憑證與權杖 → commit → 才撤銷舊的")
    func installRetiresOnlyAfterCommit() async throws {
        try store.setDeviceToken("old", for: host, connection: relaySlot.connection)
        let credentials = makeCredentials()
        let log = relay.log

        let retirement = try credentials.install(
            IssuedCredential(deviceToken: "new", attachments: .relay(appKey: "key2")), at: ConnectionRef(slot: relaySlot, method: .relay), in: topology
        ) {
            log.append("commit")
        }
        await executor.runAll()

        #expect(retirement?.settledOutcome == .revoked)
        #expect(log.all == ["stage", "commit", "revoke:old"])
        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == "new")
        #expect(relay.attachments[relaySlot] == "key2")
    }

    @Test("commit 丟錯:權杖與附屬憑證補償還原、錯誤丟出、什麼都不撤銷")
    func installRollsBackWhenCommitFails() throws {
        try store.setDeviceToken("old", for: host, connection: relaySlot.connection)
        relay.attachments[relaySlot] = "key1"
        let credentials = makeCredentials()

        #expect(throws: InMemoryCredentialAdapter.Failure.self) {
            try credentials.install(IssuedCredential(deviceToken: "new", attachments: .relay(appKey: "key2")), at: ConnectionRef(slot: relaySlot, method: .relay), in: topology) {
                throw InMemoryCredentialAdapter.Failure()
            }
        }

        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == "old")
        #expect(relay.attachments[relaySlot] == "key1")
        #expect(relay.revocations.isEmpty)
        #expect(executor.runningIDs.isEmpty)
    }

    @Test("寫入附屬憑證就失敗:權杖不動、不呼叫 commit、不撤銷")
    func installStopsWhenStagingFails() throws {
        try store.setDeviceToken("old", for: host, connection: relaySlot.connection)
        relay.stageFails = true
        let credentials = makeCredentials()
        var committed = false
        #expect(throws: InMemoryCredentialAdapter.Failure.self) {
            try credentials.install(IssuedCredential(deviceToken: "new", attachments: .relay(appKey: "key2")), at: ConnectionRef(slot: relaySlot, method: .relay), in: topology) {
                committed = true
            }
        }
        #expect(!committed)
        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == "old")
        #expect(relay.revocations.isEmpty)
    }

    @Test("第一次配對(沒有舊權杖)或新舊相同:不退役;新舊不同才退役")
    func installWithoutPreviousTokenRetiresNothing() async throws {
        let credentials = makeCredentials()
        let first = try credentials.install(IssuedCredential(deviceToken: "t1"), at: ConnectionRef(slot: httpsSlot, method: .https), in: topology) {}
        let same = try credentials.install(IssuedCredential(deviceToken: "t1"), at: ConnectionRef(slot: httpsSlot, method: .https), in: topology) {}
        #expect(first == nil)
        #expect(same == nil)
        #expect(https.revocations.isEmpty)
        let changed = try credentials.install(IssuedCredential(deviceToken: "t2"), at: ConnectionRef(slot: httpsSlot, method: .https), in: topology) {}
        await executor.runAll()
        #expect(changed?.settledOutcome == .revoked)
        #expect(https.log.all.filter { $0.hasPrefix("revoke:") } == ["revoke:t1"])
    }

    // MARK: - replaced(編輯時換掉一組)

    @Test("換成不同家族:一律退役舊的(不跨組沿用權杖,#1379)")
    func replaceAcrossFamiliesRetires() async throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()
        https.survives = true
        let retirement = credentials.retire(.replaced(slot: httpsSlot, from: httpsVia, to: relayVia, secret: nil, in: topology)).first
        await executor.runAll()
        #expect(retirement?.settledOutcome == .revoked)
        #expect(https.log.all == ["revoke:old"])
    }

    @Test("同家族:adapter 說舊權杖還能用就不退役,不能用才退役")
    func replaceWithinFamilyAsksTheAdapter() async throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()
        https.survives = true
        #expect(credentials.retire(.replaced(slot: httpsSlot, from: httpsVia, to: httpsVia, secret: nil, in: topology)).isEmpty)
        https.survives = false
        #expect(credentials.retire(.replaced(slot: httpsSlot, from: httpsVia, to: httpsVia, secret: nil, in: topology)).count == 1)
    }

    // MARK: - 刪除主機

    @Test("整台刪除:每一組(含目前使用)各自退役;同一把權杖存在好幾組只撤銷一次;清理只套在目前使用那組")
    func hostRemovalRetiresEveryConnectionOnce() async throws {
        let current = topology.currentConnectionID
        let currentSlot = ConnectionSlot(host: host, connection: current)
        try store.setDeviceToken("same", for: host, connection: current)
        try store.setDeviceToken("same", for: host, connection: httpsSlot.connection)
        try store.setDeviceToken("relay-token", for: host, connection: relaySlot.connection)
        let credentials = makeCredentials()

        let retirements = credentials.retire(.hostRemoved(topology, secret: nil, cleanup: HostCleanup(restoresDeviceKey: false)))
        await executor.runAll()

        try #require(retirements.count == 3, "每一組都要有一個把手")
        #expect(try retirements.element(at: 0) === retirements.element(at: 2))
        #expect(retirements.allSatisfy { $0.settledOutcome == .revoked })
        #expect(https.revocations.map(\.token) == ["same"])
        #expect(relay.revocations.map(\.token) == ["relay-token"])
        #expect(https.revocations.first?.cleanup == HostCleanup(restoresDeviceKey: false))
        #expect(https.revocations.first?.slot == currentSlot)
        #expect(relay.revocations.first?.cleanup == nil)
        #expect(https.log.all.filter { $0.hasPrefix("revoke:") } == ["revoke:same"])
        #expect(relay.removedHosts == [host])
        #expect(try store.deviceToken(for: host, connection: httpsSlot.connection) == nil)
    }

    @Test("整台刪除:位址未確認是每一組各看自己的旗標,只有被標的那組不送出權杖(#1379)")
    func unconfirmedIsDecidedPerSlot() throws {
        let current = topology.currentConnectionID
        try store.setDeviceToken("a", for: host, connection: current)
        try store.setDeviceToken("b", for: host, connection: relaySlot.connection)
        let flagged = topology.settingNeedsReconfirmation(true, for: relaySlot.connection)
        let credentials = makeCredentials()

        let retirements = credentials.retire(.hostRemoved(flagged, secret: nil, cleanup: nil))

        #expect(retirements.count == 2)
        #expect(retirements.filter { $0.settledOutcome == .orphaned(.hostUnconfirmed) }.count == 1)
        #expect(relay.revocations.isEmpty)
    }

    @Test("整台刪除、位址未確認:每一組一律標孤兒(含目前使用那組),不送出任何權杖")
    func unconfirmedHostRemovalOrphansEverySlot() throws {
        let current = topology.currentConnectionID
        try store.setDeviceToken("a", for: host, connection: current)
        try store.setDeviceToken("b", for: host, connection: relaySlot.connection)
        let unconfirmed = topology.settingAllNeedReconfirmation(true)
        let credentials = makeCredentials()

        let retirements = credentials.retire(.hostRemoved(unconfirmed, secret: nil, cleanup: nil))

        #expect(retirements.map(\.settledOutcome) == [.orphaned(.hostUnconfirmed), .orphaned(.hostUnconfirmed)])
        #expect(https.revocations.isEmpty && relay.revocations.isEmpty)
        #expect(credentials.orphans.removedHostCount == 2)
        #expect(credentials.orphans.hosts.isEmpty)
        credentials.orphans.dismissRemovedNotice()
        #expect(credentials.orphans.removedHostCount == 0)
    }

    @Test("整台刪除:目前使用那組沒有權杖也要做清理(例如還原公鑰),其他組沒有權杖就略過")
    func hostRemovalCleansUpTheCurrentSlotWithoutAToken() async throws {
        let credentials = makeCredentials()
        let retirements = credentials.retire(.hostRemoved(topology, secret: nil, cleanup: HostCleanup(restoresDeviceKey: true)))
        #expect(retirements.count == 1)
        #expect(https.revocations.first?.token == nil)
        #expect(https.revocations.first?.cleanup == HostCleanup(restoresDeviceKey: true))
    }

    @Test("清理沒做完(期限到):還沒還原的公鑰仍留在把手上,要告訴使用者手動清除")
    func leftBehindKeySurvivesTheDeadline() throws {
        https.leftBehind = DeviceKeyLeftBehind(hostName: "Studio", command: "remove-key")
        try store.setDeviceToken("tok", for: host, connection: topology.currentConnectionID)
        let credentials = makeCredentials()
        let retirement = credentials.retire(.hostRemoved(topology, secret: nil, cleanup: HostCleanup(restoresDeviceKey: true))).first
        executor.fireDeadline(0)
        #expect(retirement?.settledOutcome == .orphaned(.deadlineExceeded))
        #expect(retirement?.deviceKeyLeftBehind == DeviceKeyLeftBehind(hostName: "Studio", command: "remove-key"))
    }

    @Test("整台刪除、同一把權杖存在兩組:第一筆已結算、第二筆才建立,同一把權杖也只撤銷一次(第二組只清本機的鍵)")
    func hostRemovalRevokesASharedTokenOnceEvenAfterTheFirstSettled() throws {
        let current = topology.currentConnectionID
        try store.setDeviceToken("same", for: host, connection: current)
        try store.setDeviceToken("same", for: host, connection: httpsSlot.connection)
        let credentials = ConnectionCredentials.assemble(
            store: store, adapters: CredentialAdapters(https: https, ssh: ssh, relay: relay), executor: ImmediateRetirementExecutor(),
            policy: .standard)

        let retirements = credentials.retire(.hostRemoved(topology, secret: nil, cleanup: nil))

        #expect(https.revocations.map(\.token) == ["same"])
        #expect(retirements.allSatisfy { $0.settledOutcome == .revoked })
        #expect(try store.deviceToken(for: host, connection: current) == nil)
        #expect(try store.deviceToken(for: host, connection: httpsSlot.connection) == nil)
    }

    @Test("模組被釋放後撤銷仍會結算:把手的 outcome 不會懸著(期限到也一樣)")
    func outcomeSettlesEvenAfterTheModuleIsReleased() throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let retirement: Retirement
        do {
            let credentials = makeCredentials()
            retirement = try #require(credentials.retire(.connectionRemoved(slot: httpsSlot, connection: httpsVia, secret: nil, in: topology)).first)
        }

        executor.fireDeadline(0)

        #expect(retirement.settledOutcome == .orphaned(.deadlineExceeded))
    }
}
