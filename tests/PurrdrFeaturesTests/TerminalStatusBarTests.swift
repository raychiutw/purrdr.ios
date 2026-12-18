import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 終端機的 Claude Code 狀態列(#931、ADR-0037):狀態列由主機判讀(`pane.screen_state` 的 status_bar),
/// 假主機只送結構化欄位;展開狀態只在進入畫面時重置。
@Suite("終端機:狀態列收起")
struct TerminalStatusBarTests {
    @MainActor
    static func model(_ connection: FakeHostConnection) -> PaneTerminalModel {
        PaneTerminalModelTests.makeModel(connection)
    }

    @MainActor
    @Test("主機判讀到狀態列:原樣保留逐行內容與摘要,沒有警告")
    func appliesReportedStatusBar() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        let model = Self.model(connection)
        #expect(model.statusBar == nil)

        await model.refreshStatusBar()

        #expect(model.statusBar?.lines == ReportedStatusBar.sample.lines)
        #expect(model.statusBar?.summary == "5h 28% · 7d 12% · ctx 41%")
        #expect(model.statusBar?.hasWarning == false)
        #expect(await connection.screenStateReads.map(\.want) == [[.statusBar]])
    }

    @MainActor
    @Test("進入畫面時收起;點摘要展開、再點收起")
    func expandAndCollapse() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        let model = Self.model(connection)
        await model.refreshStatusBar()
        #expect(!model.isStatusBarExpanded)
        model.toggleStatusBar()
        #expect(model.isStatusBarExpanded)
        model.toggleStatusBar()
        #expect(!model.isStatusBarExpanded)
    }

    @MainActor
    @Test("離開畫面(hangUp)再回來,狀態列是收起的")
    func leavingCollapses() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        let model = Self.model(connection)
        await model.refreshStatusBar()
        model.toggleStatusBar()
        model.hangUp()
        #expect(!model.isStatusBarExpanded)
    }

    @MainActor
    @Test("主機說畫面上沒有狀態列(離開 Claude Code)就沒有摘要,也收起")
    func losingStatusBarCollapses() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        let model = Self.model(connection)
        await model.refreshStatusBar()
        model.toggleStatusBar()
        await connection.setScreenState(.claude())
        await model.refreshStatusBar()
        #expect(model.statusBar == nil)
        #expect(!model.isStatusBarExpanded)
    }

    @MainActor
    @Test("收起時新出現警告,摘要標警告;沒有警告就不標")
    func warningAppearsWhileCollapsed() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        let model = Self.model(connection)
        await model.refreshStatusBar()
        #expect(model.statusBar?.hasWarning == false)
        await connection.setScreenState(.claude(statusBar: .sampleWithWarning))
        await model.refreshStatusBar()
        #expect(model.statusBar?.hasWarning == true)
        #expect(model.statusBar?.lines.contains("⚠ Context almost full · run /compact") == true)
    }

    @MainActor
    @Test("主機看不懂狀態列(unknown)或這個 Agent 沒有(unsupported):不顯示,不退回讀畫面")
    func unknownAndUnsupportedAreNotShown() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(ReportedScreenState(agent: "claude", statusBar: .unknown))
        let model = Self.model(connection)
        await model.refreshStatusBar()
        #expect(model.statusBar == nil)
        await connection.setScreenState(ReportedScreenState(agent: "codex", statusBar: .unsupported))
        await model.refreshStatusBar()
        #expect(model.statusBar == nil)
        #expect(UnknownInterpretation.kinds(in: ReportedScreenState(statusBar: .unknown)) == [.statusBar])
    }

    @MainActor
    @Test("舊主機(明確沒宣告能力):不問、不顯示;不知道(nil)照常問;讀失敗沿用上次")
    func capabilityIsThreeState() async {
        let old = FakeHostConnection()
        await old.setAdvertisedFeatures([.paneScreenState])
        await old.setScreenState(.claude(statusBar: .sample))
        let oldModel = Self.model(old)
        await oldModel.refreshStatusBar()
        #expect(oldModel.statusBar == nil)
        #expect(await old.screenStateReads.isEmpty)

        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        let model = Self.model(connection)
        await model.refreshStatusBar()
        #expect(model.statusBar != nil)
        await connection.setScreenState(.failure)
        await model.refreshStatusBar()
        #expect(model.statusBar != nil)
    }
}

/// 狀態列跟著 frame 讀(不定時輪詢):沒有 frame 不問;收到 frame 才問。
@Suite("終端機:狀態列的讀取時機")
struct TerminalStatusBarTimingTests {
    @MainActor
    @Test("還沒收到任何 frame(沒連上):不送任何請求")
    func noFrameNoRead() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        let model = TerminalStatusBarTests.model(connection)
        await Task.yield()
        #expect(model.statusBarReadCount == 0)
        #expect(await connection.screenStateReads.isEmpty)
    }

    @MainActor
    @Test("收到 frame:向主機問狀態列並顯示")
    func frameTriggersRead() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        let model = await PaneTerminalModelTests.connectedForScroll(connection, clock: PaneTerminalModelTests.ScrollClock())
        await PaneTerminalModelTests.eventually { model.statusBar != nil }
        #expect(model.statusBarReadCount >= 1)
        #expect(await connection.screenStateReads.allSatisfy { $0.want == [.statusBar] })
    }
}

/// 狀態列讀取在 model 層的交錯(決定性:`hold`／`releaseHeld`,不用真實等待)。
@Suite("終端機:狀態列讀取的合併與世代")
struct TerminalStatusBarCoalescingTests {
    @MainActor
    @Test("frame 突發:只送一次,在途期間的 frame 合併成一次尾端讀取")
    func burstSendsOneReadPlusOneTrailing() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        await connection.hold("pane.screen_state")
        // 握手回放帶 3 個 frame:第一個啟動讀取(被擋住),其餘合併。
        let model = await PaneTerminalModelTests.connectedForScroll(connection, clock: PaneTerminalModelTests.ScrollClock())
        await PaneTerminalModelTests.eventually { await connection.heldCount == 1 }
        #expect(model.statusBarReadCount == 1)
        #expect(await connection.screenStateReads.isEmpty)

        await connection.releaseHeld()
        await PaneTerminalModelTests.eventually { await connection.screenStateReads.count == 2 }
        await PaneTerminalModelTests.eventually { model.statusBar != nil }
        await Task.yield()
        #expect(model.statusBarReadCount == 2)
        #expect(await connection.screenStateReads.count == 2)
    }

    @MainActor
    @Test("hangUp 後才回來的在途結果不寫入,也不再有尾端讀取")
    func inFlightResultAfterHangUpIsDropped() async {
        let connection = FakeHostConnection()
        await connection.setScreenState(.claude(statusBar: .sample))
        await connection.hold("pane.screen_state")
        let model = await PaneTerminalModelTests.connectedForScroll(connection, clock: PaneTerminalModelTests.ScrollClock())
        await PaneTerminalModelTests.eventually { await connection.heldCount == 1 }

        model.hangUp()
        await connection.releaseHeld()
        await PaneTerminalModelTests.eventually { await connection.screenStateReads.count == 1 }
        for _ in 0..<5 { await Task.yield() }

        #expect(model.statusBar == nil)
        #expect(model.statusBarReadCount == 1)
        #expect(await connection.screenStateReads.count == 1)
    }
}
