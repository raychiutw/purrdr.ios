/// 「事件觸發的讀取」的合併規則(純值,可決定性測試):single-flight(同時只有一個在途),
/// 在途期間又來的事件只記成「一次尾端讀取」,讀完才補;沒有事件就不讀。
///
/// 用法:事件到達呼叫 `eventArrived()`,回 `true` 才開始讀;讀完呼叫 `finished()`,回 `true` 表示在途期間
/// 又來過事件,要再讀一次(尾端讀取)。`cancel()` 之後(離開畫面、換連線)事件不再觸發讀取。
package struct ReadCoalescer: Equatable, Sendable {
    private var isReading = false
    private var hasTrailing = false

    package init() {}

    /// 事件到達:現在沒有在讀就回 `true`(呼叫端開始讀);在讀就記一次尾端讀取、回 `false`。
    package mutating func eventArrived() -> Bool {
        if isReading {
            hasTrailing = true
            return false
        }
        isReading = true
        return true
    }

    /// 一次讀取結束:有尾端讀取就回 `true`(仍視為在讀,呼叫端接著再讀一次);否則回 `false`。
    package mutating func finished() -> Bool {
        if hasTrailing {
            hasTrailing = false
            return true
        }
        isReading = false
        return false
    }

    /// 清掉狀態(離開畫面、換連線):在途的讀取結束後不會補尾端讀取。
    package mutating func reset() {
        isReading = false
        hasTrailing = false
    }
}
