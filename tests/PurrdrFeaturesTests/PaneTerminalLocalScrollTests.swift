import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Pane 終端機本機捲動與重連重播(#902):主機認得 `terminal_replay` 時,連線(與重連)先把主機保存的歷史與畫面餵進本機 scrollback,
/// 滑動改由模擬器原生捲動,不再送逐列 `terminal.scroll`;alternate screen 的程式仍收滾輪。
@MainActor
@Suite("Pane 終端機:本機捲動與重播")
struct PaneTerminalLocalScrollTests {
    typealias Base = PaneTerminalModelTests

    static let history = (1...30).map { "h\($0)\r\n" }.joined()
    static let replay = TerminalReplay(columns: 40, rows: 12, bytes: Data((history + "screen-row").utf8), historyLines: 30, altScreen: false)

    /// 以 `FakeHostConnection` 接上 model,記下每次交給畫面的輸出。
    @MainActor
    final class Rig {
        let connection = FakeHostConnection()
        let model: PaneTerminalModel
        var rendered: [Data] = []

        init() {
            model = PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "t",
                                      resizeDebounce: .zero, sleep: { _ in })
            model.attach { [self] in rendered.append($0) }
        }

        func connect(replay: FakeHostConnection.PaneTerminalReplayStub?) async {
            await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", replay: replay)
            model.viewDidResize(columns: 40, rows: 12)
        }
    }

    @Test("重播先於 frame 畫出:先重設畫面、餵重播內容,再補畫連線期間暫存的 frame")
    func replayIsRenderedBeforeFrames() async {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        await Base.eventually { rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") } }

        #expect(rig.rendered.first == PaneTerminalModel.replayReset + Self.replay.bytes)
        #expect(rig.rendered.dropFirst().contains { String(decoding: $0, as: UTF8.self).contains("hello-world") })
        #expect(await rig.connection.paneTerminalReplayRequests == 1)
    }

    @Test("餵進 SwiftTerm 後歷史在本機 scrollback,畫面是最新的 frame")
    func historyLandsInScrollback() async {
        let rig = Rig()
        let screen = Base.Screen()
        rig.model.attach { screen.feed($0) }
        await rig.connect(replay: .content(Self.replay))
        await Base.eventually { screen.lines.contains("hello-world") }

        let all = String(decoding: screen.terminal.getBufferAsData(), as: UTF8.self)
        #expect(all.contains("h1\n") || all.contains("h1\r"), "最舊的歷史行在本機 buffer 裡")
        #expect(screen.terminal.buffer.yDisp > 0, "歷史捲出畫面,畫面停在最底")
    }

    @Test("主機認得重播:改由模擬器本機捲動;不認得就維持逐列送 terminal.scroll")
    func localScrollOnlyWhenHostReplays() async {
        let local = Rig()
        await local.connect(replay: .content(Self.replay))
        await Base.eventually { local.rendered.count >= 2 }
        #expect(!local.model.usesRemoteScroll)

        let legacy = Rig()
        await legacy.connect(replay: nil)
        await Base.eventually { legacy.model.status == .connected }
        #expect(legacy.model.usesRemoteScroll)
    }

    @Test("本機捲動時不送逐列捲動請求")
    func localScrollSendsNoScrollRequests() async {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        await Base.eventually { rig.rendered.count >= 2 }

        rig.model.scroll(.up, rows: 5, column: 0, row: 0)
        rig.model.scrollPage(.up, rows: 12)
        rig.model.flushScroll()
        try? await Task.sleep(for: .milliseconds(60))

        #expect(await rig.connection.paneTerminalInputs.filter { if case .scroll = $0 { true } else { false } }.isEmpty)
    }

    @Test("alternate screen 的程式(vim、less)仍收到滾輪:不走本機捲動")
    func alternateScreenStillSendsWheel() async {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        await Base.eventually { rig.rendered.count >= 2 }

        rig.model.setProgramHandlesScroll(true)
        #expect(rig.model.usesRemoteScroll)
        rig.model.scroll(.up, rows: 1, column: 3, row: 4)
        await Base.eventually { await !rig.connection.paneTerminalInputs.isEmpty }

        let scrolls = await rig.connection.paneTerminalInputs.filter { if case .scroll = $0 { true } else { false } }
        #expect(scrolls == [.scroll(.up, lines: 1, column: 3, row: 4)])

        rig.model.setProgramHandlesScroll(false)
        #expect(!rig.model.usesRemoteScroll)
    }

    @Test("畫面回報本機捲動位置:離開最底就隱藏導覽列並出現「回到最新」,回到最底恢復")
    func localOffsetDrivesChrome() async {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        await Base.eventually { rig.rendered.count >= 2 }

        rig.model.setLocalScrollOffset(rows: 8)
        #expect(rig.model.isAwayFromLatest)
        #expect(rig.model.hidesNavigationBar)
        rig.model.setLocalScrollOffset(rows: 0)
        #expect(!rig.model.isAwayFromLatest)
        #expect(!rig.model.hidesNavigationBar)
    }

    @Test("本機捲動時「回到最新」交給畫面捲到最底,不送 page_key")
    func jumpToLatestScrollsLocally() async {
        let rig = Rig()
        var scrolled = 0
        rig.model.attachLocalScroller { scrolled += 1 }
        await rig.connect(replay: .content(Self.replay))
        await Base.eventually { rig.rendered.count >= 2 }
        rig.model.setLocalScrollOffset(rows: 8)

        rig.model.jumpToLatest()

        #expect(scrolled == 1)
        #expect(await rig.connection.paneTerminalInputs.isEmpty)
    }

    @Test("重播失敗(主機沒有這個 Pane 的 model):frame 照常畫,維持逐列捲動")
    func replayFailureFallsBack() async {
        let rig = Rig()
        await rig.connect(replay: .failure)
        await Base.eventually { rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") } }

        #expect(rig.model.usesRemoteScroll)
        #expect(!rig.rendered.contains { $0.starts(with: PaneTerminalModel.replayReset) })
    }

    @Test("離開再回來(重連):再要一次重播並重設畫面,補上離開期間的輸出")
    func resumeConsumesReplayAgain() async {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        await Base.eventually { rig.rendered.count >= 2 }
        rig.model.hangUp()
        await rig.model.released()
        rig.rendered.removeAll()

        await rig.connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", replay: .content(Self.replay))
        rig.model.resume()
        await Base.eventually { rig.rendered.count >= 2 }

        #expect(rig.rendered.first == PaneTerminalModel.replayReset + Self.replay.bytes)
        #expect(await rig.connection.paneTerminalReplayRequests == 2)
    }

    @Test("本機位移換成離最底的列數:在最底是 0,往上 N 列是 N,不足一列四捨五入,不會是負數")
    func rowsAwayFromBottom() {
        func rows(_ offsetY: Double) -> Int {
            LocalScrollOffset.rowsAwayFromBottom(contentHeight: 1_000, viewportHeight: 200, offsetY: offsetY, cellHeight: 20)
        }
        #expect(rows(800) == 0)
        #expect(rows(700) == 5)
        #expect(rows(790) == 1)  // 半列以上算一列
        #expect(rows(796) == 0)
        #expect(rows(900) == 0, "彈性過捲不是負數")
        #expect(LocalScrollOffset.rowsAwayFromBottom(contentHeight: 100, viewportHeight: 200, offsetY: 0, cellHeight: 20) == 0, "內容不滿一屏")
        #expect(LocalScrollOffset.rowsAwayFromBottom(contentHeight: 1_000, viewportHeight: 200, offsetY: 0, cellHeight: 0) == 0, "沒有列高不除以零")
    }
}
