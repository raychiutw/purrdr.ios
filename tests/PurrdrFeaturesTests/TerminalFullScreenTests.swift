import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 終端機全螢幕(#920):頂列副標題的內容規則,與往上捲隱藏導覽列的狀態。
@Suite("終端機全螢幕:副標題與導覽列隱藏")
struct TerminalFullScreenTests {
    @Test("工作中的副標題是「Working · 經過時間」")
    func workingSubtitleHasElapsed() {
        #expect(TerminalAgentSubtitle.text(status: .working, workingSeconds: 103) == "Working · 1m 43s")
        #expect(TerminalAgentSubtitle.text(status: .working, workingSeconds: 7) == "Working · 7s")
        #expect(TerminalAgentSubtitle.text(status: .working, workingSeconds: nil) == "Working")
    }

    @Test("其他 Agent 狀態只有狀態文字,不帶經過時間")
    func otherStatusesHaveNoElapsed() {
        #expect(TerminalAgentSubtitle.text(status: .needsYou, workingSeconds: 50) == "Needs You")
        #expect(TerminalAgentSubtitle.text(status: .done, workingSeconds: 50) == "Done")
        #expect(TerminalAgentSubtitle.text(status: .online, workingSeconds: nil) == "Idle")
        #expect(TerminalAgentSubtitle.text(status: .offline, workingSeconds: nil) == "Offline")
    }

    @Test("往上捲離開最底就隱藏導覽列,捲回最底恢復")
    func hidesWhenScrolledUpAndRestoresAtBottom() {
        var chrome = TerminalChromeState()
        #expect(!chrome.hidesNavigationBar)
        chrome.scrolled(.up, rows: 3)
        #expect(chrome.hidesNavigationBar)
        chrome.scrolled(.down, rows: 2)
        #expect(chrome.hidesNavigationBar)
        chrome.scrolled(.down, rows: 5)
        #expect(!chrome.hidesNavigationBar)
    }

    @Test("點一下恢復導覽列,再往上捲又隱藏")
    func tapRevealsUntilNextScrollUp() {
        var chrome = TerminalChromeState()
        chrome.scrolled(.up, rows: 4)
        chrome.tapped()
        #expect(!chrome.hidesNavigationBar)
        chrome.scrolled(.up, rows: 1)
        #expect(chrome.hidesNavigationBar)
    }

    @Test("打字或按鍵回到最新,導覽列恢復")
    func inputReturnsToBottom() {
        var chrome = TerminalChromeState()
        chrome.scrolled(.up, rows: 4)
        chrome.returnedToBottom()
        #expect(!chrome.hidesNavigationBar)
    }

    @MainActor
    @Test("Pane 終端機:捲動隱藏導覽列,點一下恢復")
    func paneModelTracksChrome() {
        let model = PaneTerminalModelTests.makeModel(FakeHost())
        #expect(!model.hidesNavigationBar)
        model.noteScrolled(.up, rows: 2)
        #expect(model.hidesNavigationBar)
        model.revealNavigationBar()
        #expect(!model.hidesNavigationBar)
    }
}
