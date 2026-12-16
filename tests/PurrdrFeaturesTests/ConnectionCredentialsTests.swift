import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// 連線方式憑證生命週期(#1383):只經 `ConnectionCredentials` 與記憶體 adapter,時鐘注入,交錯由測試明確指定。
@MainActor
@Suite("連線方式憑證生命週期(ConnectionCredentials)")
struct ConnectionCredentialsTests {
    let host = UUID()
    let relaySlot: ConnectionSlot
    let httpsSlot: ConnectionSlot
    let store = InMemoryDeviceTokenStore()
    let relay = InMemoryCredentialAdapter(exclusive: true)
    let https = InMemoryCredentialAdapter()
    let reconnects = ReconnectLog()
    let inUse = InUseFlag()
    let address = RelayAddress(keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32), relayURL: "https://r.workers.dev")!
    let httpsAddress = HostServiceAddress("study.tail1234.ts.net")!

    init() {
        relaySlot = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
        httpsSlot = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
    }

    var relayVia: HostConfiguration.Connection { .relay(address) }
    var httpsVia: HostConfiguration.Connection { .https(httpsAddress) }

    func makeCredentials(sleeper: RecordingSleeper = RecordingSleeper()) -> ConnectionCredentials {
        let relay = relay, https = https, reconnects = reconnects, inUse = inUse
        let slots = [relaySlot.connection, httpsSlot.connection]
        return ConnectionCredentials(
            store: store,
            adapters: CredentialAdapterRegistry { $0 == .relay ? relay : https },
            slotsOfHost: { _ in slots }, sleep: sleeper.sleep, isInUse: { _ in inUse.value }, reconnect: { reconnects.slots.append($0) })
    }

    func retiring(_ slot: ConnectionSlot, token: String, via: HostConfiguration.Connection, unconfirmed: Bool = false) -> RetiringCredential {
        RetiringCredential(slot: slot, token: token, via: via, isUnconfirmed: unconfirmed)
    }

    func settle() async { for _ in 0..<50 { await Task.yield() } }

    // MARK: - 退役規則

    @Test("共用權杖:同主機另一組存著同一把,只清本組的鍵、不撤銷,另一組的鍵還在")
    func sharedTokenIsKeptNotRevoked() async throws {
        try store.setDeviceToken("T", for: host, connection: relaySlot.connection)
        try store.setDeviceToken("T", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()

        let outcome = await credentials.retire(retiring(relaySlot, token: "T", via: relayVia), reason: .replaced).outcome

        #expect(outcome == .keptShared)
        #expect(relay.revocations.isEmpty)
        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == nil)
        #expect(try store.deviceToken(for: host, connection: httpsSlot.connection) == "T")
        #expect(credentials.possibleOrphans.isEmpty)
    }

    @Test("成功撤銷:結果 revoked,不標孤兒")
    func revokeSucceeds() async {
        let credentials = makeCredentials()
        let outcome = await credentials.retire(retiring(httpsSlot, token: "old", via: httpsVia), reason: .replaced).outcome
        #expect(outcome == .revoked)
        #expect(https.log.all == ["revoke:old"])
        #expect(credentials.possibleOrphans.isEmpty)
    }

    @Test("撤銷失敗:標孤兒;之後在已配對裝置撤銷任一筆就 acknowledge")
    func failureIsOrphanUntilAcknowledged() async {
        https.behavior = .fail
        let credentials = makeCredentials()
        let outcome = await credentials.retire(retiring(httpsSlot, token: "old", via: httpsVia), reason: .connectionRemoved).outcome
        #expect(outcome == .orphaned(.failed(code: "Failure")))
        #expect(credentials.possibleOrphans == [host])
        credentials.acknowledgeOrphan(on: host)
        #expect(credentials.possibleOrphans.isEmpty)
    }

    @Test("沒有撤銷管道:一律孤兒,不再無聲略過")
    func unavailablePathIsOrphan() async {
        relay.behavior = .unavailable(.noRevocationPath)
        let credentials = makeCredentials()
        let outcome = await credentials.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced).outcome
        #expect(outcome == .orphaned(.noRevocationPath))
        #expect(credentials.possibleOrphans == [host])
    }

    @Test("位址未確認:永不呼叫 adapter(不送出權杖),標孤兒")
    func unconfirmedHostNeverSendsToken() async {
        let credentials = makeCredentials()
        let outcome = await credentials.retire(retiring(httpsSlot, token: "old", via: httpsVia, unconfirmed: true), reason: .connectionRemoved).outcome
        #expect(outcome == .orphaned(.hostUnconfirmed))
        #expect(https.revocations.isEmpty)
    }

    @Test("還在等核准的 HTTPS 配對:主機自己作廢,不撤銷也不算孤兒")
    func pendingApprovalExpiresOnHost() async {
        let credentials = makeCredentials()
        var credential = retiring(httpsSlot, token: "pending", via: httpsVia)
        credential.isPendingApproval = true
        let outcome = await credentials.retire(credential, reason: .unsavedPairing).outcome
        #expect(outcome == .expiresOnHost)
        #expect(https.revocations.isEmpty)
        #expect(credentials.possibleOrphans.isEmpty)
    }

    @Test("整台主機刪除時沒能撤銷:累計在刪除提示,不掛在已不存在的主機上")
    func removedHostOrphanIsCounted() async {
        https.behavior = .fail
        let credentials = makeCredentials()
        _ = await credentials.retire(retiring(httpsSlot, token: "old", via: httpsVia), reason: .hostRemoved).outcome
        #expect(credentials.unrevokedRemovedHostCount == 1)
        #expect(credentials.possibleOrphans.isEmpty)
        credentials.dismissUnrevokedRemovedHostNotice()
        #expect(credentials.unrevokedRemovedHostCount == 0)
    }

    @Test("同槽同權杖重複退役:只撤銷一次,回同一個結果")
    func retireIsIdempotent() async {
        relay.behavior = .hang
        let credentials = makeCredentials()
        let first = credentials.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced)
        let second = credentials.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced)
        await settle()
        relay.release()
        #expect(await first.outcome == .revoked)
        #expect(await second.outcome == .revoked)
        #expect(relay.log.all.filter { $0.hasPrefix("revoke:") }.count == 1)
    }

    @Test("退役時清掉本組的鍵(它存的就是這把);存的是別把就不動")
    func retireClearsOnlyItsOwnKey() async throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        try store.setDeviceToken("new", for: host, connection: relaySlot.connection)
        let credentials = makeCredentials()
        _ = await credentials.retire(retiring(httpsSlot, token: "old", via: httpsVia), reason: .replaced).outcome
        _ = await credentials.retire(retiring(relaySlot, token: "stale", via: relayVia), reason: .replaced).outcome
        #expect(try store.deviceToken(for: host, connection: httpsSlot.connection) == nil)
        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == "new")
    }

    // MARK: - 期限

    @Test("期限:卡住的撤銷在期限到(注入的時鐘)就取消、標孤兒並返回,不等它;卡住的撤銷從未被放行")
    func deadlineReturnsWithoutWaitingForHungRevoke() async {
        relay.behavior = .hang
        let credentials = makeCredentials(sleeper: RecordingSleeper(fires: { _ in true }))
        let outcome = await credentials.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced).outcome
        #expect(outcome == .orphaned(.deadlineExceeded))
        await settle()
        #expect(relay.log.all.contains("cancelled:old"))
        #expect(credentials.possibleOrphans == [host])
    }

    // MARK: - 撥號互斥與重連

    @Test("撥號互斥:中繼退役持有租約期間,同一把鍵的撥號一律 DialDeferred;同主機的 HTTPS 組照常;結算後恢復")
    func dialDeferredWhileLeasedSameKeyOnly() async throws {
        relay.behavior = .hang
        let credentials = makeCredentials()
        let retirement = credentials.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced)

        #expect(throws: DialDeferred.self) { try credentials.dialPermit(for: relaySlot, method: .relay) }
        try credentials.dialPermit(for: httpsSlot, method: .https)

        relay.release()
        #expect(await retirement.outcome == .revoked)
        try credentials.dialPermit(for: relaySlot, method: .relay)
    }

    @Test("期限到之後也釋放租約:撥號恢復")
    func deadlineReleasesTheLease() async throws {
        relay.behavior = .hang
        let credentials = makeCredentials(sleeper: RecordingSleeper(fires: { _ in true }))
        let retirement = credentials.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced)
        #expect(throws: DialDeferred.self) { try credentials.dialPermit(for: relaySlot, method: .relay) }
        #expect(await retirement.outcome == .orphaned(.deadlineExceeded))
        try credentials.dialPermit(for: relaySlot, method: .relay)
    }

    @Test("釋放租約當下那組在用:請呼叫端重連")
    func reconnectsInUseSlotAfterSettle() async {
        inUse.value = true
        let credentials = makeCredentials()
        _ = await credentials.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced).outcome
        #expect(reconnects.slots == [relaySlot])
    }

    @Test("釋放當下那組沒在用:不重連;沒有互斥鍵的 HTTPS 即使在用也不重連")
    func doesNotReconnectIdleSlot() async {
        let credentials = makeCredentials()
        _ = await credentials.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced).outcome
        inUse.value = true
        _ = await credentials.retire(retiring(httpsSlot, token: "old", via: httpsVia), reason: .replaced).outcome
        #expect(reconnects.slots.isEmpty)
        // 對照:同樣「在用」,有互斥鍵的中繼組就會重連(證明上面的「不重連」不是恆真)。
        _ = await credentials.retire(retiring(relaySlot, token: "old2", via: relayVia), reason: .replaced).outcome
        #expect(reconnects.slots == [relaySlot])
    }

    // MARK: - install(Saga)

    @Test("install 順序:寫入附屬憑證與權杖 → commit → 才撤銷舊的")
    func installRetiresOnlyAfterCommit() async throws {
        try store.setDeviceToken("old", for: host, connection: relaySlot.connection)
        let credentials = makeCredentials()
        let log = relay.log

        let retirement = try credentials.install(
            IssuedCredential(deviceToken: "new", attachments: .relay(appKey: "key2")), at: relaySlot, via: relayVia
        ) {
            log.append("commit")
        }

        #expect(await retirement?.outcome == .revoked)
        #expect(log.all == ["stage", "commit", "revoke:old"])
        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == "new")
        #expect(relay.attachments[relaySlot] == "key2")
    }

    @Test("commit 丟錯:權杖與附屬憑證補償還原、錯誤丟出、什麼都不撤銷")
    func installRollsBackWhenCommitFails() async throws {
        try store.setDeviceToken("old", for: host, connection: relaySlot.connection)
        relay.attachments[relaySlot] = "key1"
        let credentials = makeCredentials()

        #expect(throws: InMemoryCredentialAdapter.Failure.self) {
            try credentials.install(IssuedCredential(deviceToken: "new", attachments: .relay(appKey: "key2")), at: relaySlot, via: relayVia) {
                throw InMemoryCredentialAdapter.Failure()
            }
        }
        await settle()

        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == "old")
        #expect(relay.attachments[relaySlot] == "key1")
        #expect(relay.revocations.isEmpty)
    }

    @Test("寫入附屬憑證就失敗:權杖不動、不呼叫 commit、不撤銷")
    func installStopsWhenStagingFails() async throws {
        try store.setDeviceToken("old", for: host, connection: relaySlot.connection)
        relay.stageFails = true
        let credentials = makeCredentials()
        var committed = false
        #expect(throws: InMemoryCredentialAdapter.Failure.self) {
            try credentials.install(IssuedCredential(deviceToken: "new", attachments: .relay(appKey: "key2")), at: relaySlot, via: relayVia) {
                committed = true
            }
        }
        #expect(!committed)
        #expect(try store.deviceToken(for: host, connection: relaySlot.connection) == "old")
        #expect(relay.revocations.isEmpty)
    }

    @Test("第一次配對(沒有舊權杖)或新舊相同:不退役")
    func installWithoutPreviousTokenRetiresNothing() async throws {
        let credentials = makeCredentials()
        let first = try credentials.install(IssuedCredential(deviceToken: "t1"), at: httpsSlot, via: httpsVia) {}
        let same = try credentials.install(IssuedCredential(deviceToken: "t1"), at: httpsSlot, via: httpsVia) {}
        #expect(first == nil)
        #expect(same == nil)
        #expect(https.revocations.isEmpty)
        // 對照:新舊不同就退役(證明上面的「不退役」不是恆真)。
        let changed = try credentials.install(IssuedCredential(deviceToken: "t2"), at: httpsSlot, via: httpsVia) {}
        #expect(await changed?.outcome == .revoked)
        #expect(https.log.all.filter { $0.hasPrefix("revoke:") } == ["revoke:t1"])
    }

    // MARK: - replace(編輯時換掉一組)

    @Test("換成不同種類:一律退役舊的(不跨組沿用權杖,#1379)")
    func replaceAcrossMethodsRetires() async throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()
        let retirement = credentials.replace(at: httpsSlot, from: httpsVia, to: relayVia, secret: nil, isUnconfirmed: false)
        #expect(await retirement?.outcome == .revoked)
        #expect(https.log.all == ["revoke:old"])
    }

    @Test("同種類:adapter 說舊權杖還能用就不退役,不能用才退役")
    func replaceWithinMethodAsksTheAdapter() async throws {
        try store.setDeviceToken("old", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()
        https.survives = true
        #expect(credentials.replace(at: httpsSlot, from: httpsVia, to: httpsVia, secret: nil, isUnconfirmed: false) == nil)
        https.survives = false
        #expect(await credentials.replace(at: httpsSlot, from: httpsVia, to: httpsVia, secret: nil, isUnconfirmed: false)?.outcome == .revoked)
    }
    // MARK: - 審查修正(PR #1385)

    @Test("實例被釋放:持有中的租約跟著釋放,撥號恢復(不會永遠 DialDeferred)")
    func releasingTheInstanceReleasesItsLeases() async throws {
        let leases = DialLeaseTable()
        relay.behavior = .hang
        var credentials: ConnectionCredentials? = ConnectionCredentials(
            store: store, adapters: CredentialAdapterRegistry { [relay] _ in relay }, slotsOfHost: { _ in [] },
            sleep: RecordingSleeper().sleep, leases: leases)
        _ = credentials?.retire(retiring(relaySlot, token: "old", via: relayVia), reason: .replaced)
        #expect(leases.isHeld(.appKey(host: host)))

        credentials = nil

        #expect(!leases.isHeld(.appKey(host: host)))
    }

    @Test("整台刪除:同一把權杖存在好幾組也要撤銷(不判成 keptShared),且只撤銷一次")
    func hostRemovalRevokesASharedTokenOnce() async throws {
        try store.setDeviceToken("T", for: host, connection: relaySlot.connection)
        try store.setDeviceToken("T", for: host, connection: httpsSlot.connection)
        let credentials = makeCredentials()

        let outcome = await credentials.remove(
            at: httpsSlot, connection: httpsVia, secret: nil, isUnconfirmed: false, reason: .hostRemoved)?.outcome

        #expect(outcome == .revoked)
        #expect(https.log.all == ["revoke:T"])
    }

}

@MainActor
final class ReconnectLog { var slots: [ConnectionSlot] = [] }

@MainActor
final class InUseFlag { var value = false }
