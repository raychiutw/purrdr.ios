import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 終端機「回到最新」按鈕(#922):是否離開最新的規則(純值)與 Pane 終端機 model 的接線。
@Suite("終端機:回到最新")
struct TerminalBackToLatestTests {
    @Test("一開始在最新,不顯示按鈕")
    func startsAtLatest() {
        #expect(!TerminalChromeState().isAwayFromLatest)
    }

    @Test("往上捲任何一列就離開最新;往下捲回同樣列數才回到最新")
    func awayAfterScrollUpUntilScrolledBack() {
        var chrome = TerminalChromeState()
        chrome.scrolled(.up, rows: 3)
        #expect(chrome.isAwayFromLatest)
        chrome.scrolled(.down, rows: 2)
        #expect(chrome.isAwayFromLatest)
        chrome.scrolled(.down, rows: 1)
        #expect(!chrome.isAwayFromLatest)
    }

    @Test("往下多捲不會變成負數:之後往上一列仍算離開")
    func overScrollDownDoesNotGoNegative() {
        var chrome = TerminalChromeState()
        chrome.scrolled(.down, rows: 5)
        chrome.scrolled(.up, rows: 1)
        #expect(chrome.isAwayFromLatest)
    }

    @Test("點一下恢復導覽列不代表回到最新:按鈕仍在")
    func tapRevealDoesNotReturnToLatest() {
        var chrome = TerminalChromeState()
        chrome.scrolled(.up, rows: 4)
        chrome.tapped()
        #expect(chrome.isAwayFromLatest)
    }

    @Test("打字或貼上(returnedToBottom)回到最新")
    func inputReturnsToLatest() {
        var chrome = TerminalChromeState()
        chrome.scrolled(.up, rows: 4)
        chrome.returnedToBottom()
        #expect(!chrome.isAwayFromLatest)
    }

    @Test("alternate screen 程式(vim、less)自己處理捲動:不算離開最新,也不隱藏導覽列")
    func programHandledScrollNeverAway() {
        var chrome = TerminalChromeState()
        chrome.setProgramHandlesScroll(true)
        chrome.scrolled(.up, rows: 8)
        #expect(!chrome.isAwayFromLatest)
        #expect(!chrome.hidesNavigationBar)
    }

    @Test("進入 alternate screen 時清掉先前累計的位移;離開後從 0 重新算")
    func enteringProgramScreenClearsOffset() {
        var chrome = TerminalChromeState()
        chrome.scrolled(.up, rows: 8)
        chrome.setProgramHandlesScroll(true)
        #expect(!chrome.isAwayFromLatest)
        chrome.setProgramHandlesScroll(false)
        #expect(!chrome.isAwayFromLatest)
        chrome.scrolled(.up, rows: 1)
        #expect(chrome.isAwayFromLatest)
    }

    // MARK: - model

    @MainActor
    @Test("Pane 終端機:慣性捲動中(連續排入、尚未送完)只要有列送出就顯示按鈕")
    func awayWhileMomentumScrolling() async throws {
        let host = FakeHostConnection()
        let model = try await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        #expect(!model.isAwayFromLatest)
        model.scroll(.up, rows: 10, column: 0, row: 0)
        #expect(model.isAwayFromLatest, "第一拍已送出,不必等慣性結束")
    }

    @MainActor
    @Test("Pane 終端機:回到最新送一則 page_key 往下、列數不小於下限(不信位移),並清掉排隊中的捲動與按鈕")
    func jumpToLatestSendsOnePageKeyDown() async throws {
        let host = FakeHostConnection()
        let model = try await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.scroll(.up, rows: 3, column: 0, row: 0)
        let serialBefore = model.inputSerial
        model.jumpToLatest()
        #expect(!model.isAwayFromLatest)
        #expect(!model.hidesNavigationBar)
        #expect(model.inputSerial > serialBefore, "停掉放手後的慣性捲動")
        try await PaneTerminalModelTests.waitForSentinel(host, model)
        let scrolls = await PaneTerminalModelTests.sentScrollInputs(host)
        let jumps = scrolls.filter { $0.source == .pageKey }
        #expect(jumps.count == 1)
        #expect(jumps.first?.direction == .down)
        // herdr 滾輪一次可能不只捲 1 列,位移會偏小:送夠大的列數由 herdr 夾在最底,不依賴位移的精確度。
        #expect((jumps.first?.lines ?? 0) >= PaneTerminalModel.jumpToLatestMinimumLines)
    }

    @MainActor
    @Test("Pane 終端機:本來就在最新時回到最新什麼都不送")
    func jumpWhenAtLatestSendsNothing() async throws {
        let host = FakeHostConnection()
        let model = try await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.jumpToLatest()
        try await PaneTerminalModelTests.waitForSentinel(host, model)
        let scrolls = await PaneTerminalModelTests.sentScrollInputs(host)
        #expect(scrolls.isEmpty)
    }

    @MainActor
    @Test("Pane 終端機:打字、貼上回到最新後按鈕消失")
    func typingAndPasteReturnToLatest() async throws {
        let host = FakeHostConnection()
        let model = try await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.scroll(.up, rows: 2, column: 0, row: 0)
        #expect(model.isAwayFromLatest)
        model.type(Data("a".utf8))
        #expect(!model.isAwayFromLatest)
        model.scroll(.up, rows: 2, column: 0, row: 0)
        model.flushScroll()
        #expect(model.isAwayFromLatest)
        model.paste("x")
        #expect(!model.isAwayFromLatest)
    }

    @MainActor
    @Test("Pane 終端機:畫面回報進入 alternate screen 後,捲動不顯示按鈕")
    func alternateScreenHidesButton() async throws {
        let host = FakeHostConnection()
        let model = try await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.setProgramHandlesScroll(true)
        model.scroll(.up, rows: 3, column: 0, row: 0)
        #expect(!model.isAwayFromLatest)
    }

    @MainActor
    @Test("Pane 終端機:位移算少時(herdr 一次捲多列)回到最新仍送夠大的列數")
    func jumpSendsEnoughLinesEvenWhenOffsetUndercounts() async throws {
        let host = FakeHostConnection()
        let model = try await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.scroll(.up, rows: 1, column: 0, row: 0)  // 位移只記 1 列
        model.jumpToLatest()
        try await PaneTerminalModelTests.waitForSentinel(host, model)
        let scrolls = await PaneTerminalModelTests.sentScrollInputs(host)
        let jump = scrolls.first { $0.source == .pageKey }
        #expect((jump?.lines ?? 0) >= 1000)
    }

    @MainActor
    @Test("Pane 終端機:實體鍵盤 Page Up 也算離開最新;Page Down 同列數回到最新")
    func pageKeyScrollCountsAsAway() async throws {
        let host = FakeHostConnection()
        let model = try await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.scrollPage(.up, rows: 12)
        #expect(model.isAwayFromLatest)
        #expect(model.hidesNavigationBar)
        model.scrollPage(.down, rows: 12)
        #expect(!model.isAwayFromLatest)
    }

    @MainActor
    @Test("Pane 終端機:輸出交給畫面的回呼在主執行緒(畫面在回呼裡回報 alternate screen、改 model 狀態)")
    func rendererRunsOnMainThread() async throws {
        let host = FakeHostConnection()
        let model = try await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        var threads: [Bool] = []
        model.attach { _ in threads.append(Thread.isMainThread) }
        model.type(Data("x".utf8))
        try await PaneTerminalModelTests.waitForSentinel(host, model)
        #expect(!threads.isEmpty, "沒有輸出送進回呼,測不出執行緒")
        #expect(threads.allSatisfy { $0 })
    }

    @Test("捲動位置:alternate screen 時不累計,離開後重新算(從導覽列狀態拆出的型別)")
    func scrollPositionStandalone() {
        var position = TerminalScrollPosition()
        position.scrolled(.up, rows: 2)
        #expect(position.isAwayFromLatest)
        position.setProgramHandlesScroll(true)
        position.scrolled(.up, rows: 5)
        #expect(!position.isAwayFromLatest)
        position.setProgramHandlesScroll(false)
        position.scrolled(.up, rows: 1)
        #expect(position.offsetRows == 1)
        position.returnedToLatest()
        #expect(!position.isAwayFromLatest)
    }
}
