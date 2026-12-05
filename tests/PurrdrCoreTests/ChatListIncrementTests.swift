import Foundation
import PurrdrCore
import Testing

/// 聊天列表吃有序增量(#765):上一版列 id 到這一版之間依序的刪除與插入,套用後與這一版完全一致。
@Suite("聊天列表的有序增量")
struct ChatListIncrementTests {
    @Test("接在最後面:只有一筆插入,接在原本最後一列後面")
    func appendIsOneInsertAfterLastRow() {
        let increment = ChatListIncrement.between(previous: ["older", "a", "b"], current: ["older", "a", "b", "c", "d"], changedIDs: [])
        #expect(increment.operations == [.insert(["c", "d"], after: "b")])
        #expect(increment.applied(to: ["older", "a", "b"]) == ["older", "a", "b", "c", "d"])
    }

    @Test("往上補舊訊息:插在頂端固定列後面,既有的列不刪不插")
    func prependInsertsAfterOlderRow() {
        let increment = ChatListIncrement.between(previous: ["older", "c", "d"], current: ["older", "a", "b", "c", "d"], changedIDs: [])
        #expect(increment.operations == [.insert(["a", "b"], after: "older")])
    }

    @Test("插在最前面:沒有前一列")
    func insertAtBeginningHasNoPredecessor() {
        let increment = ChatListIncrement.between(previous: ["c"], current: ["a", "b", "c"], changedIDs: [])
        #expect(increment.operations == [.insert(["a", "b"], after: nil)])
        #expect(increment.applied(to: ["c"]) == ["a", "b", "c"])
    }

    @Test("移除與原地更新:刪掉不在的列,內容變了的既有列要重畫")
    func removalAndReconfigure() {
        let increment = ChatListIncrement.between(
            previous: ["older", "a", "working"], current: ["older", "a"], changedIDs: ["a"])
        #expect(increment.operations == [.delete(["working"])])
        #expect(increment.reconfiguredIDs == ["a"])
    }

    @Test("搬了位置的列(離開分隔線換錨點)先刪再插回,不另外重畫")
    func movedRowIsDeletedAndReinserted() {
        let previous = ["older", "away", "a", "b", "c"]
        let current = ["older", "a", "b", "away", "c"]
        let increment = ChatListIncrement.between(previous: previous, current: current, changedIDs: ["away", "b"])
        #expect(increment.operations == [.delete(["away"]), .insert(["away"], after: "b")])
        #expect(increment.reconfiguredIDs == ["b"])
        #expect(increment.applied(to: previous) == current)
    }

    @Test("空到有、有到空")
    func emptyTransitions() {
        #expect(ChatListIncrement.between(previous: [], current: ["older", "a"], changedIDs: []).operations == [.insert(["older", "a"], after: nil)])
        #expect(ChatListIncrement.between(previous: ["older", "a"], current: [], changedIDs: ["a"]).operations == [.delete(["older", "a"])])
        #expect(ChatListIncrement.between(previous: ["a"], current: ["a"], changedIDs: []).operations.isEmpty)
    }

    @Test("任意前後兩版:依序套用後與這一版一致,而且不刪沒動的列", arguments: 0..<200)
    func randomSequencesRoundTrip(seed: Int) {
        var generator = SeededGenerator(seed: UInt64(seed + 1))
        let pool = (0..<12).map { "r\($0)" }
        let previous = Array(pool.shuffled(using: &generator).prefix(Int.random(in: 0...12, using: &generator)))
        let current = Array(pool.shuffled(using: &generator).prefix(Int.random(in: 0...12, using: &generator)))
        let increment = ChatListIncrement.between(previous: previous, current: current, changedIDs: current)
        #expect(increment.applied(to: previous) == current, "previous=\(previous) current=\(current) ops=\(increment.operations)")
        let deleted = Set(increment.operations.flatMap { operation -> [String] in
            if case .delete(let ids) = operation { ids } else { [] }
        })
        let kept = previous.filter { current.contains($0) }
        let untouched = kept.filter { !deleted.contains($0) }
        #expect(Set(increment.reconfiguredIDs) == Set(untouched))
        // 沒刪的列在兩版中順序相同,才能原地保留。
        #expect(untouched == current.filter { untouched.contains($0) })
    }
}

/// 可重現的亂數(測試用 xorshift)。
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
