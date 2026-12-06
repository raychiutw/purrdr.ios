import Foundation
import PurrdrAgentFeatures
import Testing

/// 點進聊天的準備狀態機(#941、spec #940 選 B):手動推進的時間,不讀時鐘、不碰主機。
@Suite("點進聊天的準備狀態")
struct OpenPrepareTests {
    /// 手動推進的時鐘。
    struct Clock {
        var now = Date(timeIntervalSince1970: 2_000_000)
        mutating func advance(_ ms: Int) { now.addTimeInterval(Double(ms) / 1000) }
    }

    static func started(_ clock: Clock, timeout: Duration = OpenPrepare.defaultHostTimeout) -> OpenPrepare {
        var p = OpenPrepare(hostTimeout: timeout)
        p.apply(.started, at: clock.now)
        return p
    }

    @Test("剛開始是準備中、骨架")
    func startsPreparing() {
        let c = Clock()
        let p = Self.started(c)
        #expect(p.phase == .preparing)
        #expect(p.showsSkeleton)
    }

    @Test("主機先到:快取排版好後,主機內容一次渲染(超過最短顯示時間)")
    func hostFirst() {
        var c = Clock()
        var p = Self.started(c)
        c.advance(200)
        p.apply(.hostArrived, at: c.now)
        #expect(p.phase == .preparing)  // 還在等快取排版
        c.advance(10)
        p.apply(.cacheLoaded(hasContent: true), at: c.now)
        #expect(p.phase == .ready(.hostContent))
    }

    @Test("快取先到:等主機,主機在上限前到就用主機內容")
    func cacheFirst() {
        var c = Clock()
        var p = Self.started(c)
        c.advance(200)
        p.apply(.cacheLoaded(hasContent: true), at: c.now)
        #expect(p.phase == .preparing)
        c.advance(500)
        p.apply(.hostArrived, at: c.now)
        #expect(p.phase == .ready(.hostContent))
    }

    @Test("主機逾時:上限一到就用快取渲染,之後主機回來不再改變")
    func hostTimeout() {
        var c = Clock()
        var p = Self.started(c)
        c.advance(100)
        p.apply(.cacheLoaded(hasContent: true), at: c.now)
        c.advance(899)
        p.apply(.tick, at: c.now)
        #expect(p.phase == .preparing)
        #expect(p.nextWake == Date(timeIntervalSince1970: 2_000_001))
        c.advance(1)
        p.apply(.tick, at: c.now)
        #expect(p.phase == .ready(.cacheTimedOut))
        c.advance(300)
        p.apply(.hostArrived, at: c.now)
        #expect(p.phase == .ready(.cacheTimedOut))
        #expect(p.nextWake == nil)
    }

    @Test("沒快取:骨架等主機,逾時仍是骨架(標示偏慢),主機到了就渲染")
    func noCache() {
        var c = Clock()
        var p = Self.started(c)
        c.advance(20)
        p.apply(.cacheLoaded(hasContent: false), at: c.now)
        c.advance(1500)
        p.apply(.tick, at: c.now)
        #expect(p.phase == .preparing)
        #expect(p.isSlow)
        #expect(p.showsSkeleton)
        p.apply(.hostArrived, at: c.now)
        #expect(p.phase == .ready(.hostContent))
    }

    @Test("主機失敗有快取:不等上限,立刻用快取(仍守最短顯示時間)")
    func hostFailedWithCache() {
        var c = Clock()
        var p = Self.started(c)
        c.advance(160)
        p.apply(.cacheLoaded(hasContent: true), at: c.now)
        c.advance(10)
        p.apply(.hostFailed, at: c.now)
        #expect(p.phase == .ready(.cacheHostFailed))
    }

    @Test("主機失敗沒快取:停在失敗(骨架加錯誤與重試),不渲染空畫面")
    func hostFailedNoCache() {
        var c = Clock()
        var p = Self.started(c)
        c.advance(300)
        p.apply(.cacheLoaded(hasContent: false), at: c.now)
        p.apply(.hostFailed, at: c.now)
        #expect(p.phase == .failed)
        #expect(p.showsSkeleton)
        // 重試成功
        p.apply(.hostArrived, at: c.now)
        #expect(p.phase == .ready(.hostContent))
    }

    @Test("最短顯示時間:太快備妥也要撐到 150 ms,期間 nextWake 指向那一刻")
    func minimumDisplay() {
        var c = Clock()
        var p = Self.started(c)
        c.advance(1)
        p.apply(.cacheLoaded(hasContent: true), at: c.now)
        c.advance(1)
        p.apply(.hostArrived, at: c.now)
        #expect(p.phase == .preparing)
        #expect(p.showsSkeleton)
        #expect(p.nextWake == Date(timeIntervalSince1970: 2_000_000.150))
        c.advance(147)
        p.apply(.tick, at: c.now)
        #expect(p.phase == .preparing)
        c.advance(1)
        p.apply(.tick, at: c.now)
        #expect(p.phase == .ready(.hostContent))
    }

    @Test("上限可調")
    func customTimeout() {
        var c = Clock()
        var p = Self.started(c, timeout: .milliseconds(300))
        p.apply(.cacheLoaded(hasContent: true), at: c.now)
        c.advance(300)
        p.apply(.tick, at: c.now)
        #expect(p.phase == .ready(.cacheTimedOut))
    }

    @Test("沒有 started 前的事件不改變狀態")
    func ignoresBeforeStart() {
        let c = Clock()
        var p = OpenPrepare()
        p.apply(.hostArrived, at: c.now)
        #expect(p.phase == .preparing)
    }

    @Test("工具列進度指示:超過約 0.4 秒仍在準備才出現,之前不出現(避免短載入閃一下)")
    func progressAppearsAfterDelay() {
        var c = Clock()
        var p = Self.started(c)
        c.advance(300)
        p.apply(.tick, at: c.now)
        #expect(p.showsProgress == false)
        c.advance(100)
        p.apply(.tick, at: c.now)
        #expect(p.showsProgress)
    }

    @Test("進度指示:準備好就消失;很快完成從頭到尾不出現;nextWake 會排到 0.4 秒")
    func progressGoesWhenReady() {
        var c = Clock()
        var fast = Self.started(c)
        c.advance(200)
        fast.apply(.cacheLoaded(hasContent: true), at: c.now)
        fast.apply(.hostArrived, at: c.now)
        #expect(fast.phase == .ready(.hostContent))
        #expect(fast.showsProgress == false)

        var slow = Self.started(Clock())
        #expect(slow.nextWake == Clock().now.addingTimeInterval(0.4))
        var c2 = Clock()
        c2.advance(500)
        slow.apply(.tick, at: c2.now)
        #expect(slow.showsProgress)
        slow.apply(.cacheLoaded(hasContent: true), at: c2.now)
        slow.apply(.hostArrived, at: c2.now)
        #expect(slow.phase == .ready(.hostContent))
        #expect(slow.showsProgress == false)
    }
}
