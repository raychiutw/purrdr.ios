import Foundation
import PurrdrCore
import Testing

/// 權杖退役引擎的規則(#1383):純值狀態機,不碰連線也不讀時鐘;期限到了由呼叫端送事件進來。
/// 排程規則只有一條:同 slot 或同互斥鍵的退役衝突,依到達順序排隊;不衝突就並行。租約是互斥鍵的計數(從入列到結算)。
@Suite("權杖退役引擎(TokenRetirementEngine)")
struct TokenRetirementEngineTests {
    let host = UUID()
    let slotA: ConnectionSlot
    let slotB: ConnectionSlot
    let key: ExclusivityKey
    let ten = Duration.seconds(10)

    init() {
        let host = self.host
        slotA = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
        slotB = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
        key = .testKey(host: host)
    }

    func request(
        _ slot: ConnectionSlot, token: String? = "old", key: ExclusivityKey? = nil, shared: Bool = false, unconfirmed: Bool = false,
        plan: TokenRetirementEngine.Plan = .attempt, deadline: Duration = .seconds(10), batch: Int? = nil
    ) -> TokenRetirementEngine.Request {
        .init(
            slot: slot, token: token, exclusivityKey: key, isShared: shared, isUnconfirmed: unconfirmed, plan: plan, deadline: deadline,
            batch: batch)
    }

    func isSettled(_ decisions: [TokenRetirementEngine.Decision]) -> Bool {
        decisions.contains { if case .settled = $0 { true } else { false } }
    }

    // MARK: - 不需要撤銷的情形

    @Test("共用權杖:不撤銷、直接結算 keptShared")
    func sharedTokenIsKept() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(slotB, shared: true))) == [.settled(1, .keptShared)])
    }

    @Test("位址未確認:永不送出權杖,標孤兒")
    func unconfirmedHostIsOrphan() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(slotA, key: key, unconfirmed: true))) == [.settled(1, .orphaned(.hostUnconfirmed))])
        #expect(!engine.isLeased(key))
    }

    @Test("不需撤銷與沒有撤銷管道:前者照 adapter 的結果,後者一律孤兒")
    func planWithoutAttempt() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(slotB, plan: .notNeeded(.expiresOnHost)))) == [.settled(1, .expiresOnHost)])
        #expect(engine.handle(.retire(2, request(slotA, token: "x", key: key, plan: .unavailable(.noRevocationPath))))
            == [.settled(2, .orphaned(.noRevocationPath))])
    }

    // MARK: - 租約(計數)

    @Test("有互斥鍵:入列就持有租約,結算時釋放並通知(撥號閘門等它)")
    func leaseHeldFromEnqueueUntilSettled() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(slotA, key: key))) == [.start(1, deadline: ten)])
        #expect(engine.isLeased(key))
        #expect(engine.handle(.attemptSucceeded(1)) == [.settled(1, .revoked), .releaseLease(key)])
        #expect(!engine.isLeased(key))
    }

    @Test("沒有互斥鍵(HTTPS、SSH):不持有租約、也沒有釋放通知")
    func noKeyNoLease() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(slotB))) == [.start(1, deadline: ten)])
        #expect(engine.handle(.attemptSucceeded(1)) == [.settled(1, .revoked)])
    }

    @Test("租約按鍵計數:兩筆同鍵(不同 slot)先結算的不放掉另一筆的租約,最後一筆結算才釋放")
    func leaseIsCountedPerKey() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotA, token: "a", key: key)))
        _ = engine.handle(.retire(2, request(slotB, token: "b", key: key)))
        let first = engine.handle(.attemptSucceeded(1))
        #expect(!first.contains(.releaseLease(key)))
        #expect(engine.isLeased(key))
        #expect(engine.handle(.attemptSucceeded(2)).contains(.releaseLease(key)))
        #expect(!engine.isLeased(key))
    }

    // MARK: - 衝突規則(同 slot 或同鍵依序)

    @Test("同 slot、不同互斥鍵(連換兩次中繼金鑰):依序,不同時撤銷;第二筆的租約從入列就持有")
    func sameSlotDifferentKeysQueue() {
        var engine = TokenRetirementEngine()
        let second = ExclusivityKey.testKey(host: host, label: "second")
        #expect(engine.handle(.retire(1, request(slotA, token: "a", key: key))) == [.start(1, deadline: ten)])
        #expect(engine.handle(.retire(2, request(slotA, token: "b", key: second))) == [])
        #expect(engine.isLeased(second))
        #expect(engine.handle(.attemptSucceeded(2)) == [])
        #expect(engine.handle(.attemptSucceeded(1)) == [.settled(1, .revoked), .releaseLease(key), .start(2, deadline: ten)])
        #expect(engine.handle(.attemptSucceeded(2)) == [.settled(2, .revoked), .releaseLease(second)])
    }

    @Test("同 slot 沒有互斥鍵的連續退役也依序")
    func sameSlotWithoutKeyQueues() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotB, token: "a")))
        #expect(engine.handle(.retire(2, request(slotB, token: "b"))) == [])
        #expect(engine.handle(.attemptSucceeded(1)) == [.settled(1, .revoked), .start(2, deadline: ten)])
    }

    @Test("同鍵、不同 slot:依序(同一把 app 金鑰同時連會互踢)")
    func sameKeyDifferentSlotsQueue() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotA, token: "a", key: key)))
        #expect(engine.handle(.retire(2, request(slotB, token: "b", key: key))) == [])
        #expect(engine.handle(.attemptSucceeded(1)).contains(.start(2, deadline: ten)))
    }

    @Test("不同 slot、不同鍵:並行")
    func independentRetirementsRunInParallel() {
        var engine = TokenRetirementEngine()
        let other = ExclusivityKey.testKey(host: UUID())
        _ = engine.handle(.retire(1, request(slotA, token: "a", key: key)))
        #expect(engine.handle(.retire(2, request(slotB, token: "b", key: other))) == [.start(2, deadline: ten)])
    }

    @Test("slot 與鍵兩條線交錯:每筆都要等前面衝突的結算才開始,順序依到達")
    func interleavedConflictsFollowArrivalOrder() {
        var engine = TokenRetirementEngine()
        let other = ExclusivityKey.testKey(host: host, label: "other")
        _ = engine.handle(.retire(1, request(slotA, token: "a", key: key)))
        _ = engine.handle(.retire(2, request(slotB, token: "b", key: key)))
        _ = engine.handle(.retire(3, request(slotB, token: "c", key: other)))
        #expect(engine.handle(.attemptSucceeded(1)).contains(.start(2, deadline: ten)))
        #expect(!isSettled(engine.handle(.attemptSucceeded(3))))
        #expect(engine.handle(.attemptSucceeded(2)).contains(.start(3, deadline: ten)))
    }

    @Test("排隊中的退役收到結果或期限事件:丟掉,不提早結算")
    func queuedRetirementIgnoresEarlyEvents() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotA, token: "a", key: key)))
        _ = engine.handle(.retire(2, request(slotB, token: "b", key: key)))
        #expect(engine.handle(.attemptSucceeded(2)) == [])
        #expect(engine.handle(.deadlineReached(2)) == [])
    }

    // MARK: - 結果與期限

    @Test("失敗:孤兒並帶失敗碼;期限:取消、孤兒、放行")
    func failureAndDeadline() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotB)))
        #expect(engine.handle(.attemptFailed(1, code: "unreachable")) == [.settled(1, .orphaned(.failed(code: "unreachable")))])
        _ = engine.handle(.retire(2, request(slotA, key: key)))
        #expect(engine.handle(.deadlineReached(2)) == [.cancel(2), .settled(2, .orphaned(.deadlineExceeded)), .releaseLease(key)])
    }

    @Test("每筆自帶期限(依退役原因):start 決策帶出它")
    func deadlineComesFromTheRequest() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(slotB, deadline: .seconds(20)))) == [.start(1, deadline: .seconds(20))])
    }

    @Test("晚到的結果丟掉:已結算再收到成功、失敗或期限都沒有決策")
    func lateEventsAreDropped() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotB)))
        _ = engine.handle(.deadlineReached(1))
        #expect(engine.handle(.attemptSucceeded(1)) == [])
        #expect(engine.handle(.attemptFailed(1, code: "x")) == [])
        #expect(engine.handle(.attemptSucceeded(9)) == [])
    }

    // MARK: - 重複

    @Test("同主機同權杖重複退役(不論哪一組):共用同一筆,不重複撤銷;結算後再退役才算新的")
    func duplicateByHostAndToken() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotA, token: "same")))
        #expect(engine.handle(.retire(2, request(slotB, token: "same"))) == [.duplicate(of: 1)])
        _ = engine.handle(.attemptSucceeded(1))
        #expect(engine.handle(.retire(3, request(slotB, token: "same"))) == [.start(3, deadline: ten)])
    }

    @Test("同一批(整台刪除)裡同一把權杖:前一筆已結算,後面的仍共用它的結果、不再撤銷;批次結束後忘記;別批不受影響")
    func sameBatchDuplicateSurvivesSettlement() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotA, token: "same", batch: 7)))
        _ = engine.handle(.attemptSucceeded(1))

        #expect(engine.duplicate(host: host, token: "same", batch: 7) == .init(id: 1, settled: .revoked))
        #expect(engine.handle(.retire(2, request(slotB, token: "same", batch: 7))) == [.duplicate(of: 1)])
        #expect(engine.duplicate(host: host, token: "same", batch: 8) == nil)
        #expect(engine.duplicate(host: host, token: "same", batch: nil) == nil)

        _ = engine.handle(.endBatch(7))
        #expect(engine.duplicate(host: host, token: "same", batch: 7) == nil)
    }

    @Test("同一批裡不需撤銷就結算的(位址未確認):後面同權杖的也共用那個結果")
    func sameBatchDuplicateOfAnImmediatelySettledOne() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(slotA, token: "same", unconfirmed: true, batch: 7))) == [.settled(1, .orphaned(.hostUnconfirmed))])
        #expect(engine.duplicate(host: host, token: "same", batch: 7) == .init(id: 1, settled: .orphaned(.hostUnconfirmed)))
    }

    @Test("沒有權杖(只做清理)的退役不算重複")
    func nilTokensAreNeverDuplicates() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(slotA, token: nil)))
        #expect(engine.handle(.retire(2, request(slotB, token: nil))) == [.start(2, deadline: ten)])
    }
}

extension ExclusivityKey {
    /// 測試用的鍵(不經 app 金鑰雜湊):`label` 不同就是不同的鍵。
    static func testKey(host: UUID, label: String = "test") -> ExclusivityKey {
        .relayAppKey(host: host, fingerprint: KeyFingerprint(rawValue: label))
    }
}
