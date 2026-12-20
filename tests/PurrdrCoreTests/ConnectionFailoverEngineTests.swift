import Foundation
import PurrdrCore
import Testing

/// 備援引擎的規則(#1271、ADR-0033):純值狀態機,時間只用傳進去的 `now`(不碰真實時鐘)。
@Suite("備援引擎(ConnectionFailoverEngine)")
struct ConnectionFailoverEngineTests {
    let a = ConnectionID(UUID())
    let b = ConnectionID(UUID())
    let c = ConnectionID(UUID())
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func paths(relayLast: Bool = false) -> [ConnectionFailoverEngine.Path] {
        [.init(id: a, isRelay: false), .init(id: b, isRelay: false), .init(id: c, isRelay: relayLast)]
    }

    func makeEngine(enabled: Bool = true, allowsRelay: Bool = false, relayLast: Bool = false, current: ConnectionID? = nil) -> ConnectionFailoverEngine {
        ConnectionFailoverEngine(paths: paths(relayLast: relayLast), enabled: enabled, allowsRelay: allowsRelay, configuredCurrent: current ?? a, now: now)
    }

    @Test("開啟時從優先序第一組開始,不看目前使用")
    func startsFromFirst() {
        #expect(makeEngine(current: b).active == a)
    }

    @Test("指定起點:從那組開始(連線中途改設定不打斷正在用的),掉線後才回到第一組")
    func startingAtKeepsLiveConnection() {
        var engine = ConnectionFailoverEngine(paths: paths(), enabled: true, allowsRelay: false, configuredCurrent: a, now: now, startingAt: b)
        #expect(engine.active == b)
        engine.note(.up, now: now)
        #expect(engine.noteConnectionLost(now: now) == .switched(to: a, from: b))
    }

    @Test("關閉時只用目前使用那組,任何失敗都不換路")
    func disabledNeverSwitches() {
        var engine = makeEngine(enabled: false, current: b)
        #expect(engine.active == b)
        let decisions = (0..<10).map { _ in engine.note(.down, now: now) }
        #expect(decisions == Array(repeating: .stay, count: 10))
        #expect(engine.note(.down, now: now) == .stay)
        #expect(engine.note(.unusable(.identityMismatch), now: now) == .stay)
        #expect(engine.noteConnectionLost(now: now) == .stay)
        #expect(engine.active == b)
    }

    @Test("只有一組時開著也不換路")
    func singlePathNeverSwitches() {
        var engine = ConnectionFailoverEngine(paths: [.init(id: a, isRelay: false)], enabled: true, allowsRelay: false, configuredCurrent: a, now: now)
        let decisions = (0..<5).map { _ in engine.note(.down, now: now) }
        #expect(decisions == Array(repeating: .stay, count: 5))
        #expect(engine.active == a)
    }

    @Test("已試幾組:連上以來換過幾次路加一,最多是設定的組數,連上歸零")
    func triedSinceConnectedCounts() {
        var engine = makeEngine()
        #expect(engine.triedSinceConnected == 1)
        _ = engine.note(.down, now: now)
        #expect(engine.triedSinceConnected == 2)
        _ = engine.note(.down, now: now)
        _ = engine.note(.down, now: now)
        _ = engine.note(.down, now: now)
        #expect(engine.triedSinceConnected == 3, "繞回來也不超過組數")
        engine.note(.up, now: now)
        #expect(engine.triedSinceConnected == 1)
    }

    @Test("連線中超過 15 秒(stuck)立刻換,不必等 2 次")
    func stuckSwitchesImmediately() {
        var engine = makeEngine()
        #expect(engine.note(.down, now: now) == .switched(to: b, from: a))
    }

    @Test("連線掉了(重新建立)才從頭試:回到優先序第一組")
    func rebuildStartsFromTop() {
        var engine = makeEngine()
        _ = engine.note(.down, now: now)
        engine.note(.up, now: now)
        #expect(engine.noteConnectionLost(now: now) == .switched(to: a, from: b))
        #expect(engine.active == a)
    }

    @Test("沒連上過就不算連線掉了:失敗中繼續往下,不被重置回第一組")
    func failuresDoNotRewindWithoutConnection() {
        var engine = makeEngine()
        _ = engine.note(.down, now: now)
        #expect(engine.noteConnectionLost(now: now) == .stay)
        #expect(engine.active == b)
    }

    @Test("最後一組也失敗:繞回第一組")
    func wrapsAround() {
        var engine = makeEngine()
        _ = engine.note(.down, now: now)
        _ = engine.note(.down, now: now)
        #expect(engine.active == c)
        #expect(engine.note(.down, now: now) == .switched(to: a, from: c))
    }

    // MARK: 中繼

    @Test("沒同意備援到中繼:中繼那組被跳過")
    func relaySkippedWithoutConsent() {
        var engine = makeEngine(allowsRelay: false, relayLast: true)
        _ = engine.note(.down, now: now)
        // b 失敗:c 是中繼沒同意,只能繞回 a。
        #expect(engine.note(.down, now: now) == .switched(to: a, from: b))
    }

    @Test("同意後可以備援到中繼")
    func relayUsedWithConsent() {
        var engine = makeEngine(allowsRelay: true, relayLast: true)
        _ = engine.note(.down, now: now)
        #expect(engine.note(.down, now: now) == .switched(to: c, from: b))
    }

    @Test("中繼額度用完:該組當下就不可用(不等 2 次),跳下一組並記下原因")
    func relayLimitSkips() {
        var engine = makeEngine(allowsRelay: true, relayLast: true)
        _ = engine.note(.down, now: now)
        _ = engine.note(.down, now: now)
        #expect(engine.active == c)
        #expect(engine.note(.unusable(.relayLimit(retryAfter: .seconds(3600))), now: now) == .switched(to: a, from: c))
        #expect(engine.skipped[c] == .relayLimit)
    }

    @Test("額度恢復時間過了,中繼那組再度可用")
    func relayLimitExpires() {
        var engine = makeEngine(allowsRelay: true, relayLast: true)
        _ = engine.note(.down, now: now)
        _ = engine.note(.down, now: now)
        _ = engine.note(.unusable(.relayLimit(retryAfter: .seconds(60))), now: now)
        #expect(engine.active == a)
        // 60 秒內:a 失敗到 b、b 失敗不會選到還在不可用的 c,繞回 a。
        let early = now.addingTimeInterval(30)
        #expect(engine.note(.down, now: early) == .switched(to: b, from: a))
        #expect(engine.note(.down, now: early) == .switched(to: a, from: b))
        // 過了恢復時間:a、b 失敗後輪到 c。
        let late = now.addingTimeInterval(120)
        _ = engine.note(.down, now: late)
        #expect(engine.note(.down, now: late) == .switched(to: c, from: b))
    }

    @Test("全部不可用:回報 noneAvailable,不亂換")
    func noneAvailable() {
        var engine = ConnectionFailoverEngine(
            paths: [.init(id: a, isRelay: true), .init(id: b, isRelay: true)], enabled: true, allowsRelay: true, configuredCurrent: a, now: now)
        _ = engine.note(.unusable(.relayLimit(retryAfter: .seconds(3600))), now: now)
        #expect(engine.note(.unusable(.relayLimit(retryAfter: .seconds(3600))), now: now) == .noneAvailable)
    }

    // MARK: 身分

    @Test("身分不符的那組被擋下:不再被選到,繞回來與從頭試都不用")
    func identityMismatchBlocks() {
        var engine = makeEngine()
        #expect(engine.note(.unusable(.identityMismatch), now: now) == .switched(to: b, from: a))
        #expect(engine.skipped[a] == .identityMismatch)
        _ = engine.note(.down, now: now)
        // c 失敗後繞回:a 被擋,直接 b。
        #expect(engine.note(.down, now: now) == .switched(to: b, from: c))
        // 連線掉了從頭試也跳過 a。
        engine.note(.up, now: now)
        #expect(engine.noteConnectionLost(now: now) == .stay)
        #expect(engine.active == b)
    }

    @Test("只剩身分不符的路徑:不換路(noneAvailable)")
    func identityMismatchAlone() {
        var engine = ConnectionFailoverEngine(
            paths: [.init(id: a, isRelay: false), .init(id: b, isRelay: false)], enabled: true, allowsRelay: false, configuredCurrent: a, now: now)
        _ = engine.note(.unusable(.identityMismatch), now: now)
        #expect(engine.note(.unusable(.identityMismatch), now: now) == .noneAvailable)
    }

    @Test("備援不看主機身分:沒有任何已記下的身分也照優先序換路(J2)")
    func switchesWithoutAnyRecordedIdentity() {
        var engine = makeEngine()
        #expect(engine.note(.down, now: now) == .switched(to: b, from: a))
        #expect(engine.active == b)
    }

    // MARK: 連上過之後(不因單次失敗回切)

    // MARK: 全部連不上時的節流

    @Test("第一輪每組各試一次不等;繞回來之後等 5 秒起倍增、上限 60 秒;連上歸零")
    func switchDelayGrowsWhenEverythingFails() {
        var engine = ConnectionFailoverEngine(
            paths: [.init(id: a, isRelay: false), .init(id: b, isRelay: false)], enabled: true, allowsRelay: false, configuredCurrent: a, now: now)
        var delays: [Duration] = []
        for _ in 0..<7 {
            _ = engine.note(.down, now: now)
            delays.append(engine.switchDelay)
        }
        #expect(delays == [.zero, .seconds(5), .seconds(10), .seconds(20), .seconds(40), .seconds(60), .seconds(60)])
        engine.note(.up, now: now)
        #expect(engine.switchDelay == .zero)
    }

    @Test("兩組都連不上:換路次數隨時間受限(每次換路前要等 switchDelay,總等待遞增)")
    func totalWaitIsBoundedWhenEverythingFails() {
        var engine = ConnectionFailoverEngine(
            paths: [.init(id: a, isRelay: false), .init(id: b, isRelay: false)], enabled: true, allowsRelay: false, configuredCurrent: a, now: now)
        var elapsed: Duration = .zero
        var switches = 0
        // 假時鐘:每次換路先等 switchDelay;10 分鐘內最多換幾次。
        while elapsed < .seconds(600) {
            _ = engine.note(.down, now: now)
            switches += 1
            elapsed += engine.switchDelay
            if engine.switchDelay == .zero { elapsed += .seconds(15) }   // 沒等的那幾次,各自卡住 15 秒才換
        }
        #expect(switches <= 20, "10 分鐘內換了 \(switches) 次")
    }

    // MARK: 沒配對的組

    @Test("沒有權杖(未配對)的組不會被換過去")
    func unpairedPathsAreSkipped() {
        var engine = ConnectionFailoverEngine(
            paths: paths(), enabled: true, allowsRelay: false, configuredCurrent: a, now: now, unpairedPaths: [b])
        #expect(engine.skipped[b] == .needsPairing)
        #expect(engine.note(.down, now: now) == .switched(to: c, from: a))
    }

    @Test("連線時發現這組要配對:標成不可用並立刻換,不再回來")
    func needsPairingFailureSkipsImmediately() {
        var engine = makeEngine()
        #expect(engine.note(.unusable(.needsPairing), now: now) == .switched(to: b, from: a))
        #expect(engine.skipped[a] == .needsPairing)
        _ = engine.note(.down, now: now)
        _ = engine.note(.down, now: now)
        #expect(engine.active != a)
    }

    // MARK: 手動切回

    @Test("切回:從優先序第一組重來")
    func switchBack() {
        var engine = makeEngine()
        _ = engine.note(.down, now: now)
        #expect(engine.active == b)
        #expect(engine.switchBack(now: now) == .switched(to: a, from: b))
        #expect(engine.active == a)
        #expect(!engine.isFailedOver)
    }

    @Test("備援中:active 不是第一個可用的那組才算")
    func isFailedOver() {
        var engine = makeEngine()
        #expect(!engine.isFailedOver)
        _ = engine.note(.down, now: now)
        #expect(engine.isFailedOver)
        #expect(engine.preferred == a)
    }
}
