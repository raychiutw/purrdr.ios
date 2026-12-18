import Testing
@testable import PurrdrAgentFeatures

/// 事件觸發讀取的合併規則(狀態列跟著終端機 frame,ADR-0037):決定性,不靠時間。
@Suite("事件觸發讀取的合併")
struct ReadCoalescerTests {
    @Test("沒有事件就不讀")
    func noEventNoRead() {
        var coalescer = ReadCoalescer()
        let trailing = coalescer.finished()
        #expect(!trailing)
    }

    @Test("第一個事件開始讀;讀完沒有新事件就結束,下一個事件再開始一次")
    func singleEvent() {
        var coalescer = ReadCoalescer()
        let first = coalescer.eventArrived()
        let trailing = coalescer.finished()
        let next = coalescer.eventArrived()
        #expect(first)
        #expect(!trailing)
        #expect(next)
    }

    @Test("在途期間的事件突發:只記一次尾端讀取,所以突發共送一次加一次尾端")
    func burstIsOneReadPlusOneTrailing() {
        var coalescer = ReadCoalescer()
        var started = 0
        for _ in 0..<6 {
            let starts = coalescer.eventArrived()
            if starts { started += 1 }
        }
        #expect(started == 1)
        let trailing = coalescer.finished()  // 尾端讀取
        if trailing { started += 1 }
        let more = coalescer.finished()  // 尾端讀取期間沒有新事件就結束
        #expect(trailing)
        #expect(!more)
        #expect(started == 2)
    }

    @Test("reset(離開畫面、換連線)後不補尾端讀取,新事件重新開始")
    func resetDropsTrailing() {
        var coalescer = ReadCoalescer()
        let first = coalescer.eventArrived()
        let merged = coalescer.eventArrived()
        coalescer.reset()
        let trailing = coalescer.finished()
        let restarted = coalescer.eventArrived()
        #expect(first)
        #expect(!merged)
        #expect(!trailing)
        #expect(restarted)
    }
}
