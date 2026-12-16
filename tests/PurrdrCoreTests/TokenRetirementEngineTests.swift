import Foundation
import PurrdrCore
import Testing

/// 權杖退役引擎的規則(#1383):純值狀態機,不碰連線也不讀時鐘;期限到了由呼叫端送事件進來。
@Suite("權杖退役引擎(TokenRetirementEngine)")
struct TokenRetirementEngineTests {
    let host = UUID()
    let relaySlot: ConnectionSlot
    let httpsSlot: ConnectionSlot
    let key: ExclusivityKey

    init() {
        let host = self.host
        relaySlot = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
        httpsSlot = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
        key = .appKey(host: host)
    }

    func request(
        _ slot: ConnectionSlot, token: String = "old", key: ExclusivityKey? = nil, shared: Bool = false, unconfirmed: Bool = false,
        plan: TokenRetirementEngine.Plan = .attempt
    ) -> TokenRetirementEngine.Request {
        .init(slot: slot, token: token, exclusivityKey: key, isShared: shared, isUnconfirmed: unconfirmed, plan: plan)
    }

    @Test("共用權杖:不撤銷、直接結算 keptShared")
    func sharedTokenIsKept() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(httpsSlot, shared: true))) == [.settled(1, .keptShared)])
    }

    @Test("位址未確認:永不送出權杖,標孤兒")
    func unconfirmedHostIsOrphan() {
        var engine = TokenRetirementEngine()
        let decisions = engine.handle(.retire(1, request(relaySlot, key: key, unconfirmed: true)))
        #expect(decisions == [.settled(1, .orphaned(.hostUnconfirmed))])
    }

    @Test("不需撤銷與沒有撤銷管道:前者照 adapter 的結果,後者一律孤兒")
    func planWithoutAttempt() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(httpsSlot, plan: .notNeeded(.expiresOnHost)))) == [.settled(1, .expiresOnHost)])
        #expect(engine.handle(.retire(2, request(relaySlot, token: "x", key: key, plan: .unavailable(.noRevocationPath))))
            == [.settled(2, .orphaned(.noRevocationPath))])
    }

    @Test("有互斥鍵:先取得租約再開始;成功後釋放租約,用中的那組要重連")
    func leasedAttemptReconnectsInUseSlot() {
        var engine = TokenRetirementEngine(deadline: .seconds(10))
        #expect(engine.handle(.retire(1, request(relaySlot, key: key))) == [.acquireLease(key), .start(1, deadline: .seconds(10))])
        #expect(engine.handle(.attemptSucceeded(1, inUse: true)) == [.settled(1, .revoked), .releaseLease(key), .reconnect(relaySlot)])
    }

    @Test("釋放當下那組沒在用:不重連")
    func idleSlotIsNotReconnected() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(relaySlot, key: key)))
        #expect(engine.handle(.attemptSucceeded(1, inUse: false)) == [.settled(1, .revoked), .releaseLease(key)])
    }

    @Test("沒有互斥鍵(HTTPS、SSH):不取租約、不重連")
    func noKeyNoLease() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.retire(1, request(httpsSlot))) == [.start(1, deadline: .seconds(10))])
        #expect(engine.handle(.attemptSucceeded(1, inUse: true)) == [.settled(1, .revoked)])
    }

    @Test("失敗:孤兒並帶失敗碼")
    func failureIsOrphan() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(httpsSlot)))
        #expect(engine.handle(.attemptFailed(1, code: "unreachable", inUse: false)) == [.settled(1, .orphaned(.failed(code: "unreachable")))])
    }

    @Test("同一條線(互斥鍵)的第二次退役排隊,第一個結束才開始,租約不中斷")
    func sameLaneQueues() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(relaySlot, token: "a", key: key)))
        #expect(engine.handle(.retire(2, request(relaySlot, token: "b", key: key))) == [])
        #expect(engine.handle(.attemptSucceeded(1, inUse: true)) == [.settled(1, .revoked), .start(2, deadline: .seconds(10))])
        #expect(engine.handle(.attemptSucceeded(2, inUse: true)) == [.settled(2, .revoked), .releaseLease(key), .reconnect(relaySlot)])
    }

    @Test("同一個 slot 沒有互斥鍵的多次退役也依序排隊;不同 slot 各自獨立")
    func sameSlotQueuesDifferentSlotsDoNot() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(httpsSlot, token: "a")))
        #expect(engine.handle(.retire(2, request(httpsSlot, token: "b"))) == [])
        #expect(engine.handle(.retire(3, request(relaySlot, token: "c"))) == [.start(3, deadline: .seconds(10))])
    }

    @Test("期限到:取消撤銷、標孤兒、釋放租約;晚到的成功或失敗結果丟掉")
    func deadlineCancelsAndLateResultsAreDropped() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(relaySlot, key: key)))
        #expect(engine.handle(.deadlineReached(1, inUse: true))
            == [.cancel(1), .settled(1, .orphaned(.deadlineExceeded)), .releaseLease(key), .reconnect(relaySlot)])
        #expect(engine.handle(.attemptSucceeded(1, inUse: true)) == [])
        #expect(engine.handle(.attemptFailed(1, code: "x", inUse: true)) == [])
        #expect(engine.handle(.deadlineReached(1, inUse: true)) == [])
    }

    @Test("結果先到之後,期限事件丟掉")
    func lateDeadlineIsDropped() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(httpsSlot)))
        _ = engine.handle(.attemptSucceeded(1, inUse: false))
        #expect(engine.handle(.deadlineReached(1, inUse: false)) == [])
    }

    @Test("同槽同權杖重複退役:不重複撤銷;結算後再退役才算新的")
    func duplicateIsIdempotent() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(httpsSlot)))
        #expect(engine.handle(.retire(2, request(httpsSlot))) == [.duplicate(of: 1)])
        _ = engine.handle(.attemptSucceeded(1, inUse: false))
        #expect(engine.handle(.retire(3, request(httpsSlot))) == [.start(3, deadline: .seconds(10))])
    }

    @Test("不認得的 id:什麼都不做")
    func unknownIDIsIgnored() {
        var engine = TokenRetirementEngine()
        #expect(engine.handle(.attemptSucceeded(9, inUse: true)) == [])
    }

    @Test("同主機不同互斥鍵的退役互不影響")
    func differentKeysAreIndependent() {
        var engine = TokenRetirementEngine()
        let other = ExclusivityKey.appKey(host: UUID())
        _ = engine.handle(.retire(1, request(relaySlot, key: key)))
        #expect(engine.handle(.retire(2, request(relaySlot, token: "z", key: other))) == [.acquireLease(other), .start(2, deadline: .seconds(10))])
    }

    @Test("排隊中(不是隊首)的退役收到結果或期限事件:丟掉,不提早結算、也不動別人的租約")
    func queuedRetirementIgnoresEarlyEvents() {
        var engine = TokenRetirementEngine()
        _ = engine.handle(.retire(1, request(relaySlot, token: "a", key: key)))
        _ = engine.handle(.retire(2, request(httpsSlot, token: "b", key: key)))

        #expect(engine.handle(.attemptSucceeded(2, inUse: true)) == [])
        #expect(engine.handle(.deadlineReached(2, inUse: true)) == [])
        // 隊首結算後才輪到第二筆。
        #expect(engine.handle(.attemptSucceeded(1, inUse: false)).contains(.start(2, deadline: .seconds(10))))
    }
}
