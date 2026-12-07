import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 終端機全螢幕(#920):頂列副標題的內容規則,與往上捲隱藏導覽列的狀態。
@Suite("終端機全螢幕:副標題與導覽列隱藏")
struct TerminalFullScreenTests {
    private func header(_ status: ConversationHeader.Status) -> ConversationHeader {
        ConversationHeader(title: "ledger", status: status, segments: [])
    }

    @Test("工作中的副標題是「Working · 經過時間」")
    func workingSubtitleHasElapsed() {
        #expect(TerminalAgentSubtitle.text(header: header(.working), workingSeconds: 103) == "Working · 1m 43s")
        #expect(TerminalAgentSubtitle.text(header: header(.working), workingSeconds: 7) == "Working · 7s")
        #expect(TerminalAgentSubtitle.text(header: header(.working), workingSeconds: nil) == "Working")
    }

    @Test("狀態字與列表、聊天標題列同一個來源(AgentStatus.title)")
    func statusWordsComeFromAgentStatusTitle() {
        for status in [AgentStatus.blocked, .done, .idle] {
            let header = ConversationHeader(agent: nil, title: "x", status: status, isOffline: false, hostName: nil)
            #expect(TerminalAgentSubtitle.text(header: header, workingSeconds: 50) == String(localized: status.title))
        }
    }

    @Test("其他 Agent 狀態只有狀態文字,不帶經過時間")
    func otherStatusesHaveNoElapsed() {
        #expect(TerminalAgentSubtitle.text(header: header(.needsYou), workingSeconds: 50) == "Needs You")
        #expect(TerminalAgentSubtitle.text(header: header(.done), workingSeconds: 50) == "Done")
        #expect(TerminalAgentSubtitle.text(header: header(.online), workingSeconds: nil) == "Idle")
        #expect(TerminalAgentSubtitle.text(header: header(.offline), workingSeconds: nil) == "Offline")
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
    @Test("Pane 終端機:實際送出的捲動才計入最底;往上排 10 列只送出 3 列,再往下 3 列就回到最底")
    func chromeCountsOnlyScrollsActuallySent() async {
        let host = FakeHostConnection()
        let clock = PaneTerminalModelTests.ScrollClock()
        let model = await PaneTerminalModelTests.connectedForScroll(host, clock: clock)
        #expect(!model.hidesNavigationBar)

        model.scroll(.up, rows: 10, column: 0, row: 0)
        await PaneTerminalModelTests.eventually { await PaneTerminalModelTests.sentScrollInputs(host).filter { $0.direction == .up }.count == 3 }
        #expect(model.hidesNavigationBar, "往上送出 3 列,離開最底")

        // 換方向:排隊中沒送出的 7 列被丟掉,不該還記在位移裡。
        model.scroll(.down, rows: 3, column: 0, row: 0)
        model.flushScroll()
        await PaneTerminalModelTests.eventually { await PaneTerminalModelTests.sentScrollInputs(host).filter { $0.direction == .down }.count == 3 }
        #expect(!model.hidesNavigationBar, "實際上 3 列上、3 列下,已回到最底")
    }

    @MainActor
    @Test("Pane 終端機:點一下恢復導覽列;打字回到最底")
    func paneModelRevealAndInput() async {
        let host = FakeHostConnection()
        let model = await PaneTerminalModelTests.connectedForScroll(host, clock: PaneTerminalModelTests.ScrollClock())
        model.scroll(.up, rows: 2, column: 0, row: 0)
        await PaneTerminalModelTests.eventually { model.hidesNavigationBar }
        model.revealNavigationBar()
        #expect(!model.hidesNavigationBar)
        model.scroll(.up, rows: 1, column: 0, row: 0)
        model.flushScroll()
        await PaneTerminalModelTests.eventually { model.hidesNavigationBar }
        model.type(Data("a".utf8))
        #expect(!model.hidesNavigationBar, "打字回到最新")
    }
}
