import Testing
@testable import PurrdrAgentFeatures

/// 事件觸發讀取的合併規則(狀態列跟著終端機 frame,ADR-0037):決定性,不靠時間。
@Suite("事件觸發讀取的合併")
struct ReadCoalescerTests {
    @Test("沒有事件就不讀")
    func noEventNoRead() {
        var coalescer = ReadCoalescer()
        #expect(!coalescer.finished())
    }

    @Test("第一個事件開始讀;讀完沒有新事件就結束")
    func singleEvent() {
        var coalescer = ReadCoalescer()
        #expect(coalescer.eventArrived())
        #expect(!coalescer.finished())
        // 讀完之後下一個事件再開始一次。
        #expect(coalescer.eventArrived())
    }

    @Test("在途期間的事件突發:只記一次尾端讀取,所以突發共送一次加一次尾端")
    func burstIsOneReadPlusOneTrailing() {
        var coalescer = ReadCoalescer()
        var started = 0
        if coalescer.eventArrived() { started += 1 }
        for _ in 0..<5 where coalescer.eventArrived() { started += 1 }
        #expect(started == 1)
        #expect(coalescer.finished())  // 尾端讀取
        started += 1
        #expect(!coalescer.finished())  // 尾端讀取期間沒有新事件就結束
        #expect(started == 2)
    }

    @Test("reset(離開畫面、換連線)後不補尾端讀取,新事件重新開始")
    func resetDropsTrailing() {
        var coalescer = ReadCoalescer()
        #expect(coalescer.eventArrived())
        #expect(!coalescer.eventArrived())
        coalescer.reset()
        #expect(!coalescer.finished())
        #expect(coalescer.eventArrived())
    }
}
