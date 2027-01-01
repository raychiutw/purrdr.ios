import Foundation
import Observation
import PurrdrCore

/// Pane 終端機畫面的 model:管一條 `terminal session control` 連線的生命週期、按鍵列、尺寸與字級。
///
/// 畫面(終端機模擬器)只負責畫;滑動、貼上、按鍵一律經過這裡變成 herdr 的訊息(#4 spike 的要求：
/// herdr 不轉送終端機模式，模擬器自己編碼滑鼠或滾輪一定會錯)。
@MainActor
@Observable
public final class PaneTerminalModel: TerminalSessionModel, NavigationBarHiding, LatestJumping, ProgramScrollReporting, LocalScrollReporting, EarliestHistoryReporting, StatusBarHosting, TerminalTextSelecting, SourceTerminal {
    public typealias Status = TerminalStatus

    /// 格數上限：herdr 會接受 5000 欄並回很大的 full frame。
    package static let maxColumns = 500
    package static let maxRows = 200
    /// 來源終端機的主機(raychiutw/purrdr.host#521)接受的最小格數。
    package static let sourceMinimum = TerminalGrid(columns: 20, rows: 8)
    /// 貼上的上限。貼上必須一則送完(切塊後就不是完整的 bracketed paste);herdr 單則上限 1 MiB(含 base64 膨脹)。
    package static let maxPasteBytes = 256 * 1024
    /// 模擬器接上前暫存的輸出上限，超過丟最舊的。
    package static let maxPendingBytes = 2 * 1024 * 1024
    /// 捲動送出佇列的參數(取自 Heeler PR #595，起始值):待送上限、每拍上限、拍距、過期時間。
    package static let maxPendingScrollRows = 12
    package static let maxScrollRowsPerTick = 3
    package static let scrollTick: Duration = .milliseconds(33)
    package static let scrollExpiry: Duration = .milliseconds(200)

    /// 重播等待上限(#902):主機宣告認得重播卻不回結束標記時,到了就放出暫存的 frame、退回逐列捲動。
    package nonisolated static let replayDeadline: Duration = .seconds(10)
    /// 要了新的格數之後的過渡期:這段時間畫面的格數不是要的,先不說「被別處改了尺寸」。
    package nonisolated static let resizeSettle: Duration = .seconds(3)
    /// 本機 scrollback 的行數:與主機保存的歷史上限一致(purrdr.host#202)。
    package static let scrollbackLines = 10_000
    /// 重播內容前先重設模擬器(RIS):重連時畫面還留著上一段連線的內容與 scrollback,重播是完整的歷史,不能疊上去。
    package static let replayReset = Data([0x1B, 0x63])
    /// 整畫面 frame 之前先清掉畫面(`CSI H`、`CSI J`)。frame 逐列定位重寫,不會清掉模擬器的折行記號(`isWrapped`),
    /// 改字級或旋轉重排留下的舊記號會讓拷貝把兩行接成一行(#1745)。
    package nonisolated static let fullFrameReset = Data("\u{1B}[H\u{1B}[J".utf8)

    /// 一則 frame 實際餵給模擬器的 bytes。
    package nonisolated static func emulatorBytes(of bytes: Data, isFull: Bool) -> Data {
        isFull ? fullFrameReset + bytes : bytes
    }

    public private(set) var status: Status = .waitingForSize
    /// 鎖定中的黏著修飾鍵。
    public private(set) var modifiers: TerminalModifiers = []
    private var fontSizing: TerminalFontSizing
    public var fontSize: Double { fontSizing.current }
    public var defaultFontSize: Double { fontSizing.defaultSize }
    /// 一次性的提示(例如貼上太大)。
    public var notice: DisplayedError?
    /// 按鍵、貼上的次數:畫面看到它變了就停掉放手後的慣性捲動,打字回到最新後不再被慣性捲回去。
    public private(set) var inputSerial = 0
    /// 導覽列隱藏狀態(#920):往上捲隱藏,點一下、捲回最底或打字恢復。
    private var chrome = TerminalChromeState()
    public var hidesNavigationBar: Bool { chrome.hidesNavigationBar }
    public func revealNavigationBar() { chrome.tapped() }
    /// 離開最新(往上捲過):「回到最新」按鈕依它顯示(#922)。
    public var isAwayFromLatest: Bool { chrome.isAwayFromLatest }

    /// 主機判讀的 Claude Code 狀態列(#931、ADR-0037);沒有、看不懂、舊主機都是 `nil`(不退回讀畫面文字)。
    public private(set) var statusBar: ReportedStatusBar?
    /// 狀態列是否展開:每次進入畫面都從收起開始,不記住。
    public private(set) var isStatusBarExpanded = false
    public func toggleStatusBar() {
        guard statusBar != nil else { return }
        isStatusBarExpanded.toggle()
    }

    /// 隱藏 CLI 狀態列的開關(#1378):存這支裝置、預設隱藏。
    public private(set) var hidesCLIStatusBar: Bool
    @ObservationIgnored private let statusBarPreferences: any TerminalStatusBarPreferenceStore
    public func setHidesCLIStatusBar(_ hides: Bool) {
        hidesCLIStatusBar = hides
        statusBarPreferences.hidesCLIStatusBar = hides
    }
    /// 主機有給可略過的列數(舊主機沒有)才提供開關。
    public var offersHidingCLIStatusBar: Bool { statusBar?.bottomRows != nil && statusBar?.screenRows != nil }
    /// 手機畫面最底要略過幾列(只在顯示上略過,送給主機的格數不變);規則在 `TerminalBottomHiding`。
    public var hiddenBottomRows: Int {
        TerminalBottomHiding.hiddenRows(statusBar: statusBar, hides: hidesCLIStatusBar, measured: measuredSize, sent: sentSize)
    }

    @ObservationIgnored private let unknownInterpretations = UnknownInterpretationReporter()
    /// 狀態列讀取的觸發與合併(收到終端機 frame 才讀;同時只有一個在途,期間的 frame 合併成一次尾端讀取)。
    private var statusBarReads = ReadCoalescer()
    private var statusBarTask: Task<Void, Never>?
    /// 實際送出 `pane.screen_state` 的次數(測試接縫)。
    package private(set) var statusBarReadCount = 0
    /// 目前(或最後一次)的狀態列讀取;等它的 `value` 就是等在途與尾端讀取都做完(測試用)。
    package var statusBarReading: PendingWork? { statusBarTask.map(PendingWork.init) }

    /// 向主機問一次狀態列並套用:主機明確沒宣告能力不問;失敗沿用上次;畫面上沒有、看不懂、這個 Agent 沒有都不顯示(看不懂記診斷類別)。
    package func refreshStatusBar() async {
        let client = client
        if await client.hostAdvertises(.paneScreenState) == false { return }
        if await client.hostAdvertises(.paneScreenAgentsStatus) == false { return }
        // 結果與發出讀取時的連線世代綁在一起:hangUp、換連線(世代前進)或取消之後回來的結果一律不套用。
        let readGeneration = generation
        guard generation == readGeneration, !Task.isCancelled else { return }
        statusBarReadCount += 1
        let state: ReportedScreenState
        do {
            state = try await client.screenState(paneID: paneID, want: [.statusBar])
        } catch is CancellationError {
            return
        } catch {
            return  // 讀失敗:沿用上次的值
        }
        guard generation == readGeneration, !Task.isCancelled, let reading = state.statusBar else { return }
        unknownInterpretations.note(state, agent: state.agent, to: diagnosticEvents)
        let next = reading.value
        if next != statusBar { statusBar = next }
        if next == nil, isStatusBarExpanded { isStatusBarExpanded = false }
    }

    /// 收到終端機 frame(畫面可能變了):沒有讀取在途就開始讀,有就合併成一次尾端讀取;靜止的畫面不送任何請求。
    /// 換連線(世代改變)或離開畫面後不再讀。
    private func screenMayHaveChanged(generation: Int) {
        // 狀態列只有 herdr 的 Pane 有。
        guard !isSourceTerminal else { return }
        guard statusBarReads.eventArrived() else { return }
        statusBarTask = Task { [weak self] in
            while let self, self.generation == generation {
                await self.refreshStatusBar()
                guard self.generation == generation, self.statusBarReads.finished() else { return }
            }
        }
    }

    /// 這條連線的重播已畫進本機 scrollback(#902):之後滑動由模擬器捲。重播失敗或主機不認得時是 `false`,維持逐列送 `terminal.scroll`。
    private var isLocalScrollback = false
    private var replayRenderer: ((TerminalReplay) -> Void)?
    private var replayTask: Task<Void, Never>?
    private var replayDeadlineTask: Task<Void, Never>?
    /// 畫面把本機捲到最底的動作(「回到最新」用)。
    private var localScroller: (() -> Void)?

    /// 畫面回報目前是不是 alternate screen:程式自己處理捲動時沒有「最新」可回(#922)。
    public func setProgramHandlesScroll(_ handles: Bool) {
        // 每份輸出都會回報:沒變就不寫,避免畫面無謂重繪。
        var next = chrome
        next.setProgramHandlesScroll(handles)
        if next != chrome { chrome = next }
    }

    /// 畫面回報本機 scrollback 離最底幾列(#902):導覽列隱藏與「回到最新」依它。
    public func setLocalScrollOffset(rows: Int) {
        guard isLocalScrollback || isSourceTerminal else { return }
        var next = chrome
        next.setLocalOffset(rows: rows)
        if next != chrome { chrome = next }
    }

    /// 本機 scrollback 已捲到最頂(#1377):沒有更早的記錄了,畫面顯示提示。
    /// 只有本機 scrollback 才有「最早」可言:重播被拒、逾時或舊主機退回逐列捲動時,不知道主機還有沒有更早的內容,不宣稱。
    public var reachedEarliestHistory: Bool { earliestReported && isLocalScrollback && !usesRemoteScroll }
    private var earliestReported = false
    public func setReachedEarliestHistory(_ reached: Bool) {
        guard earliestReported != reached else { return }
        earliestReported = reached
    }

    /// 「選取文字」的來源(#896):重播已畫進本機 scrollback 就取本機 buffer(含歷史),否則退回主機 `pane.read`。
    /// 來源的終端機沒有 `pane.read` 可問,一律用本機緩衝。
    public var textSource: TerminalTextSource {
        TerminalTextSource.resolve(replayRecognized: isLocalScrollback || isSourceTerminal)
    }

    /// 向主機讀畫面時要的行數(herdr 最多給 1000 列)。
    package static let hostReadLines = 1_000

    public func readHostText() async throws -> String? {
        // 來源的終端機沒有 `pane.read`。
        guard !isSourceTerminal else { return nil }
        return try await client.readScreenText(paneID: paneID, lines: Self.hostReadLines)
    }

    public func attachReplayRenderer(_ renderer: @escaping (TerminalReplay) -> Void) {
        replayRenderer = renderer
    }

    public var scrollsPagesLocally: Bool {
        // 來源持有尺寸時主機不收捲動訊息:alternate screen 的程式改收 Page 鍵(見 `scrollPage`)。
        sizing == .sourceOwned ? !chrome.programHandlesScroll : !usesRemoteScroll
    }

    /// 畫面登記「把本機捲到最底」的動作。
    public func attachLocalScroller(_ scroller: @escaping () -> Void) {
        localScroller = scroller
    }

    /// 回到最新送出的列數下限:位移是 app 自己算的,herdr 的滾輪一次可能不只捲 1 列(畫面會停在半途),
    /// 所以不信位移、送夠大的列數,由 herdr 夾在最底(herdr 的歷史上限 10,000 行)。
    package static let jumpToLatestMinimumLines = 10_000

    /// 回到最新:`noteInput()` 讓 `inputSerial` 變動——畫面的慣性捲動每一幀先比對它,變了就停,
    /// 不會再往上送;清掉排隊中的捲動;一則 `page_key` 往下捲回最底(列數見 `jumpToLatestMinimumLines`),按鈕與導覽列恢復。
    public func jumpToLatest() {
        let rows = chrome.rowsAwayFromLatest
        earliestReported = false
        clearPendingScrolls()
        let wasLocal = !usesRemoteScroll
        noteInput()
        if wasLocal {
            localScroller?()
            return
        }
        guard isInteractive, rows > 0 else { return }
        outbox?.yield(.input(.scroll(.down, lines: max(rows, Self.jumpToLatestMinimumLines), column: 0, row: 0, source: .pageKey)))
    }

    /// 按鍵或貼上:回到最新(慣性捲動停掉、導覽列恢復)。
    private func noteInput() {
        inputSerial += 1
        chrome.returnedToBottom()
    }
    public let paneID: String
    public let title: String
    public let isSourceTerminal: Bool
    /// 尺寸由誰決定。來源的終端機開起來才知道:主機能排成手機尺寸(`agent_terminal_fit`)且可以輸入時是手機,
    /// 但主機停在別的格數時以畫面為準。
    public var sizing: TerminalSizing { fitsDevice && !isResizedElsewhere ? .deviceOwned : .sourceOwned }
    /// 能不能排成手機尺寸。herdr 的 Pane 一律可以;來源的終端機連上時決定。
    private var fitsDevice: Bool
    /// 能排成手機尺寸的來源終端機,過渡期過了畫面仍不是手機要的格數:電腦收回控制、別的手機選了尺寸,或主機沒套用。
    private var isResizedElsewhere = false
    /// 主機沒有排成手機尺寸的能力(明確沒宣告才算,不知道不提示)。
    private var needsHostUpdateToFit = false
    /// 來源終端機最後一個畫面的格數。
    private var lastFrame: TerminalGrid?
    /// 剛要了新的格數的過渡期;`nil` 是不在過渡期。
    private var settleTask: Task<Void, Never>?
    /// 目前的過渡期(測試用)。
    package var pendingSettle: PendingWork? { settleTask.map(PendingWork.init) }
    /// 畫面回報模擬器目前的模式。來源的終端機開了滑鼠回報時,一般畫面的捲動也交給主機送進程式。
    public func setTerminalModes(alternateScreen: Bool, mouseReporting: Bool) {
        setProgramHandlesScroll(alternateScreen || (isSourceTerminal && sizing == .deviceOwned && mouseReporting))
    }
    public func attachSourceGrid(_ renderer: @escaping (TerminalGrid?) -> Void) {
        gridRenderer = renderer
        // 晚接上(或畫面重建)的 view 沒看過之前的格數,一律補送。
        if let appliedGrid { renderer(appliedGrid) }
    }
    private var gridRenderer: ((TerminalGrid?) -> Void)?
    /// 上次交給畫面的來源格數。
    private var appliedGrid: TerminalGrid?

    private let client: PaneTerminalClient
    private let resizeDebounce: Duration
    /// 去抖用的等待;測試注入假的。
    private let sleep: Sleep
    /// 手機要主機排的格數(夾在上下限內)。
    private var size: TerminalGrid?
    private var sentSize: TerminalGrid?
    /// 畫面量到的原始格數(沒被夾過,模擬器跟著容器時就是這個):夾過就跟送給主機的不同,隱藏規則不成立。
    private var measuredSize: TerminalGrid?
    private var outbox: AsyncStream<Outgoing>.Continuation?
    /// 每開一條新連線加一;舊連線晚到的事件依此丟棄。
    private var generation = 0
    private var pin: SourceAgentPin?
    private var sourceVerdict: SourceAgentPin.Verdict?
    /// session 暫時不見,還不能確認是同一個對話:期間不送出。
    private var isAwaitingIdentity = false
    private let sourceUpdates: HostUpdates?
    /// 目前這條連線的 frame `seq` 斷號偵測(#897);每次連線重置。
    private var frameSequence = TerminalFrameSequence()
    /// 是自己放開的(離開畫面)，回來時 `resume()` 才接回;連線中斷、被接管都不算。
    private var isSuspended = false
    /// 目前這條連線的開啟與寫入:寫入者送完 release、結束後才算完成。
    private var connectTask: Task<Void, Never>?
    /// 最近一次放開控制要等的工作(`released()`)。
    private var releaseTask: Task<Void, Never>?
    private var resizeTask: Task<Void, Never>?
    /// 最近一次排定的 resize(測試用)。
    package var pendingResize: PendingWork? { resizeTask.map(PendingWork.init) }
    /// 有沒有排了去抖後的 resize(測試接縫)。
    package var hasScheduledResize: Bool { resizeTask != nil }
    private var renderer: ((Data) -> Void)?
    private var pending: [Output] = []
    /// 重播還沒畫出前到的 frame:重播(完整歷史加畫面)要先畫,frame 接在後面,否則重設會把 frame 洗掉(#902)。
    private var heldFrames: [Output]?
    /// 待送的捲動:每列一筆，記下排入時間以便過期丟棄。
    private var pendingScrolls: [PendingScroll] = []
    private var scrollPump: Task<Void, Never>?
    private let now: () -> ContinuousClock.Instant
    private let diagnosticEvents: DiagnosticEvents?
    /// 主機說連線結束但原因認不得(`closed` 的 code 是 unknown):狀態仍是可重新連線的 `.disconnected`,只是說明不同。
    private var endedWithUnknownReason = false
    /// 失敗時主機回的 stderr:畫面收進預設收起的「詳細資訊」,不當主句。
    public private(set) var bannerDetails: String?

    private struct PendingScroll {
        let direction: TerminalInput.ScrollDirection
        let column: Int
        let row: Int
        let enqueuedAt: ContinuousClock.Instant
    }

    public init(
        client: PaneTerminalClient, paneID: String, title: String, isSourceTerminal: Bool = false,
        resizeDebounce: Duration = .milliseconds(250),
        sleep: @escaping Sleep = Sleeping.task, now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now },
        fontSizeStore: any TerminalFontSizeStore = InMemoryTerminalFontSizeStore(),
        systemFontSize: @escaping () -> Double = { TerminalFontSize.default },
        diagnosticEvents: DiagnosticEvents? = nil,
        statusBarPreferences: any TerminalStatusBarPreferenceStore = InMemoryTerminalStatusBarPreferenceStore(),
        sourceUpdates: HostUpdates? = nil
    ) {
        self.sourceUpdates = sourceUpdates
        self.diagnosticEvents = diagnosticEvents
        self.statusBarPreferences = statusBarPreferences
        hidesCLIStatusBar = statusBarPreferences.hidesCLIStatusBar
        fontSizing = TerminalFontSizing(store: fontSizeStore, systemFontSize: systemFontSize)
        self.client = client
        self.paneID = paneID
        self.title = title
        fitsDevice = !isSourceTerminal
        self.isSourceTerminal = isSourceTerminal
        self.resizeDebounce = resizeDebounce
        self.sleep = sleep
        self.now = now
    }

    // MARK: - 狀態

    /// 來源的終端機有沒有接上主機清單(沒接上,換了對話不會停止輸入)。
    package var watchesSourceAgent: Bool { sourceUpdates != nil }

    public var statusText: String {
        switch status {
        case .waitingForSize, .connecting: String(localized: "Connecting…")
        case .connected: String(localized: "Connected")
        case .disconnected: endedWithUnknownReason ? String(localized: "Connection Ended") : String(localized: "Connection Lost")
        case .inUse: String(localized: "In Use Elsewhere")
        case .takenOver: String(localized: "Taken Over")
        case .ended: String(localized: "Ended")
        case .unavailable: String(localized: "Unavailable")
        }
    }

    /// 橫幅說明。已連線時沒有(唯讀裝置說明只能看)。
    public var bannerText: String? {
        switch status {
        case .connected where isAwaitingIdentity:
            String(localized: "Checking that this is still the same conversation. You can’t type until then.")
        case .connected where isViewOnly && isSourceTerminal:
            String(localized: "This device is paired read-only. You can watch this screen but not type.")
        case .connected where isViewOnly: String(localized: "This device is paired read-only. You can watch this pane but not type.")
        case .connected where isResizedElsewhere:
            String(localized: "This terminal was resized on your host or another phone. Tap Take Over to fit it to this phone again.")
        case .connected where needsHostUpdateToFit: String(localized: "Update the host service to fit this terminal to your phone.")
        case .waitingForSize, .connecting, .connected: nil
        // 自己放開、等 resume() 接回的空檔不是連線中斷:不顯示橫幅(回前景到接回之間不閃出「重新連線」)。
        case .disconnected where isSuspended: nil
        case .disconnected where endedWithUnknownReason && isSourceTerminal:
            // 輸入結果不明時主機也是這樣結束:只提醒使用者看畫面,不重送。
            String(localized: "The connection ended and the reason isn’t known. What you typed last may not have arrived, so check the screen after reconnecting.")
        case .disconnected where endedWithUnknownReason:
            String(localized: "The connection ended and the reason isn’t known. Reconnect to pick up where this pane is now.")
        case .disconnected where isSourceTerminal:
            String(localized: "The connection dropped. Reconnect when the app on your host is running again.")
        case .disconnected: String(localized: "The connection dropped. Reconnect to pick up where this pane is now.")
        case .inUse: String(localized: "Someone is using this on the host. Tap Take Over to use it here.")
        case .takenOver: String(localized: "Another device took over this pane.")
        case .ended where isSourceTerminal: String(localized: "This agent’s terminal has closed.")
        case .ended: String(localized: "The program in this pane has exited.")
        case .unavailable(let reason): reason
        }
    }

    /// 來源終端機結束後,只有最新清單上仍是同一個 Agent 才給重新連線。
    public var canReconnect: Bool {
        guard !isSuspended else { return false }
        return switch status {
        case .disconnected: true
        case .ended, .unavailable: isSourceTerminal && sourceVerdict == .same
        default: false
        }
    }
    /// 只有被拒或被接管時才提供接管——首次開啟與重新連線都不自動搶(行為規格 §6.3)。
    public var canTakeOver: Bool {
        status == .inUse || status == .takenOver || (status == .connected && isResizedElsewhere && !isAwaitingIdentity)
    }
    /// 按鍵列與貼上是否可用。唯讀裝置只能看。
    public var isInteractive: Bool { status == .connected && !isViewOnly && !isAwaitingIdentity }
    /// 這條連線是唯讀裝置的(HTTPS 以 observe 接上)。
    public private(set) var isViewOnly = false
    /// 主機認得重播(#902):歷史在本機 scrollback,單指滑動由模擬器原生捲動;alternate screen 的程式仍收滾輪。
    /// 來源終端機的輸出是連續的,一般畫面的歷史本來就在模擬器裡,不靠重播。
    public var usesRemoteScroll: Bool {
        sizing == .deviceOwned && (chrome.programHandlesScroll || (!isSourceTerminal && !isLocalScrollback))
    }
    public var hasRemoteScrollGesture: Bool { true }
    public var scrollbackLines: Int? { Self.scrollbackLines }
    public var seesProgramModes: Bool { false }
    public var resizesWithKeyboard: Bool { false }

    // MARK: - 畫面

    /// 接上終端機模擬器。之前暫存的輸出依序補畫。
    public func attach(_ renderer: @escaping (Data) -> Void) {
        self.renderer = renderer
        let buffered = pending
        pending = []
        buffered.forEach(deliver)
    }

    /// 畫面依字級與邊界算出的格數。第一次回報時才開連線;之後去抖再送給主機。
    /// 回報的一律是手機放得下的格數(畫面照來源的欄列數排時也是);來源持有尺寸時只記下、不送。
    public func viewDidResize(columns: Int, rows: Int) {
        guard columns > 0, rows > 0 else { return }
        // 來源的終端機:主機把太小的格數拉到它的下限,照下限要,回來的畫面才不會被當成別處改的。
        let minimum = isSourceTerminal ? Self.sourceMinimum : TerminalGrid(columns: 1, rows: 1)
        measuredSize = TerminalGrid(columns: columns, rows: rows)
        size = TerminalGrid(
            columns: min(max(columns, minimum.columns), Self.maxColumns), rows: min(max(rows, minimum.rows), Self.maxRows))
        if status == .waitingForSize {
            connect(takeover: false, userOpened: true)
            return
        }
        guard fitsDevice else { return }
        resizeTask?.cancel()
        let debounce = resizeDebounce
        let sleep = sleep
        resizeTask = Task { [weak self] in
            try? await sleep(debounce)
            guard !Task.isCancelled, let self else { return }
            self.resizeTask = nil
            self.sendResizeIfNeeded()
            self.redrawAtHostSize()
        }
    }

    private func sendResizeIfNeeded() {
        guard sizing == .deviceOwned, let size, isInteractive, sentSize != size else { return }
        sentSize = size
        beginSettling()
        outbox?.yield(.input(.resize(columns: size.columns, rows: size.rows)))
    }

    /// 之前不能送、現在可以了:補送目前的格數。還在去抖就讓去抖送,不送中間的格數。
    private func catchUpResize() {
        guard resizeTask == nil else { return }
        sendResizeIfNeeded()
    }

    /// 剛要了新的格數:主機的畫面還要一會才跟上。過渡期一律用等的結束(不看畫面先後),
    /// 到了還不是要的格數就是主機停在別的尺寸。
    private func beginSettling() {
        guard isSourceTerminal, fitsDevice else { return }
        settleTask?.cancel()
        let sleep = sleep
        settleTask = Task { [weak self] in
            try? await sleep(Self.resizeSettle)
            guard !Task.isCancelled, let self else { return }
            self.settleTask = nil
            self.judgeHostSize()
            self.redrawAtHostSize()
        }
    }

    /// 主機的格數是不是手機要的:是就由手機持有;不是且過渡期已過,改由畫面決定並提供接管。
    private func judgeHostSize() {
        guard fitsDevice, let lastFrame else { return }
        if lastFrame == sentSize {
            isResizedElsewhere = false
        } else if settleTask == nil, !isResizedElsewhere {
            isResizedElsewhere = true
            resizeTask?.cancel()
            resizeTask = nil
            clearPendingScrolls()
        }
    }

    /// 主機沒有再送畫面時,模擬器仍照它最後一個畫面的格數排(容器的格數變了,舊內容才不會錯排)。
    private func redrawAtHostSize() {
        guard settleTask == nil, heldFrames == nil, renderer != nil, let lastFrame else { return }
        apply(grid(columns: lastFrame.columns, rows: lastFrame.rows))
    }

    // MARK: - 連線

    public func reconnect() {
        guard canReconnect else { return }
        connect(takeover: false)
    }

    public func takeOver() {
        guard canTakeOver else { return }
        // 還連著(尺寸被別處改掉):舊連線的 release 要先送完。
        if status == .connected { releaseControl() }
        connect(takeover: true)
    }

    /// 回到畫面(回到前景、切回這個 tab):離開時是自己放開的,就以同一組手機格數重新接上。
    /// 之後被別人佔著就停在「被佔用」並提供接管，不自動搶。
    public func resume() {
        guard isSuspended else { return }
        connect(takeover: false)
    }

    /// 等 release 送出、通道關閉:進背景時 App 要等它完成才能被系統凍結。
    public func released() async {
        await releaseTask?.value
    }

    /// 放開控制:送 release、關閉通道,Pane 在電腦上還原成原本的尺寸(離開畫面、App 進背景或鎖定)。
    /// 回到畫面時由 `resume()` 重新套用。
    public func hangUp() {
        isStatusBarExpanded = false
        earliestReported = false
        statusBarTask?.cancel()
        statusBarReads.reset()
        resizeTask?.cancel()
        resizeTask = nil
        replayTask?.cancel()
        replayDeadlineTask?.cancel()
        heldFrames = nil
        clearPendingScrolls()
        generation += 1
        releaseControl()
        switch status {
        case .connecting, .connected:
            status = .disconnected
            isSuspended = true
        default: break
        }
    }

    /// 放開控制:這一代的事件不再理會,release 送完由 `released()` 等。
    private func releaseControl() {
        generation += 1
        endSettling()
        outbox?.yield(.release)
        outbox?.finish()
        outbox = nil
        releaseTask = connectTask
    }

    // MARK: - 來源的同一個 Agent

    public func watchSourceAgent() async {
        guard isSourceTerminal, let updates = sourceUpdates else { return }
        async let _: Void = updates.liveUpdates.attach()
        for await agent in updates.changes(for: paneID) { await agentDidChange(agent) }
    }

    /// 清單上這個 Pane 的 Agent 變了。清單可能比連線時讀到的舊,不符時以最新快照確認才動手。
    package func agentDidChange(_ agent: Agent?) async {
        guard isSourceTerminal, pin != nil else { return }
        if status == .connected { pin?.adoptSession(from: agent) }
        if pin?.verdict(agent) == .same {
            settle(.same)
        } else {
            await confirmSourceAgent()
        }
    }

    private func confirmSourceAgent() async {
        let agent: Agent?
        do {
            agent = try await client.currentAgent(paneID: paneID)
        } catch {
            return // 讀不到快照時不下結論。
        }
        guard let pin else { return }
        settle(pin.verdict(agent))
    }

    private func settle(_ verdict: SourceAgentPin.Verdict) {
        sourceVerdict = verdict
        let wasAwaiting = isAwaitingIdentity
        isAwaitingIdentity = verdict == .unconfirmed
        // 等確認期間沒送出去的格數。
        if wasAwaiting, verdict == .same { catchUpResize() }
        switch verdict {
        case .replaced, .gone:
            releaseControl()
            isSuspended = false
            status = .unavailable(Self.refusal(for: verdict))
        case .same:
            // 之前不在清單上、現在回來了:改回「已結束」,給重新連線。
            if status == .unavailable(Self.refusal(for: .gone)) { status = .ended }
        case .unavailable, .unconfirmed:
            break
        }
    }

    private static func refusal(for verdict: SourceAgentPin.Verdict) -> String {
        verdict == .replaced
            ? String(localized: "This tab now has a different conversation. Go back to the chat list and open it again.")
            : String(localized: "This agent is no longer there. Go back to the chat list and open it again.")
    }

    /// 連線前讀最新快照:第一次記下這個 Agent,之後必須還是它。回傳要不要接上。
    private func mayAttach(generation: Int) async -> Bool {
        let agent: Agent?
        do {
            agent = try await client.currentAgent(paneID: paneID)
        } catch {
            finish(.disconnected, generation: generation)
            return false
        }
        guard self.generation == generation else { return false }
        if pin == nil, let agent, agent.source?.capabilities.contains(.terminal) == true { pin = SourceAgentPin(agent) }
        let verdict = pin?.verdict(agent) ?? (agent == nil ? .gone : .unavailable)
        sourceVerdict = verdict
        isAwaitingIdentity = false
        switch verdict {
        case .same: return true
        // 第一次打開時就沒有終端機(已結束、或來源沒開):說原因,不說成連線中斷。
        case .unavailable where pin == nil: finish(.unavailable(Self.cannotOpen), generation: generation)
        case .unavailable, .unconfirmed: finish(.disconnected, generation: generation)
        case .replaced, .gone: finish(.unavailable(Self.refusal(for: verdict)), generation: generation)
        }
        return false
    }

    /// `userOpened`:使用者剛打開終端機畫面,主機才會把電腦收回的終端機再排回手機尺寸;自動重接、回前景不帶。
    private func connect(takeover: Bool, userOpened: Bool = false) {
        guard let size else { return }
        outbox?.finish()
        generation += 1
        let generation = generation
        statusBarTask?.cancel()
        statusBarReads.reset()
        isSuspended = false
        endedWithUnknownReason = false
        bannerDetails = nil
        frameSequence.reset()
        status = .connecting
        sentSize = size
        lastFrame = nil
        isResizedElsewhere = false
        needsHostUpdateToFit = false
        endSettling()
        let userOpened = userOpened && isSourceTerminal
        let (outgoing, outbox) = AsyncStream<Outgoing>.makeStream()
        self.outbox = outbox
        let client = client
        let paneID = paneID
        // 放開後馬上接回:舊連線的 release 要先送完,否則可能晚到、把新接上的控制放掉。
        let previousRelease = releaseTask
        releaseTask = nil
        connectTask = Task { [weak self] in
            await previousRelease?.value
            let isSource = self?.isSourceTerminal == true
            if isSource, await self?.mayAttach(generation: generation) != true { return }
            var hostFits: Bool?
            if isSource { hostFits = await client.hostAdvertises(.agentTerminalFit) }
            let connection: PaneTerminalConnection
            do {
                connection = try await client.control(
                    target: paneID, columns: size.columns, rows: size.rows, takeover: takeover, userOpened: userOpened
                )
            } catch {
                self?.openFailed(error, generation: generation)
                return
            }
            if let self, self.generation == generation {
                self.isViewOnly = connection.isViewOnly
                if isSource {
                    self.fitsDevice = hostFits == true && !connection.isViewOnly
                    self.needsHostUpdateToFit = hostFits == false
                    self.beginSettling()
                }
                // 主機認得重播:先擋住 frame,等重播畫出再放行(連線與重連都一樣)。
                self.isLocalScrollback = false
                self.earliestReported = false
                self.heldFrames = connection.supportsReplay ? [] : nil
            }
            if connection.supportsReplay, let self, self.generation == generation {
                self.startReplay(connection, generation: generation)
            }
            // 輸入依序寫出:同一條連線只有這一個寫入者。
            let writer = Task {
                for await message in outgoing {
                    switch message {
                    case .bytes(let data): try? await connection.send(bytes: data)
                    case .input(let input): try? await connection.send(input)
                    case .release: await connection.release()
                    }
                }
                await connection.release()
            }
            // 讀事件另開:放開控制後(世代已換)寫入者要照常把 release 送完，不能被這裡取消。
            Task { [weak self] in
                for await event in connection.events {
                    guard let self, self.generation == generation else { return }
                    self.handle(event)
                }
                guard let self, self.generation == generation else { return }
                writer.cancel()
                self.endSettling()
                if self.status == .connecting || self.status == .connected {
                    self.status = .disconnected
                }
            }
            await writer.value
        }
    }

    private static var cannotOpen: String { String(localized: "This terminal can’t be opened. It may have already ended.") }

    /// 開不起來。來源明說開不了的直接講原因;其他(連線問題)當作中斷。
    private func openFailed(_ error: any Error, generation: Int) {
        guard isSourceTerminal else { return finish(.disconnected, generation: generation) }
        switch error {
        case HostServiceError.agentSourceUnavailable:
            finish(.unavailable(HostErrorText.message(for: error)), generation: generation)
        case HerdrError.herdr(let code, _) where HerdrError.actionNotDoneCodes.contains(code):
            finish(.unavailable(Self.cannotOpen), generation: generation)
        default:
            finish(.disconnected, generation: generation)
        }
    }

    private func handle(_ event: PaneTerminalEvent) {
        switch event {
        case .frame(let frame):
            if case .gap(let expected, let received) = frameSequence.observe(frame.seq) {
                Self.reportFrameGap(expected: expected, received: received)
            }
            screenMayHaveChanged(generation: generation)
            let wasElsewhere = isResizedElsewhere
            if isSourceTerminal {
                lastFrame = TerminalGrid(columns: frame.columns, rows: frame.rows)
                judgeHostSize()
            }
            if status == .connecting {
                status = .connected
                // 開啟期間尺寸變了：handshake 用的是舊格數，補送一次。
                sendResizeIfNeeded()
            } else if wasElsewhere, !isResizedElsewhere {
                catchUpResize()
            }
            render(Output(grid: grid(columns: frame.columns, rows: frame.rows), bytes: Self.emulatorBytes(of: frame.bytes, isFull: frame.full)))
        case .closed(let reason):
            noteUnknown(reason)
            endedWithUnknownReason = reason == .unknown
            finish(Self.status(for: reason, isSource: isSourceTerminal), generation: generation)
            confirmAfterEnding()
        case .disconnected:
            finish(.disconnected, generation: generation)
        case .failed(let reason, _, let message):
            unknownInterpretations.note(failure: reason, agent: "pane", to: diagnosticEvents)
            // 失敗原因不丟:主機回的 stderr 放進預設收起的「詳細資訊」(畫面不直接秀)。
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            bannerDetails = trimmed.isEmpty ? nil : trimmed
            finish(Self.failureStatus(for: reason), generation: generation)
            confirmAfterEnding()
        }
    }

    /// 主機說終端機結束了:讀一次最新快照,仍是同一個 Agent 才給重新連線。
    private func confirmAfterEnding() {
        guard isSourceTerminal, status != .disconnected else { return }
        sourceVerdict = nil
        Task { await confirmSourceAgent() }
    }

    /// 主機認不得的結束原因:只記類別,不記原文。
    private func noteUnknown(_ reason: TerminalCloseReason) {
        unknownInterpretations.note(closing: reason, agent: "pane", to: diagnosticEvents)
    }

    private static func failureStatus(for reason: TerminalFailureReason) -> Status {
        switch reason {
        case .herdrNotInstalled: .unavailable(String(localized: "herdr isn’t installed on this host."))
        case .hostUpdateRequired: .unavailable(String(localized: "Update the host service to see why this pane couldn’t open."))
        case .unknown: .unavailable(String(localized: "Couldn’t open this Pane."))
        }
    }

    /// frame 斷號:debug build 直接 assert 抓出漏 frame;release 不受影響(#897)。
    private static func reportFrameGap(expected: UInt64, received: UInt64) {
        #if DEBUG
        assertionFailure("Pane terminal frame seq gap: expected \(expected), received \(received)")
        #endif
    }

    private static func status(for reason: TerminalCloseReason, isSource: Bool) -> Status {
        switch reason {
        case .detached: .disconnected
        case .takenOver: .takenOver
        case .alreadyAttached: .inUse
        case .notFound where isSource:
            .unavailable(refusal(for: .gone))
        case .notFound: .unavailable(String(localized: "This pane no longer exists on the host."))
        case .exited: .ended
        // 原因不明(主機認不得):與自己放開的 detached 同樣可以重新連線,但畫面文字不同(`endedWithUnknownReason`)。
        case .unknown: .disconnected
        }
    }

    /// 要重播並設期限:主機宣告認得卻不回結束標記時,到了就放出暫存的 frame、退回逐列捲動並記診斷(#902)。
    private func startReplay(_ connection: PaneTerminalConnection, generation: Int) {
        replayTask?.cancel()
        replayDeadlineTask?.cancel()
        replayTask = Task { [weak self] in
            do {
                let replay = try await connection.replay()
                self?.applyReplay(replay, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                self?.diagnosticEvents?.record(.terminalReplay(code: "replay_failed"))
                self?.applyReplay(nil, generation: generation)
            }
        }
        let sleep = sleep
        replayDeadlineTask = Task { [weak self] in
            try? await sleep(Self.replayDeadline)
            guard !Task.isCancelled, let self, self.generation == generation, self.heldFrames != nil else { return }
            self.replayTask?.cancel()
            self.diagnosticEvents?.record(.terminalReplay(code: "replay_timeout"))
            self.applyReplay(nil, generation: generation)
        }
    }

    /// 重播回來:先重設再畫重播內容,接著補畫暫存的 frame;失敗(沒有重播)就只放行 frame,維持逐列捲動。
    private func applyReplay(_ replay: TerminalReplay?, generation: Int) {
        guard self.generation == generation, let held = heldFrames else { return }
        heldFrames = nil
        replayDeadlineTask?.cancel()
        if let replay {
            isLocalScrollback = true
            let grid = grid(columns: replay.columns, rows: replay.rows)
            if let replayRenderer {
                apply(grid)
                replayRenderer(replay)
            } else {
                deliver(Output(grid: grid, bytes: Self.replayReset + replay.bytes))
            }
        }
        held.forEach(deliver)
    }

    private func endSettling() {
        settleTask?.cancel()
        settleTask = nil
    }

    private func finish(_ status: Status, generation: Int) {
        guard self.generation == generation else { return }
        endSettling()
        heldFrames = nil
        replayTask?.cancel()
        replayDeadlineTask?.cancel()
        clearPendingScrolls()
        outbox?.finish()
        outbox = nil
        self.status = status
    }

    /// 一批輸出與它的來源格數(手機持有尺寸時是 `nil`)。
    private struct Output {
        let grid: TerminalGrid?
        let bytes: Data
    }

    /// 模擬器要照哪個格數排(`nil` 是跟著手機的容器)。來源的終端機:畫面不是手機容器放得下的格數就照畫面的。
    private func grid(columns: Int, rows: Int) -> TerminalGrid? {
        guard isSourceTerminal, columns > 0, rows > 0 else { return nil }
        let host = TerminalGrid(columns: min(columns, Self.maxColumns), rows: min(rows, Self.maxRows))
        return fitsDevice && host == measuredSize ? nil : host
    }

    private func apply(_ grid: TerminalGrid?) {
        guard grid != appliedGrid else { return }
        appliedGrid = grid
        gridRenderer?(grid)
    }

    private func render(_ output: Output) {
        if heldFrames != nil {
            heldFrames?.append(output)
            return
        }
        deliver(output)
    }

    private func deliver(_ output: Output) {
        if let renderer {
            apply(output.grid)
            renderer(output.bytes)
            return
        }
        pending.append(output)
        var total = pending.reduce(0) { $0 + $1.bytes.count }
        while total > Self.maxPendingBytes, pending.count > 1 {
            total -= pending.removeFirst().bytes.count
        }
    }

    // MARK: - 輸入

    /// 終端機模擬器送出的鍵盤輸入(軟體或硬體鍵盤)。鎖定了 Ctrl／Alt 時，下一個字元帶著修飾送出。
    public func type(_ data: Data) {
        guard isInteractive else { return }
        clearPendingScrolls()
        noteInput()
        if !modifiers.isEmpty, let text = String(data: data, encoding: .utf8), text.count == 1, let character = text.first {
            press(TerminalKey(typed: character))
            return
        }
        outbox?.yield(.bytes(data))
    }

    /// 按鍵列的一顆鍵。帶著鎖定中的修飾鍵編碼，送出後放開修飾鍵。
    public func press(_ key: TerminalKey, adding extraModifiers: TerminalModifiers, applicationCursor: Bool) {
        guard isInteractive else { return }
        clearPendingScrolls()
        noteInput()
        outbox?.yield(.bytes(modifiers.release(encoding: key, adding: extraModifiers, applicationCursor: applicationCursor)))
    }

    /// 切換黏著修飾鍵。
    public func toggle(_ modifier: TerminalModifiers) {
        modifiers.formSymmetricDifference(modifier)
    }

    /// 貼上：永遠包 bracketed paste 標記，由 herdr 依 Pane 的模式決定要不要保留(模擬器看不到 Pane 的模式)。
    public func paste(_ text: String, bracketed: Bool) {
        paste(text)
    }

    public func paste(_ text: String) {
        guard isInteractive, !text.isEmpty else { return }
        clearPendingScrolls()
        noteInput()
        let body = Data(text.utf8)
        guard body.count <= Self.maxPasteBytes else {
            notice = DisplayedError(String(localized: "This paste is too large to send to the terminal."), category: "Terminal", code: "pasteTooLarge")
            return
        }
        outbox?.yield(.input(.bytes(Data("\u{1B}[200~".utf8) + body + Data("\u{1B}[201~".utf8))))
    }

    /// 單指滑過 `rows` 列:排進捲動佇列(合併、限速、過期丟棄)，每列仍送一則 `lines: 1`(vim、less 一則只算一格)。
    public func scroll(_ direction: TerminalInput.ScrollDirection, rows: Int, column: Int, row: Int) {
        guard isInteractive, rows > 0, usesRemoteScroll else { return }
        pendingScrolls.removeAll { $0.direction != direction }
        let enqueuedAt = now()
        let entry = PendingScroll(direction: direction, column: max(0, column), row: max(0, row), enqueuedAt: enqueuedAt)
        pendingScrolls.append(contentsOf: Array(repeating: entry, count: rows))
        if pendingScrolls.count > Self.maxPendingScrollRows {
            pendingScrolls.removeFirst(pendingScrolls.count - Self.maxPendingScrollRows)
        }
        guard scrollPump == nil else { return }
        flushScroll()
        startScrollPump()  // 即使佇列已空也要有冷卻期,下一拍前的呼叫只排隊
    }

    /// 送出一拍的捲動:先丟掉過期的，再最多送 `maxScrollRowsPerTick` 列。
    package func flushScroll() {
        let cutoff = now()
        pendingScrolls.removeAll { cutoff - $0.enqueuedAt > Self.scrollExpiry }
        let batch = pendingScrolls.prefix(Self.maxScrollRowsPerTick)
        pendingScrolls.removeFirst(batch.count)
        for entry in batch {
            // 導覽列的「最底」只算實際送出的列:排隊中可能被丟(換方向、超上限、過期)。
            chrome.scrolled(entry.direction, rows: 1)
            outbox?.yield(.input(.scroll(entry.direction, lines: 1, column: entry.column, row: entry.row)))
        }
    }

    private func startScrollPump() {
        let sleep = sleep
        scrollPump = Task { [weak self] in
            while !Task.isCancelled {
                try? await sleep(Self.scrollTick)
                guard !Task.isCancelled, let self else { return }
                self.flushScroll()
                if self.pendingScrolls.isEmpty {
                    self.scrollPump = nil
                    return
                }
            }
        }
    }

    private func clearPendingScrolls() {
        pendingScrolls.removeAll()
        scrollPump?.cancel()
        scrollPump = nil
    }

    /// 實體鍵盤 Page Up／Down:一則 `page_key` 捲動，herdr 依 Pane 狀態捲主機 scrollback `rows` 列或送 Page 鍵給程式。
    public func scrollPage(_ direction: TerminalInput.ScrollDirection, rows: Int) {
        if sizing == .sourceOwned {
            press(direction == .up ? .pageUp : .pageDown)
            return
        }
        guard isInteractive, rows > 0, usesRemoteScroll else { return }
        chrome.scrolled(direction, rows: rows)  // 實體鍵盤翻頁也算離開最新(#922)
        outbox?.yield(.input(.scroll(direction, lines: rows, column: 0, row: 0, source: .pageKey)))
    }

    // MARK: - 字級

    public func setFontSize(_ size: Double) {
        fontSizing.set(size)
    }

    public func resetFontSize() {
        fontSizing.reset()
    }

    // MARK: - 連結

    /// 只開 http／https 連結;其他 scheme 一律忽略。
    public static func openableURL(_ link: String) -> URL? {
        TerminalLinks.openableURL(link)
    }

    private enum Outgoing {
        case bytes(Data)
        case input(TerminalInput)
        case release
    }
}
