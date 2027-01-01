import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH

/// 一台主機的登入 Shell 記憶(purrdr.host#208):離開畫面只是放開,shell 繼續在主機上跑;
/// 這裡記著它的 id,下次進畫面(新的 model)接上同一個。每台主機一份,放在 `HostMember` 上。
@MainActor
public final class LoginShellSlot {
    public var shellID: String?

    public init(shellID: String? = nil) {
        self.shellID = shellID
    }
}

/// 登入 Shell(行為規格 F13、GLOSSARY):背後沒有 herdr Pane。
///
/// 主機服務有 `login_shell` 能力時(SSH 與 HTTPS 一樣)shell 由主機服務持有:離開畫面、進背景、斷線只是放開,
/// 回來接上並重播離開期間的輸出,手動關閉(`closeSession()`)才結束。
/// 沒有能力時維持舊做法:對主機開 PTY(`pty-req` + `shell`),由 sshd 以登入模式執行使用者預設的 shell,掛斷就結束。
/// 尺寸改變以 `window-change` 送出(去抖 250 ms)。
///
/// 跟 Pane 終端機不同:bytes 直接進出 PTY,終端機模擬器看得到程式的模式(bracketed paste、滑鼠),
/// scrollback 也在本機，所以滑動交給模擬器自己捲。
@MainActor
@Observable
public final class LoginShellModel: TerminalSessionModel, TerminalTextSelecting, LocalScrollReporting, ProgramScrollReporting, NavigationBarHiding, LatestJumping {
    /// 格數上限(與 Pane 終端機相同)。
    static let maxColumns = 500
    static let maxRows = 200
    /// 貼上的上限。
    static let maxPasteBytes = 256 * 1024
    /// 模擬器接上前暫存的輸出上限，超過丟最舊的。
    static let maxPendingBytes = 2 * 1024 * 1024

    public private(set) var status: TerminalStatus = .waitingForSize
    public private(set) var modifiers: TerminalModifiers = []
    private var fontSizing: TerminalFontSizing
    public var fontSize: Double { fontSizing.current }
    public var defaultFontSize: Double { fontSizing.defaultSize }
    public var notice: DisplayedError?
    public let title: String
    public var usesRemoteScroll: Bool { false }
    /// 本機 scrollback 與 Pane 終端機一致(#1071)。
    public var scrollbackLines: Int? { PaneTerminalModel.scrollbackLines }
    /// 撞到每支裝置 3 個的上限時,主機上還開著的 shell,讓使用者挑一個關掉。
    public private(set) var openShells: [LoginShellSummary] = []
    public var seesProgramModes: Bool { true }
    /// 主機服務回報的程式輸入模式(`shell.input_modes`);沒收到(舊主機服務、SSH 的 PTY)是 `nil`,改看模擬器的模式。
    public private(set) var reportedInputModes: LoginShellInputModes?

    private let channel: any HostChannel
    /// 主機服務的登入 Shell;`nil` 只走 PTY。
    private let shells: (any LoginShellHosting)?
    private let slot: LoginShellSlot
    private let resizeDebounce: Duration
    /// 去抖用的等待;測試注入假的。
    private let sleep: Sleep
    private var size: (columns: Int, rows: Int)?
    private var sentSize: (columns: Int, rows: Int)?
    private var outbox: AsyncStream<Outgoing>.Continuation?
    /// 每開一個新 PTY 加一;舊 PTY 晚到的事件依此丟棄。
    private var generation = 0
    private var resizeTask: Task<Void, Never>?
    private var renderer: ((Data) -> Void)?
    private var replayRenderer: ((TerminalReplay) -> Void)?
    private var pending: [Data] = []
    /// 開不起來的原因(主機的錯誤)。
    private var failure: String?
    /// 這次連線走哪一條路;開連線時才決定(要問主機有沒有 `login_shell`)。
    private var mode: Mode = .undecided
    private var connection: LoginShellConnection?
    /// 是我們自己放開的(離開畫面、進背景),`resume()` 才會接回去。
    private var releasedByUs = false
    private var detachTask: Task<Void, Never>?
    /// 主機以 `too_slow` 放開時,退避後自動接回(#1110):連續失敗的次數、等待中的任務,與「這次結束是 too_slow」的記號。
    /// package 唯讀:測試以它等「穩定計時已歸零」這個效果(計時請求出現不等於效果已套用)。
    package private(set) var reattachFailures = 0
    private var reattachTask: Task<Void, Never>?
    /// 退避等待中(使用者可以不等、直接手動重新連線)。
    private var reattachPending = false
    /// 接回後穩定連線超過 `LoginShellReattachPolicy.stableAfter` 才把失敗次數歸零(持續過慢的連線不能每次都從頭退避)。
    private var stableTask: Task<Void, Never>?
    private var endedByTooSlow = false

    private enum Mode {
        case undecided, service, pty
    }

    public init(
        channel: any HostChannel, title: String, shells: (any LoginShellHosting)? = nil, slot: LoginShellSlot = LoginShellSlot(),
        resizeDebounce: Duration = .milliseconds(250),
        sleep: @escaping Sleep = Sleeping.task,
        fontSizeStore: any TerminalFontSizeStore = InMemoryTerminalFontSizeStore(),
        systemFontSize: @escaping () -> Double = { TerminalFontSize.default }
    ) {
        fontSizing = TerminalFontSizing(store: fontSizeStore, systemFontSize: systemFontSize)
        self.channel = channel
        self.shells = shells
        self.slot = slot
        self.title = title
        self.resizeDebounce = resizeDebounce
        self.sleep = sleep
    }

    // MARK: - 狀態

    public var statusText: String {
        switch status {
        case .waitingForSize, .connecting: String(localized: "Connecting…")
        case .connected: String(localized: "Connected")
        case .disconnected, .inUse, .takenOver: String(localized: "Connection Lost")
        case .ended: String(localized: "Ended")
        case .unavailable: String(localized: "Unavailable")
        }
    }

    public var bannerText: String? {
        switch status {
        case .waitingForSize, .connecting, .connected: nil
        case .disconnected, .inUse, .takenOver:
            failure.map { String(localized: "Couldn’t open the terminal on this host. \($0)") }
                ?? disconnectedText
        case .ended: String(localized: "The terminal session has ended.")
        case .unavailable(let reason): reason
        }
    }

    /// 連線中斷的說明:主機服務的 shell 還留在主機上(接回去就是原本那個),PTY 與還沒開成的才是重新開始。
    private var disconnectedText: String {
        if mode == .service, slot.shellID != nil {
            return String(localized: "The connection was lost, but your terminal is still running on the host. Reconnect to pick up where you left off.")
        }
        return String(localized: "The connection to this host was lost. Reconnect to start again.")
    }

    /// 連線中斷或 shell 結束後都可以再開一個新的 shell(舊的 shell 已經不在了)。
    /// 等自動接回的退避時也可以手動重新連線(取消等待、立即接上)。
    public var canReconnect: Bool { status == .disconnected || status == .ended || reattachPending }
    public var canTakeOver: Bool { false }

    // MARK: - 畫面

    public func attach(_ renderer: @escaping (Data) -> Void) {
        self.renderer = renderer
        let buffered = pending
        pending = []
        buffered.forEach(renderer)
    }

    /// 畫面登記重播的畫法:先重設、以重播的格數餵、再還原成手機的格數(與 Pane 終端機同一份套用邏輯)。
    public func attachReplayRenderer(_ renderer: @escaping (TerminalReplay) -> Void) {
        replayRenderer = renderer
    }

    public func viewDidResize(columns: Int, rows: Int) {
        guard columns > 0, rows > 0 else { return }
        size = (min(columns, Self.maxColumns), min(rows, Self.maxRows))
        if status == .waitingForSize {
            connect()
            return
        }
        resizeTask?.cancel()
        let debounce = resizeDebounce
        let sleep = sleep
        resizeTask = Task { [weak self] in
            try? await sleep(debounce)
            guard !Task.isCancelled else { return }
            self?.sendResizeIfNeeded()
        }
    }

    private func sendResizeIfNeeded() {
        guard let size, status == .connected, sentSize.map({ $0 != size }) ?? true else { return }
        sentSize = size
        outbox?.yield(.resize(columns: size.columns, rows: size.rows))
    }

    // MARK: - 連線

    public func reconnect() {
        guard canReconnect else { return }
        resetReattach()
        connect()
    }

    /// 取消等待中的接回、清掉失敗次數與 too_slow 記號(掛斷、手動重連、關閉都要從頭算)。
    private func resetReattach() {
        reattachTask?.cancel()
        reattachTask = nil
        stableTask?.cancel()
        stableTask = nil
        reattachPending = false
        reattachFailures = 0
        endedByTooSlow = false
    }

    public func takeOver() {}

    /// 掛斷。主機服務的 shell:只放開(shell 繼續跑,`resume()` 接回來);PTY:關閉(主機送 SIGHUP 給 shell),不會自動重連。
    public func hangUp() {
        resizeTask?.cancel()
        resetReattach()
        generation += 1
        if mode == .undecided, shells != nil, status == .connecting {
            // 還在問主機有沒有 login_shell 就被放開:回到畫面時重新決定並接上(之前不會記成自己放開的)。
            releasedByUs = true
        }
        if mode == .service {
            releasedByUs = true
            let connection = connection
            self.connection = nil
            detachTask = Task { await connection?.detach() }
        } else {
            outbox?.yield(.close)
        }
        outbox?.finish()
        outbox = nil
        switch status {
        case .connecting, .connected: status = .disconnected
        default: break
        }
    }

    /// 回到畫面:主機服務的 shell 接回去(重播離開期間的輸出);PTY 不重連。
    public func resume() {
        guard mode == .service || mode == .undecided, releasedByUs, status == .disconnected else { return }
        connect()
    }

    /// 等放開送出(進背景時 App 要等它完成才能被系統凍結)。
    public func released() async {
        await detachTask?.value
    }

    // MARK: - 手動關閉

    /// 可以手動關閉:只有主機服務的 shell(PTY 掛斷就結束了)。
    public var canCloseSession: Bool { mode == .service && connection != nil && status == .connected }

    /// 手動關閉:主機終止這個 shell。失敗時 shell 還在,留著 id 並提示,可以重新連線再試。
    public func closeSession() {
        guard canCloseSession, let connection else { return }
        resizeTask?.cancel()
        resetReattach()
        generation += 1
        self.connection = nil
        outbox?.finish()
        outbox = nil
        status = .disconnected
        Task { [weak self] in
            do {
                try await connection.close()
                self?.closedByUs()
            } catch {
                self?.closeFailed()
            }
        }
    }

    private func closedByUs() {
        slot.shellID = nil
        releasedByUs = false
        status = .ended
    }

    private func closeFailed() {
        // shell 還在:回到畫面或重新連線時接回去,不是新開一個。
        releasedByUs = true
        notice = DisplayedError(
            String(localized: "Couldn’t close the terminal. Try again."), category: "Terminal", code: "loginShellCloseFailed")
        status = .disconnected
    }

    /// 關掉主機上還開著的一個 shell(撞到上限時的出路),成功後重新連線;失敗留著清單並提示。
    public func closeOpenShell(id: String) {
        guard let shells else { return }
        Task { [weak self] in
            do {
                try await shells.closeLoginShell(id: id)
            } catch LoginShellError.notFound {
                // 已經不在了,當作關掉。
            } catch {
                self?.notice = DisplayedError(
                    String(localized: "Couldn’t close the terminal. Try again."), category: "Terminal", code: "loginShellCloseFailed")
                return
            }
            guard let self else { return }
            self.openShells.removeAll { $0.id == id }
            if self.slot.shellID == id { self.slot.shellID = nil }
            self.reconnect()
        }
    }

    private func loadOpenShells(_ shells: any LoginShellHosting) {
        Task { [weak self] in
            let listed: [LoginShellSummary]? = try? await shells.listLoginShells()
            self?.openShells = listed ?? []
        }
    }

    private func connect() {
        guard let size else { return }
        openShells = []
        outbox?.finish()
        generation += 1
        let generation = generation
        status = .connecting
        failure = nil
        sentSize = size
        releasedByUs = false
        let (outgoing, outbox) = AsyncStream<Outgoing>.makeStream()
        self.outbox = outbox
        let shells = shells
        let existing = slot.shellID
        Task { [weak self] in
            // 主機服務有 login_shell 才走它;問不到就當沒有,維持 PTY。
            var supported = false
            if let shells { supported = (try? await shells.supportsLoginShell()) ?? false }
            guard let self, self.generation == generation else { return }
            if supported, let shells {
                self.mode = .service
                await self.runService(shells, existing: existing, size: size, outgoing: outgoing, generation: generation)
            } else {
                self.mode = .pty
                await self.runPTY(size: size, outgoing: outgoing, generation: generation)
            }
        }
    }

    // MARK: 主機服務的 shell

    private func runService(
        _ shells: any LoginShellHosting, existing: String?, size: (columns: Int, rows: Int),
        outgoing: AsyncStream<Outgoing>, generation: Int
    ) async {
        let obtained: (LoginShellConnection, Bool)
        do {
            obtained = try await Self.obtain(shells, existing: existing, size: size)
        } catch {
            failed(error, generation: generation)
            return
        }
        let connection = obtained.0
        let startedNew = obtained.1
        guard self.generation == generation else {
            await connection.detach()
            return
        }
        self.connection = connection
        slot.shellID = connection.id
        // 原本的 shell 已經不在了:舊畫面不能留著疊在新 shell 上。
        if existing != nil, startedNew {
            render(Data([0x1B, 0x63]))
            // 畫面被清掉了,用一句話說明(主機服務重啟或 shell 已被關掉時會發生)。
            notice = DisplayedError(
                String(localized: "The previous terminal has ended. This is a new one."), category: "Terminal", code: "loginShellRestarted")
        }
        status = .connected
        sendResizeIfNeeded()
        let writer = Task {
            for await message in outgoing {
                switch message {
                case .bytes(let data): try? await connection.send(bytes: data)
                case .resize(let columns, let rows): try? await connection.resize(columns: columns, rows: rows)
                case .close: break
                }
            }
        }
        var ending: TerminalStatus = .disconnected
        for await event in connection.events {
            guard self.generation == generation else { break }
            if let result = handle(event) {
                ending = result
                break
            }
        }
        writer.cancel()
        // 記號只在這一輪有效:不論後面是不是提早返回都先取走,不留給下一次連線。
        let endedByTooSlow = self.endedByTooSlow
        self.endedByTooSlow = false
        stableTask?.cancel()
        stableTask = nil
        guard self.generation == generation, status == .connected else { return }
        outbox?.finish()
        outbox = nil
        self.connection = nil
        status = ending
        if endedByTooSlow { scheduleReattach() }
    }

    /// 主機以 `too_slow` 放開後的自動接回(#1110):依 `LoginShellReattachPolicy` 退避再接回同一個 shell;
    /// 等待期間顯示連線中。超過次數就停在「連線中斷」,由使用者手動重新連線。
    private func scheduleReattach() {
        guard let delay = LoginShellReattachPolicy.delay(afterFailures: reattachFailures) else {
            // 一直接不上或一直太慢:停在連線中斷,等使用者手動重新連線。
            reattachFailures = 0
            return
        }
        reattachFailures += 1
        status = .connecting
        reattachPending = true
        let expected = generation
        let sleep = sleep
        reattachTask?.cancel()
        reattachTask = Task { [weak self] in
            try? await sleep(delay)
            guard !Task.isCancelled, let self, self.generation == expected, self.status == .connecting else { return }
            self.reattachPending = false
            self.connect()
        }
    }

    private func armStableTimer() {
        guard reattachFailures > 0 else { return }
        stableTask?.cancel()
        let expected = generation
        let sleep = sleep
        stableTask = Task { [weak self] in
            try? await sleep(LoginShellReattachPolicy.stableAfter)
            guard !Task.isCancelled, let self, self.generation == expected, self.status == .connected else { return }
            self.reattachFailures = 0
        }
    }

    /// 接上開著的 shell;沒有、或主機說它不在了(`notFound`)就開新的。回傳是不是新開的。
    private static func obtain(
        _ shells: any LoginShellHosting, existing: String?, size: (columns: Int, rows: Int)
    ) async throws -> (LoginShellConnection, Bool) {
        // 沒有記著的 id(app 重開)就找回主機上這支裝置最近一個沒人接著的 shell,不留下孤兒。
        var target: String? = existing
        if target == nil, let listed = try? await shells.listLoginShells() {
            target = listed.filter { !$0.attached }.max { $0.openedAt < $1.openedAt }?.id
        }
        if let existing = target {
            do {
                return (try await shells.attachLoginShell(id: existing, columns: size.columns, rows: size.rows), false)
            } catch LoginShellError.notFound {
                // 落到下面開新的。
            }
        }
        return (try await shells.openLoginShell(columns: size.columns, rows: size.rows), true)
    }

    /// 處理一則事件;回傳非 `nil` 表示連線到此結束,以那個狀態收尾。
    private func handle(_ event: LoginShellEvent) -> TerminalStatus? {
        switch event {
        case .replay(let replay):
            // 接上了,但還不算穩定:穩定連線超過門檻才歸零(持續過慢的連線不能每次重播就從頭退避、無限重連)。
            armStableTimer()
            // 重設後餵歷史與目前畫面;格數是接上時帶的,與畫面一致。模式等主機接著回報。
            reportedInputModes = nil
            if let replayRenderer {
                // 畫面先重設、以重播的格數餵、再還原手機的格數(歷史與畫面是主機那個格數排的)。
                replayRenderer(replay)
            } else {
                render(PaneTerminalModel.replayReset + replay.bytes)
            }
            return nil
        case .output(let data):
            render(data)
            return nil
        case .inputModes(let modes):
            reportedInputModes = modes
            return nil
        case .detached(let reason):
            // shell 仍在主機上,可以再接上;too_slow(app 收太慢被主機放開)自動接回。
            endedByTooSlow = reason == "too_slow"
            return .disconnected
        case .disconnected:
            // shell 仍在主機上,可以再接上。
            return .disconnected
        case .closed:
            slot.shellID = nil
            return .ended
        }
    }

    // MARK: SSH 的 PTY

    private func runPTY(size: (columns: Int, rows: Int), outgoing: AsyncStream<Outgoing>, generation: Int) async {
        let session: any PTYSession
        do {
            session = try await channel.openPTY(PTYRequest(columns: size.columns, rows: size.rows))
        } catch {
            failed(error, generation: generation)
            return
        }
        guard self.generation == generation else {
            await session.close()
            return
        }
        status = .connected
        // 開啟期間尺寸變了：pty-req 用的是舊格數，補送一次。
        sendResizeIfNeeded()
        // 輸入依序寫出:同一個 PTY 只有這一個寫入者。
        let writer = Task {
            for await message in outgoing {
                switch message {
                case .bytes(let data): try? await session.write(data)
                case .resize(let columns, let rows): try? await session.resize(columns: columns, rows: rows)
                case .close: await session.close()
                }
            }
        }
        var ended: TerminalStatus = .ended
        do {
            for try await chunk in session.output {
                guard self.generation == generation else { break }
                render(chunk)
            }
        } catch {
            ended = .disconnected
        }
        writer.cancel()
        if self.generation == generation, status == .connected {
            outbox?.finish()
            outbox = nil
            status = ended
        }
    }

    private func failed(_ error: any Error, generation: Int) {
        guard self.generation == generation else { return }
        outbox?.finish()
        outbox = nil
        if let serviceError = error as? HostServiceError, serviceError == .readOnlyDevice {
            // 唯讀裝置不能開登入 Shell:專屬說明,不是連線錯誤,也不提供重新連線(#1110)。
            reattachFailures = 0
            status = .unavailable(LoginShellReadOnlyText.message)
            return
        }
        if let shellError = error as? LoginShellError, shellError == .limitReached {
            failure = String(localized: "This device already has 3 terminals open. Close one first.")
            if let hosting = shells { loadOpenShells(hosting) }
        } else {
            failure = HostErrorText.message(for: error)
        }
        status = .disconnected
        // 自動接回期間接不上:繼續退避重試(上限內)。
        if reattachFailures > 0 { scheduleReattach() }
    }

    private func render(_ bytes: Data) {
        if let renderer {
            renderer(bytes)
            return
        }
        pending.append(bytes)
        var total = pending.reduce(0) { $0 + $1.count }
        while total > Self.maxPendingBytes, pending.count > 1 {
            total -= pending.removeFirst().count
        }
    }

    // MARK: - 輸入

    public func type(_ data: Data) {
        guard isInteractive else { return }
        chrome.returnedToBottom()
        if !modifiers.isEmpty, let text = String(data: data, encoding: .utf8), text.count == 1, let character = text.first {
            press(TerminalKey(typed: character))
            return
        }
        outbox?.yield(.bytes(data))
    }

    public func press(_ key: TerminalKey, adding extraModifiers: TerminalModifiers, applicationCursor: Bool) {
        guard isInteractive else { return }
        chrome.returnedToBottom()
        // 主機回報了模式就以它為準(DECCKM、Kitty 旗標);沒回報照畫面傳來的(模擬器的模式)。
        let cursor: Bool = reportedInputModes?.applicationCursor ?? applicationCursor
        let kittyFlags: Int = reportedInputModes?.kittyKeyboardFlags ?? 0
        outbox?.yield(.bytes(modifiers.release(
            encoding: key, adding: extraModifiers, applicationCursor: cursor, kittyFlags: kittyFlags)))
    }

    public func toggle(_ modifier: TerminalModifiers) {
        modifiers.formSymmetricDifference(modifier)
    }

    /// 貼上：程式開了 bracketed paste 模式時才包標記(模擬器看得到 PTY 的模式)。
    public func paste(_ text: String, bracketed: Bool) {
        guard isInteractive, !text.isEmpty else { return }
        chrome.returnedToBottom()
        let body = Data(text.utf8)
        guard body.count <= Self.maxPasteBytes else {
            notice = DisplayedError(String(localized: "This paste is too large to send to the terminal."), category: "Terminal", code: "pasteTooLarge")
            return
        }
        outbox?.yield(.bytes(bracketed ? Data("\u{1B}[200~".utf8) + body + Data("\u{1B}[201~".utf8) : body))
    }

    /// 「選取文字」(#896):登入 Shell 的 scrollback 一直在本機,直接取本機 buffer;沒有主機端可讀。
    public var textSource: TerminalTextSource { .localBuffer }

    public func readHostText() async throws -> String? { nil }

    /// 登入 Shell 的滑動由模擬器自己捲 scrollback,不經 model。
    public func scroll(_ direction: TerminalInput.ScrollDirection, rows: Int, column: Int, row: Int) {}

    /// 登入 Shell 的 Page 鍵捲動由模擬器在本機做，不經 model。
    public func scrollPage(_ direction: TerminalInput.ScrollDirection, rows: Int) {}

    // MARK: - 頂列與回到最新(#1110)

    /// 與 Pane 終端機同一份規則(`TerminalChromeState`):往上捲離開最底就隱藏頂列並出現「回到最新」。
    /// 登入 Shell 的 scrollback 一直在本機,位移由畫面回報。
    private var chrome = TerminalChromeState()
    /// 畫面把本機捲到最底的動作(「回到最新」用)。
    private var localScroller: (() -> Void)?

    public var hidesNavigationBar: Bool { chrome.hidesNavigationBar }
    public func revealNavigationBar() { chrome.tapped() }
    public var isAwayFromLatest: Bool { chrome.isAwayFromLatest }

    public func jumpToLatest() {
        chrome.returnedToBottom()
        localScroller?()
    }

    public func setLocalScrollOffset(rows: Int) {
        var next = chrome
        next.setLocalOffset(rows: rows)
        if next != chrome { chrome = next }
    }

    public func attachLocalScroller(_ scroller: @escaping () -> Void) {
        localScroller = scroller
    }

    /// 實體鍵盤 Page 鍵捲本機緩衝(登入 Shell 沒有主機端的捲動)。
    public var scrollsPagesLocally: Bool { true }

    /// 畫面回報 alternate screen:程式自己處理捲動,沒有「最新」可回。
    public func setProgramHandlesScroll(_ handles: Bool) {
        var next = chrome
        next.setProgramHandlesScroll(handles)
        if next != chrome { chrome = next }
    }

    // MARK: - 字級

    public func setFontSize(_ size: Double) {
        fontSizing.set(size)
    }

    public func resetFontSize() {
        fontSizing.reset()
    }

    private enum Outgoing {
        case bytes(Data)
        case resize(columns: Int, rows: Int)
        case close
    }
}

/// `too_slow` 後自動接回的退避(#1110,協定建議):1、2、4、8、16 秒,最多 5 次;之後停下等使用者手動重新連線。
/// 接回後要穩定連線超過 `stableAfter` 才從頭算(收到重播不算:持續過慢的連線會一直 too_slow)。
enum LoginShellReattachPolicy {
    static let maximumAttempts = 5
    static let stableAfter: Duration = .seconds(30)

    static func delay(afterFailures failures: Int) -> Duration? {
        guard failures >= 0, failures < maximumAttempts else { return nil }
        return .seconds(1 << failures)
    }
}

/// 唯讀裝置不能開登入 Shell 的說明(#1110;給不熟悉技術的人看:只說現況與怎麼辦)。
enum LoginShellReadOnlyText {
    static var message: String {
        String(localized: "This device can only look, so it can’t open a terminal on this host.")
    }
}
