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
    func awayWhileMomentumScrolling() async {
        let host = FakeHost()
        let model = await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        #expect(!model.isAwayFromLatest)
        model.scroll(.up, rows: 10, column: 0, row: 0)
        #expect(model.isAwayFromLatest, "第一拍已送出,不必等慣性結束")
    }

    @MainActor
    @Test("Pane 終端機:回到最新送一則 page_key 往下、列數等於離開的列數,並清掉排隊中的捲動與按鈕")
    func jumpToLatestSendsOnePageKeyDown() async {
        let host = FakeHost()
        let model = await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.scroll(.up, rows: 3, column: 0, row: 0)
        let serialBefore = model.inputSerial
        model.jumpToLatest()
        #expect(!model.isAwayFromLatest)
        #expect(!model.hidesNavigationBar)
        #expect(model.inputSerial > serialBefore, "停掉放手後的慣性捲動")
        await PaneTerminalModelTests.waitForSentinel(host, model)
        let lines = await PaneTerminalModelTests.sentLines(host)
        let jumps = lines.filter { $0["type"] as? String == "terminal.scroll" && $0["source"] as? String == "page_key" }
        #expect(jumps.count == 1)
        #expect(jumps.first?["direction"] as? String == "down")
        #expect(jumps.first?["lines"] as? Int == 3)
    }

    @MainActor
    @Test("Pane 終端機:本來就在最新時回到最新什麼都不送")
    func jumpWhenAtLatestSendsNothing() async {
        let host = FakeHost()
        let model = await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.jumpToLatest()
        await PaneTerminalModelTests.waitForSentinel(host, model)
        let lines = await PaneTerminalModelTests.sentLines(host)
        #expect(lines.filter { $0["type"] as? String == "terminal.scroll" }.isEmpty)
    }

    @MainActor
    @Test("Pane 終端機:打字、貼上回到最新後按鈕消失")
    func typingAndPasteReturnToLatest() async {
        let host = FakeHost()
        let model = await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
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
    func alternateScreenHidesButton() async {
        let host = FakeHost()
        let model = await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.setProgramHandlesScroll(true)
        model.scroll(.up, rows: 3, column: 0, row: 0)
        #expect(!model.isAwayFromLatest)
    }
}
