import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import SwiftTerm
import Testing

/// Pane 終端機本機捲動與重連重播(#902):主機認得 `terminal_replay` 時,連線(與重連)先把主機保存的歷史與畫面餵進本機 scrollback,
/// 滑動改由模擬器原生捲動,不再送逐列 `terminal.scroll`;alternate screen 的程式仍收滾輪。
@MainActor
@Suite("Pane 終端機:本機捲動與重播")
struct PaneTerminalLocalScrollTests {
    typealias Base = PaneTerminalModelTests

    static let history = (1...30).map { "h\($0)\r\n" }.joined()
    static let replay = TerminalReplay(columns: 40, rows: 12, bytes: Data((history + "screen-row").utf8))

    final class EventBox: Sendable {
        let events = Mutex<[DiagnosticEvent]>([])
    }

    /// 以 `FakeHostConnection` 接上 model,記下每次交給畫面的輸出。
    @MainActor
    final class Rig {
        let connection = FakeHostConnection()
        let model: PaneTerminalModel
        var rendered: [Data] = []
        var replays: [TerminalReplay] = []
        let recorded = EventBox()
        let sleeper: RecordingSleeper

        /// `fires`:哪些等待立刻結束(預設只有去抖的 `.zero`;期限的等待一直等到取消)。
        init(fires: @escaping @Sendable (Duration) -> Bool = { $0 == .zero }) {
            sleeper = RecordingSleeper(fires: fires)
            let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { [recorded] event in recorded.events.withLock { $0.append(event) } })
            model = PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "t",
                                      resizeDebounce: .zero, sleep: sleeper.sleep, diagnosticEvents: events)
            model.attach { [self] in rendered.append($0) }
        }

        func connect(replay: FakeHostConnection.PaneTerminalReplayStub?) async {
            await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", replay: replay)
            model.viewDidResize(columns: 40, rows: 12)
        }
    }

    @Test("重播先於 frame 畫出:先重設畫面、餵重播內容,再補畫連線期間暫存的 frame")
    func replayIsRenderedBeforeFrames() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") } }

        #expect(rig.rendered.first == PaneTerminalModel.replayReset + Self.replay.bytes)
        #expect(rig.rendered.dropFirst().contains { String(decoding: $0, as: UTF8.self).contains("hello-world") })
        #expect(await rig.connection.paneTerminalReplayRequests == 1)
    }

    @Test("餵進 SwiftTerm 後歷史在本機 scrollback,畫面是最新的 frame")
    func historyLandsInScrollback() async throws {
        let rig = Rig()
        let screen = Base.Screen()
        rig.model.attach { screen.feed($0) }
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { screen.lines.contains("hello-world") }

        let all = String(decoding: screen.terminal.getBufferAsData(), as: UTF8.self)
        #expect(all.contains("h1\n") || all.contains("h1\r"), "最舊的歷史行在本機 buffer 裡")
        #expect(screen.terminal.buffer.yDisp > 0, "歷史捲出畫面,畫面停在最底")
    }

    @Test("主機認得重播:改由模擬器本機捲動;不認得就維持逐列送 terminal.scroll")
    func localScrollOnlyWhenHostReplays() async throws {
        let local = Rig()
        await local.connect(replay: .content(Self.replay))
        try await waitUntil { local.rendered.count >= 2 }
        #expect(!local.model.usesRemoteScroll)

        let legacy = Rig()
        await legacy.connect(replay: nil)
        try await waitUntil { legacy.model.status == .connected }
        #expect(legacy.model.usesRemoteScroll)
    }

    @Test("本機捲動時不送逐列捲動請求")
    func localScrollSendsNoScrollRequests() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.count >= 2 }

        rig.model.scroll(.up, rows: 5, column: 0, row: 0)
        rig.model.scrollPage(.up, rows: 12)
        rig.model.flushScroll()
        // 輸入依序進同一個佇列:再送一個哨兵按鍵,等它到達後,先前若有捲動請求一定已在它前面(取代固定等待)。
        let sentinel = Data("x".utf8)
        rig.model.type(sentinel)
        try await pollWhile { await !rig.connection.paneTerminalInputs.contains(.bytes(sentinel)) }

        let inputs = await rig.connection.paneTerminalInputs
        #expect(inputs.contains(.bytes(sentinel)))
        #expect(inputs.filter { if case .scroll = $0 { true } else { false } }.isEmpty)
    }

    @Test("alternate screen 的程式(vim、less)仍收到滾輪:不走本機捲動")
    func alternateScreenStillSendsWheel() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.count >= 2 }

        rig.model.setProgramHandlesScroll(true)
        #expect(rig.model.usesRemoteScroll)
        rig.model.scroll(.up, rows: 1, column: 3, row: 4)
        try await waitUntil { await !rig.connection.paneTerminalInputs.isEmpty }

        let scrolls = await rig.connection.paneTerminalInputs.filter { if case .scroll = $0 { true } else { false } }
        #expect(scrolls == [.scroll(.up, lines: 1, column: 3, row: 4)])

        rig.model.setProgramHandlesScroll(false)
        #expect(!rig.model.usesRemoteScroll)
    }

    @Test("畫面回報本機捲動位置:離開最底就隱藏導覽列並出現「回到最新」,回到最底恢復")
    func localOffsetDrivesChrome() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.count >= 2 }

        rig.model.setLocalScrollOffset(rows: 8)
        #expect(rig.model.isAwayFromLatest)
        #expect(rig.model.hidesNavigationBar)
        rig.model.setLocalScrollOffset(rows: 0)
        #expect(!rig.model.isAwayFromLatest)
        #expect(!rig.model.hidesNavigationBar)
    }

    @Test("本機捲動時「回到最新」交給畫面捲到最底,不送 page_key")
    func jumpToLatestScrollsLocally() async throws {
        let rig = Rig()
        var scrolled = 0
        rig.model.attachLocalScroller { scrolled += 1 }
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.count >= 2 }
        rig.model.setLocalScrollOffset(rows: 8)

        rig.model.jumpToLatest()

        #expect(scrolled == 1)
        #expect(await rig.connection.paneTerminalInputs.isEmpty)
    }

    @Test("重播失敗(主機沒有這個 Pane 的 model):frame 照常畫,維持逐列捲動")
    func replayFailureFallsBack() async throws {
        let rig = Rig()
        await rig.connect(replay: .failure)
        try await waitUntil { rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") } }

        #expect(rig.model.usesRemoteScroll)
        #expect(!rig.rendered.contains { $0.starts(with: PaneTerminalModel.replayReset) })
    }

    @Test("離開再回來(重連):再要一次重播並重設畫面,補上離開期間的輸出")
    func resumeConsumesReplayAgain() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.count >= 2 }
        rig.model.hangUp()
        await rig.model.released()
        rig.rendered.removeAll()

        await rig.connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", replay: .content(Self.replay))
        rig.model.resume()
        try await waitUntil { rig.rendered.count >= 2 }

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

    @Test("有畫面的重播接口時,重播整份交給它(畫面以重播的格數餵),不拆成 bytes")
    func replayGoesToReplayRenderer() async throws {
        let rig = Rig()
        rig.model.attachReplayRenderer { rig.replays.append($0) }
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") } }

        #expect(rig.replays == [Self.replay])
        #expect(!rig.rendered.contains { $0.starts(with: PaneTerminalModel.replayReset) })
        #expect(!rig.model.usesRemoteScroll)
    }

    @Test("重播超過期限沒回來:放出暫存的 frame、退回逐列捲動,並記一筆診斷")
    func replayDeadlineReleasesHeldFrames() async throws {
        let rig = Rig(fires: { $0 == .zero || $0 == PaneTerminalModel.replayDeadline })
        await rig.connect(replay: .hang)
        try await waitUntil { rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") } }

        #expect(rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") })
        #expect(rig.model.usesRemoteScroll)
        try await waitUntil { rig.recorded.events.withLock { !$0.isEmpty } }
        #expect(rig.recorded.events.withLock { $0 } == [.terminalReplay(code: "replay_timeout")])
    }

    @Test("重播在期限內回來:不記診斷、期限的計時被取消")
    func replayWithinDeadlineRecordsNothing() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") } }
        #expect(rig.recorded.events.withLock { $0.isEmpty })
    }

    @Test("本機捲動時實體鍵盤 Page Up/Down 捲本機緩衝一頁(不送 page_key);alternate screen 與舊主機才交給 herdr")
    func pageKeysScrollLocallyInLocalMode() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(Self.replay))
        try await waitUntil { rig.rendered.count >= 2 }
        #expect(rig.model.scrollsPagesLocally)
        rig.model.setProgramHandlesScroll(true)
        #expect(!rig.model.scrollsPagesLocally)
        rig.model.setProgramHandlesScroll(false)

        let legacy = Rig()
        await legacy.connect(replay: nil)
        try await waitUntil { legacy.model.status == .connected }
        #expect(!legacy.model.scrollsPagesLocally)
        legacy.model.scrollPage(.up, rows: 12)
        try await waitUntil { await !legacy.connection.paneTerminalInputs.isEmpty }
        #expect(await legacy.connection.paneTerminalInputs == [.scroll(.up, lines: 12, column: 0, row: 0, source: .pageKey)])
    }

    /// 回報主機游標位置查詢的 headless 模擬器:`ESC[6n` 的回應就是餵 bytes 當下的欄數。
    final class ReportingScreen: TerminalDelegate {
        var responses = ""
        lazy var terminal: Terminal = {
            var options = TerminalOptions.default
            options.cols = 40
            options.rows = 12
            return Terminal(delegate: self, options: options)
        }()

        func send(source: Terminal, data: ArraySlice<UInt8>) { responses += String(decoding: data, as: UTF8.self) }
    }

    @Test("重播照協定的格數餵:先把模擬器調成重播的 width×height,餵完再還原成手機格數")
    func replayIsFedAtTheHostGrid() {
        let screen = ReportingScreen()
        // 游標移到最右(999 欄)再問位置:回應的欄數就是餵的當下模擬器有幾欄。
        let probe = "row1\r\nrow2\u{1B}[999C\u{1B}[6n"
        let replay = TerminalReplay(columns: 80, rows: 12, bytes: Data(probe.utf8))

        screen.terminal.feedReplay(replay)

        #expect(screen.responses.hasSuffix(";80R"), "餵的當下是主機的 80 欄,不是手機的 40 欄:\(screen.responses)")
        #expect(screen.terminal.cols == 40 && screen.terminal.rows == 12, "餵完還原成手機格數")
    }

    @Test("重播先重設模擬器:重連時舊的內容與 scrollback 不疊在新歷史上")
    func replayResetsBeforeFeeding() {
        let screen = ReportingScreen()
        screen.terminal.feed(text: (1...30).map { "old\($0)\r\n" }.joined())

        screen.terminal.feedReplay(TerminalReplay(columns: 40, rows: 12, bytes: Data("fresh".utf8)))

        let all = String(decoding: screen.terminal.getBufferAsData(), as: UTF8.self)
        #expect(!all.contains("old1"))
        #expect(all.contains("fresh"))
    }
}

/// 「已到最早的記錄」(#1377):本機 scrollback 捲到最頂要有明確狀態;沒有本機 scrollback(重播被拒、逾時)時不能憑空宣稱。
@MainActor
@Suite("Pane 終端機:已到最早的記錄")
struct PaneTerminalEarliestHistoryTests {
    typealias Rig = PaneTerminalLocalScrollTests.Rig
    typealias Base = PaneTerminalModelTests

    @Test("捲到本機 scrollback 最頂:顯示已到最早;往下捲就消失")
    func reachesEarliestAtTop() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(PaneTerminalLocalScrollTests.replay))
        try await waitUntil { rig.rendered.count >= 2 }

        #expect(!rig.model.reachedEarliestHistory)
        rig.model.setReachedEarliestHistory(true)
        #expect(rig.model.reachedEarliestHistory)
        rig.model.setReachedEarliestHistory(false)
        #expect(!rig.model.reachedEarliestHistory)
    }

    @Test("回到最新(打字或按鈕)就不再是最早")
    func jumpToLatestClearsIt() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(PaneTerminalLocalScrollTests.replay))
        try await waitUntil { rig.rendered.count >= 2 }

        rig.model.setReachedEarliestHistory(true)
        rig.model.jumpToLatest()
        #expect(!rig.model.reachedEarliestHistory)
    }

    @Test("主機不認得重播:沒有本機 scrollback,不宣稱已到最早;維持逐列捲動")
    func legacyHostNeverClaimsEarliest() async throws {
        let rig = Rig()
        await rig.connect(replay: nil)
        try await waitUntil { rig.model.status == .connected }

        rig.model.setReachedEarliestHistory(true)
        #expect(!rig.model.reachedEarliestHistory)
        #expect(rig.model.usesRemoteScroll)
    }

    @Test("重播逾時而退回逐列捲動:不宣稱已到最早,並記 replay_timeout")
    func replayTimeoutNeverClaimsEarliest() async throws {
        let rig = Rig(fires: { $0 == .zero || $0 == PaneTerminalModel.replayDeadline })
        await rig.connect(replay: .hang)
        try await waitUntil { !rig.recorded.events.withLock { $0 }.isEmpty }

        rig.model.setReachedEarliestHistory(true)
        #expect(!rig.model.reachedEarliestHistory)
        #expect(rig.model.usesRemoteScroll)
    }

    @Test("重播失敗(主機拒絕):不宣稱已到最早,維持逐列捲動")
    func replayRejectedNeverClaimsEarliest() async throws {
        let rig = Rig()
        await rig.connect(replay: .failure)
        try await waitUntil { rig.model.status == .connected }
        try await waitUntil { rig.recorded.events.withLock { !$0.isEmpty } }

        rig.model.setReachedEarliestHistory(true)
        #expect(!rig.model.reachedEarliestHistory)
        #expect(rig.model.usesRemoteScroll)
    }

    @Test("重新連線(重播重來)清掉已到最早")
    func reconnectResets() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(PaneTerminalLocalScrollTests.replay))
        try await waitUntil { rig.rendered.count >= 2 }
        rig.model.setReachedEarliestHistory(true)

        rig.model.hangUp()
        #expect(!rig.model.reachedEarliestHistory)
    }

    @Test("位移換算:內容比畫面高且位移到頂才算最早;沒有歷史(內容與畫面一樣高)不算")
    func offsetMath() {
        // 30 列歷史 + 12 列畫面,每列 10pt:內容 420、可視 120。
        #expect(LocalScrollOffset.isAtEarliest(contentHeight: 420, viewportHeight: 120, offsetY: 0, cellHeight: 10))
        #expect(LocalScrollOffset.isAtEarliest(contentHeight: 420, viewportHeight: 120, offsetY: 4, cellHeight: 10))
        #expect(!LocalScrollOffset.isAtEarliest(contentHeight: 420, viewportHeight: 120, offsetY: 30, cellHeight: 10))
        #expect(!LocalScrollOffset.isAtEarliest(contentHeight: 120, viewportHeight: 120, offsetY: 0, cellHeight: 10), "沒有歷史")
        #expect(!LocalScrollOffset.isAtEarliest(contentHeight: 420, viewportHeight: 120, offsetY: 0, cellHeight: 0))
    }
}
