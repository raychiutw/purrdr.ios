import PurrdrCore
import Testing

/// 寬畫面跟著游標捲的規則(#1607):使用者自己平移後暫停,打字或貼上恢復。
@Suite("終端機游標跟隨")
struct TerminalCursorFollowTests {
    static let first = TerminalCursorFollow.Target(column: 10, row: 3, width: 390, height: 600)
    static let moved = TerminalCursorFollow.Target(column: 100, row: 3, width: 390, height: 600)

    static func reveals(_ follow: inout TerminalCursorFollow, _ targets: [TerminalCursorFollow.Target]) -> [Bool] {
        targets.map { follow.shouldReveal($0) }
    }

    @Test("游標或可視範圍變了才捲一次")
    func revealsOnlyChanges() {
        var follow = TerminalCursorFollow()

        let results = Self.reveals(&follow, [Self.first, Self.first, Self.moved])

        #expect(results == [true, false, true])
    }

    @Test("使用者平移後暫停,游標再動也不拉回;打字或貼上後恢復,即使游標沒動")
    func pausesUntilInput() {
        var follow = TerminalCursorFollow()
        _ = follow.shouldReveal(Self.first)

        follow.userPanned()
        let paused = follow.shouldReveal(Self.moved)
        follow.userTyped()
        let resumed = follow.shouldReveal(Self.first) // 與暫停前捲過的同一個位置:游標沒動也要捲回

        #expect(!paused)
        #expect(resumed)
    }
}
