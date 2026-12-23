import Testing
@testable import PurrdrCore

@Suite struct ChatListScrollAnchorTests {
    typealias Row = ChatListLayoutMath.RowFrame

    @Test("頂端的「更早」列不能當錨,錨是第一個看得到的對話列")
    func skipsOlderRow() {
        let rows = [Row(id: ChatListRowPlan.olderID, minY: 0, maxY: 60), Row(id: "m1", minY: 72, maxY: 300), Row(id: "m2", minY: 312, maxY: 500)]
        let anchor = ChatListScrollAnchor.capture(rows: rows, visibleTop: 0, visibleBottom: 600, insetTop: 0)
        #expect(anchor == ChatListScrollAnchor(rowID: "m1", screenY: 72))
    }

    @Test("畫面上只有「更早」列(停在最頂端)時,錨是畫面下方最近的對話列")
    func fallsBackToRowBelowViewport() {
        let rows = [Row(id: ChatListRowPlan.olderID, minY: 0, maxY: 800), Row(id: "m1", minY: 812, maxY: 1500), Row(id: "m2", minY: 1512, maxY: 2000)]
        let anchor = ChatListScrollAnchor.capture(rows: rows, visibleTop: 0, visibleBottom: 700, insetTop: 0)
        #expect(anchor == ChatListScrollAnchor(rowID: "m1", screenY: 812))
    }

    @Test("只有固定列時沒有錨")
    func noAnchorableRows() {
        let rows = [Row(id: ChatListRowPlan.olderID, minY: 0, maxY: 60), Row(id: ChatListRowPlan.workingID, minY: 72, maxY: 100)]
        #expect(ChatListScrollAnchor.capture(rows: rows, visibleTop: 0, visibleBottom: 600, insetTop: 0) == nil)
    }

    @Test("錨記的是螢幕位置:量測時扣掉的上方 inset 之後變了,目標位移不受影響(#1097)", arguments: [0.0, 100, 206])
    func keepsScreenPosition(insetTop: Double) {
        let rows = [Row(id: "m1", minY: 1000, maxY: 1100)]
        let anchor = ChatListScrollAnchor.capture(rows: rows, visibleTop: 980, visibleBottom: 1600, insetTop: insetTop)
        #expect(anchor == ChatListScrollAnchor(rowID: "m1", screenY: 20 + insetTop))
        #expect(anchor?.targetOffset(newRowMinY: 5000) == 5000 - 20 - insetTop)
    }

    @Test("釘住期間重新量到不同距離,仍沿用最初的錨(補讀後列高分批量準)")
    func keepsPinnedAnchor() {
        var pin = ChatListAnchorPin()
        let first = ChatListScrollAnchor(rowID: "m1", screenY: -118)
        #expect(pin.resolve(candidate: first, at: 0, isPresent: { _ in true }) == first)
        let drifted = ChatListScrollAnchor(rowID: "m1", screenY: -83)
        #expect(pin.resolve(candidate: drifted, at: 0.3, isPresent: { _ in true }) == first)
        #expect(pin.restorable(rowID: "m1", at: 0.5) == first)
    }

    @Test("超過釘住時間、列不見了、跟隨最新或使用者碰過列表,就改用新的錨或不用")
    func releases() {
        let first = ChatListScrollAnchor(rowID: "m1", screenY: 10)
        let other = ChatListScrollAnchor(rowID: "m2", screenY: 20)
        var pin = ChatListAnchorPin()
        _ = pin.resolve(candidate: first, at: 0, isPresent: { _ in true })
        #expect(pin.resolve(candidate: other, at: 2, isPresent: { _ in true }) == other)
        #expect(pin.resolve(candidate: first, at: 2.1, isPresent: { $0 != "m2" }) == first)
        #expect(pin.resolve(candidate: nil, at: 2.2, isPresent: { _ in true }) == nil)
        _ = pin.resolve(candidate: first, at: 3, isPresent: { _ in true })
        pin.release()
        #expect(pin.restorable(rowID: "m1", at: 3.1) == nil)
        #expect(pin.resolve(candidate: other, at: 3.2, isPresent: { _ in true }) == other)
    }

    @Test("補讀的頁還在讀時,釘住的錨不因超過釘住時間而作廢(#1097)")
    func holdsPinWhileOlderPageLoads() {
        var pin = ChatListAnchorPin()
        let first = ChatListScrollAnchor(rowID: "m1", screenY: 725)
        _ = pin.resolve(candidate: first, at: 0, isPresent: { _ in true })
        let clamped = ChatListScrollAnchor(rowID: "m1", screenY: 50)
        #expect(pin.restorable(rowID: "m1", at: 3, holdsPin: true) == first)
        #expect(pin.resolve(candidate: clamped, at: 3, holdsPin: true, isPresent: { _ in true }) == first)
        // 沒有在讀頁時照舊過期。
        #expect(pin.resolve(candidate: clamped, at: 9, isPresent: { _ in true }) == clamped)
    }

    @Test("列 id 對不上或過時就不還原")
    func restorableRequiresMatch() {
        var pin = ChatListAnchorPin()
        let anchor = ChatListScrollAnchor(rowID: "m1", screenY: 10)
        _ = pin.resolve(candidate: anchor, at: 0, isPresent: { _ in true })
        #expect(pin.restorable(rowID: "m2", at: 0.1) == nil)
        #expect(pin.restorable(rowID: "m1", at: 1.5) == nil)
    }

    @Test("程式化捲動(跳到最新、搜尋命中、捲到頂)釋放釘住的錨:之後不再還原舊位置,新的量測生效")
    func programmaticScrollReleasesPin() {
        var pin = ChatListAnchorPin()
        let pinned = ChatListScrollAnchor(rowID: "m1", screenY: 10)
        let fresh = ChatListScrollAnchor(rowID: "m9", screenY: 30)
        _ = pin.resolve(candidate: pinned, at: 0, isPresent: { _ in true })
        #expect(pin.restorable(rowID: "m1", at: 0.1) == pinned)

        pin.releaseForProgrammaticScroll()

        #expect(pin.anchor == nil)
        #expect(pin.restorable(rowID: "m1", at: 0.2) == nil)
        // 釘住時間還沒過,但已釋放:不能再沿用舊的錨把畫面拉回原處。
        #expect(pin.resolve(candidate: fresh, at: 0.3, isPresent: { _ in true }) == fresh)
    }

    @Test("釘住的列被刪掉(換 session、修剪):改用刪除前量到的畫面位置,錨改指新列,位移連續")
    func deletedPinnedRowFallsBackToMeasuredAnchor() {
        var pin = ChatListAnchorPin()
        let pinned = ChatListScrollAnchor(rowID: "m1", screenY: -40)
        _ = pin.resolve(candidate: pinned, at: 0, isPresent: { _ in true })
        // candidate 是套用前從畫面量到的(含已補償的位移),所以接手後畫面位置不變。
        let measured = ChatListScrollAnchor(rowID: "m2", screenY: 12)
        let resolved = pin.resolve(candidate: measured, at: 0.2, isPresent: { $0 != "m1" })
        #expect(resolved == measured)
        #expect(pin.anchor == measured)
        #expect(pin.restorable(rowID: "m1", at: 0.3) == nil)
        #expect(pin.restorable(rowID: "m2", at: 0.3) == measured)
    }
}
