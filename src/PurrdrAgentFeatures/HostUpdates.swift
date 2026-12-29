import Foundation
import Observation
import PurrdrCore

/// 讀到一份快照。
public struct SnapshotRead: Sendable, Equatable {
    /// 觸發這次讀取的事件指名的 pane。
    public var namedPanes: Set<String>
    /// 上一份之後有一段時間沒在收事件:狀態相同不代表沒變。
    public var followsGap: Bool
}

/// 主機更新來源：每台主機一個，訂閱 herdr 事件並維持最新的主機快照;畫面都從它讀，不各自讀快照(#160)。
@MainActor
@Observable
public final class HostUpdates {
    public enum Phase: Equatable {
        case loading
        case loaded
        /// 已連上,herdr 還沒準備好(#1580):不是讀不到。
        case herdrNotReady(HerdrUnreadiness)
        case failed(String)
    }

    public private(set) var phase: Phase = .loading {
        didSet {
            if phase == .loading, oldValue != .loading { connectingSince = now() }
            if phase != .loading { isQuietReconnect = false }
            if case .failed = phase {} else { failureDescriptor = nil }
            if diagnosticsObserver != nil, oldValue != phase { notePhaseChange() }
        }
    }

    /// 接上診斷觀察者時,從現在起算「連線中」的時間。
    private func observerAttached() {
        phaseChangedAt = ContinuousClock.now
        if phase == .loading { armStuckTimer() }
    }

    /// 診斷事件(#1211,只有中繼主機接上):連線狀態轉換、連線中超過 15 秒、被吞掉的失敗。只記固定代碼與毫秒,不改任何行為。
    public enum Diagnostic: Sendable, Equatable {
        /// 狀態轉換:`to` 是 `connecting`／`connected`／`failed`;`afterMilliseconds` 是上一個狀態停留多久。
        case phase(to: String, afterMilliseconds: Int)
        /// 一直停在連線中超過 `stuckThreshold`。
        case connectingStuck(elapsedMilliseconds: Int)
        /// 重新開始(再試一次、回前景)時吞掉的那次失敗(`reason` 是錯誤的固定代碼)。
        case failureSwallowed(reason: String)
    }

    /// 連線中多久算「卡住」。
    public static let stuckThreshold: Duration = .seconds(15)

    @ObservationIgnored public var diagnosticsObserver: (@MainActor (Diagnostic) -> Void)? {
        didSet { observerAttached() }
    }
    @ObservationIgnored private var phaseChangedAt = ContinuousClock.now
    @ObservationIgnored private var stuckTimer: Task<Void, Never>?

    private func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    private func notePhaseChange() {
        let now = ContinuousClock.now
        let name: String
        switch phase {
        case .loading: name = "connecting"
        case .loaded: name = "connected"
        case .herdrNotReady: name = "herdr_not_ready"
        case .failed: name = "failed"
        }
        diagnosticsObserver?(.phase(to: name, afterMilliseconds: milliseconds(now - phaseChangedAt)))
        phaseChangedAt = now
        stuckTimer?.cancel()
        stuckTimer = nil
        if phase == .loading { armStuckTimer() }
    }

    private func armStuckTimer() {
        stuckTimer?.cancel()
        let since = phaseChangedAt
        let sleep = self.sleep
        stuckTimer = Task { [weak self] in
            try? await sleep(Self.stuckThreshold)
            guard !Task.isCancelled, let self, self.phase == .loading else { return }
            self.diagnosticsObserver?(.connectingStuck(elapsedMilliseconds: self.milliseconds(ContinuousClock.now - since)))
        }
    }

    /// 最近一次讀取失敗的類別與錯誤碼(#689;不含訊息原文),給畫面的操作記錄用;不是失敗狀態時 `nil`。
    public private(set) var failureDescriptor: ErrorDescriptor?

    /// 最近一次讀取失敗的錯誤(主機詳細頁的分段診斷用);不是失敗狀態時 `nil`。
    package var failureError: (any Error)? {
        if case .failed = phase { return lastFailure }
        return nil
    }

    /// 回前景重撥中且手上有快取(#550):列表的「連線中」前幾秒不顯示。
    public private(set) var isQuietReconnect = false

    /// 回前景、連線已被丟棄時呼叫(#550):有快照就留著它,狀態回到連線中但先不顯示;
    /// 被丟掉的連線那次失敗不算讀不到。沒有快照時沒有東西可先顯示,照一般連線。
    public func beginQuietReconnect() {
        guard snapshot != nil else { return }
        isQuietReconnect = true
        isRestarting = true
        phase = .loading
        connectingSince = now()
    }

    /// 這次連線從什麼時候開始(`phase` 是 `.loading` 時才有意義;列表據此顯示「仍在連線」,#221)。
    public private(set) var connectingSince: Date

    /// 最後一次讀到快照的時間(主機 tab 離線時顯示「最後連線」,#392);還沒讀到過是 `nil`。
    public private(set) var lastLoadedAt: Date?

    /// 最後一次成功讀到的主機快照。讀取失敗時保留。
    public private(set) var snapshot: HostSnapshot?
    /// 最近一次讀到的其他對話來源狀態(herdr 沒好而丟錯時也更新,`snapshot` 不會)。
    public private(set) var agentSources: [AgentSourceStatus] = []

    /// 即時更新(`run()`),由所有顯示這台主機的畫面與視窗共用：iPad 多視窗時只跑一份(#31)。
    @ObservationIgnored public private(set) lazy var liveUpdates = SharedRun { [weak self] in await self?.run() }

    /// 要不要訂閱版面事件(#40:只有 Spaces 檢視要)。執行中改變時，關掉目前的訂閱、立刻用新的清單重新訂閱。
    public var subscribesToLayout = false {
        didSet { if subscribesToLayout != oldValue { endSubscription?() } }
    }

    /// 即時更新停著，等使用者按「再試一次」(取消了 Tailscale 重新驗證)。
    public private(set) var isWaitingForRetry = false

    /// 事件訂閱開著、而且訂閱開始後已經對帳過：`snapshot` 會隨事件更新，畫面不必自己讀快照(#163)。
    public private(set) var isSubscribed = false

    /// 快照讀取進行中又有事件到達：讀完後會再讀一次(期間的事件都併成這一次)。
    package private(set) var hasQueuedResync = false

    /// 訂閱收到(已轉送進觸發合併)的事件總數。事件是非同步送達的，測試要知道「送出的事件都處理完」才不會讓遲到的事件多出一次讀取(#719)。
    package private(set) var eventsReceived = 0

    /// 一個 Agent 的變化：先給目前的值(還沒讀到快照時等第一份),之後快照裡它有變才再給;不在快照裡是 `nil`。
    public func changes(for paneID: String) -> AsyncStream<Agent?> {
        let (stream, continuation) = AsyncStream<Agent?>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        let watcher = PaneWatcher(paneID: paneID, continuation: continuation)
        paneWatchers[id] = watcher
        if let snapshot { paneWatchers[id]?.publish(from: snapshot) }
        continuation.onTermination = { [weak self] _ in Task { @MainActor [weak self] in self?.paneWatchers[id] = nil } }
        return stream
    }

    @ObservationIgnored private var paneWatchers: [UUID: PaneWatcher] = [:]

    /// 每讀到一份快照給一次(Agent 列表據此更新預覽)。不等收的一方，快照讀取不被拖慢。
    public func snapshotReads() -> AsyncStream<SnapshotRead> {
        let (stream, continuation) = AsyncStream<SnapshotRead>.makeStream()
        let id = UUID()
        snapshotReaders[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor [weak self] in self?.snapshotReaders[id] = nil } }
        return stream
    }

    @ObservationIgnored private var snapshotReaders: [UUID: AsyncStream<SnapshotRead>.Continuation] = [:]

    /// 每讀到一份快照就同步呼叫(離線佇列重連後補送,#301)。
    @ObservationIgnored public var onSnapshot: (@MainActor (HostSnapshot) -> Void)?

    /// 每次連線建立(從連線中或失敗轉為已連線)呼叫一次;已連線期間的快照不呼叫(#1347)。
    @ObservationIgnored public var onConnected: (@MainActor () -> Void)?

    /// 已連線期間,主機從沒有其他來源變成有(例如電腦上剛接上)時呼叫;連線建立時就有的走 `onConnected`。
    @ObservationIgnored public var onAgentSourcesAppeared: (@MainActor () -> Void)?

    private let client: HerdrClient
    private let sleep: Sleep
    /// 訂閱期間定期重讀快照的計時(#810);與退避的 `sleep` 分開，測試才能各自控制。
    private let resyncSleep: Sleep
    private let now: @Sendable () -> Date
    @ObservationIgnored private var endSubscription: (() -> Void)?
    /// 等使用者按「再試一次」(`load()` 叫醒)。
    private let userRetry = WakeSignal()
    /// 退避等待;「重試」或網路恢復時叫醒(沒在退避時留給下一次，直接跳過)。
    private let retryDue: WakeSignal
    /// 快照讀取進行中。
    @ObservationIgnored private var isReading = false
    /// 還沒讀快照處理的事件指名的 pane。
    @ObservationIgnored private var pendingNamedPanes: Set<String> = []
    /// 還沒處理的事件裡有 `layout.updated` 以外的(它們不限速,#587)。
    @ObservationIgnored private var pendingNonLayoutEvent = false
    /// 版面事件限速的等待:等最小間隔,但其他事件一到就叫醒,不被版面限速拖慢(#587)。
    private let layoutThrottle: WakeSignal
    private let connection: HostConfiguration.Connection?
    /// 這一輪訂閱收到 ack 了(退避歸零)。
    @ObservationIgnored private var subscriptionStarted = false

    /// - Parameters:
    ///   - connection: 這台主機的連線方式,只用來寫讀不到時的說明。
    ///   - sleep: 退避用的等待;測試注入假的。
    ///   - resyncSleep: 訂閱期間每 30 秒重讀一次的計時;測試注入假的。
    ///   - now: 現在時間(連線多久了);測試注入假的。
    public init(
        client: HerdrClient, connection: HostConfiguration.Connection? = nil,
        sleep: @escaping Sleep = Sleeping.task, resyncSleep: @escaping Sleep = Sleeping.task,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.client = client
        self.connection = connection
        self.sleep = sleep
        self.resyncSleep = resyncSleep
        self.now = now
        connectingSince = now()
        retryDue = WakeSignal(sleep: sleep)
        layoutThrottle = WakeSignal(sleep: sleep)
    }

    /// 讀一次快照。即時更新因取消 Tailscale 重新驗證而停著時，改為讓它重新開始。
    public func load() async {
        if isWaitingForRetry {
            isWaitingForRetry = false
            phase = .loading
            userRetry.wake()
            return
        }
        do {
            try await refresh()
        } catch {
            fail(with: error)
        }
    }

    /// 現在向主機讀一份快照;讀不到是 `nil`(手上的舊快照不能拿來判斷「現在有沒有」)。連線失敗的處理仍由即時更新負責。
    public func readNow() async -> HostSnapshot? {
        do {
            try await refresh()
        } catch {
            return nil
        }
        return snapshot
    }

    /// 即時更新，直到所在的 task 被取消(行為規格 §3.7)。
    ///
    /// - 以手上快照的 Agent pane 訂閱每個 pane 的狀態改變與全主機事件;還沒有任何快照(第一次連上)時才先讀一次得知 pane
    ///   (herdr 的狀態事件必須指名 pane,沒有萬用字元)。
    /// - 每次(重)訂閱只在訂閱開始(ack)時讀一次快照對帳：事件不重播，ack 之前發生的只能靠這次讀到，ack 之後的由事件觸發，
    ///   所以 ack 是唯一既不漏又只讀一次的時點(訂閱前先讀，讀完到 ack 之間的變化會漏，還是得在 ack 再讀)。
    ///   重連時手上的 pane 可能已經不在、新的 Agent 也還沒訂閱：前者 herdr 以 `pane_not_found` 拒絕訂閱，就讀快照換成現有的
    ///   pane 立刻重訂;後者有 `pane.agent_detected`,ack 的對帳也會看到 pane 集合變了而重訂。
    /// - 同時只跑一個快照讀取，期間到達的事件合併成讀完後的「再一次」(不用固定延遲去抖)。
    /// - `events_lost`:立刻重新訂閱並重讀。
    /// - Agent pane 的集合變了，或換了檢視(`subscribesToLayout`):關掉舊的、用新清單重新訂閱。
    /// - 訂閱期間每 30 秒也重讀一次(#810):漏掉的事件不會讓列表停在舊狀態;讀取進行中不重複讀。
    /// - herdr 沒有事件訂閱(`herdrCapabilityMissing`):不算失敗，每 30 秒重讀。
    /// - 其他失敗：退避 1 秒起倍增、上限 30 秒;收到 ack 即歸零。
    /// - 使用者取消了 Tailscale 重新驗證或權杖失效：不自動重試，等「再試一次」。
    public func run() async {
        var failures = 0
        var needsSnapshot = snapshot == nil
        while !Task.isCancelled {
            var resubscribeNow = false
            let readBeforeSubscribing = needsSnapshot
            do {
                if needsSnapshot { try await followingRefresh() }
                needsSnapshot = false
                let panes = agentPaneIDs
                let layout = subscribesToLayout
                // herdr 還沒好(只列得出其他來源)時沒有 herdr 事件可訂。
                let subscribesToHerdr = snapshot?.herdrUnreadiness == nil
                let subscribesToSources = await client.hostAdvertises(.agentSources) == true
                var streams: [AsyncThrowingStream<HerdrEvent, any Error>] = []
                do {
                    if subscribesToHerdr {
                        streams.append(try await client.subscribe(
                            panes.map(EventSubscription.agentStatusChanged) + EventSubscription.hostWide + (layout ? EventSubscription.layout : [])))
                    }
                    // 來源變動要單獨一條訂閱,不能和 herdr 的事件混在一起。
                    if subscribesToSources { streams.append(try await client.subscribe([EventSubscription(.agentSourcesChanged)])) }
                } catch HostServiceError.herdrCapabilityMissing {
                    try await sleep(Self.pollingInterval)
                    needsSnapshot = true
                    hasEventGap = true
                    continue
                }
                if streams.isEmpty {
                    try await sleep(Self.pollingInterval)
                    needsSnapshot = true
                    hasEventGap = true
                    continue
                }
                let subscription = Self.merged(streams)
                subscriptionStarted = false
                pendingNamedPanes = []
                pendingNonLayoutEvent = false
                let triggers = coalesced(subscription)
                defer {
                    endSubscription?()
                    endSubscription = nil
                    isSubscribed = false
                    hasEventGap = true
                }
                for try await _ in triggers {
                    if subscriptionStarted { failures = 0 }
                    hasQueuedResync = false
                    let namedPanes = pendingNamedPanes
                    pendingNamedPanes = []
                    let layoutOnly = !pendingNonLayoutEvent
                    pendingNonLayoutEvent = false
                    try await followingRefresh(namedPanes: namedPanes)
                    // 拖動分隔線時 layout.updated 每一步都送:讀完後先等最小間隔,期間的事件併成下一次(尾端)讀取。
                    if layoutOnly, !pendingNonLayoutEvent { try await layoutThrottle.wait(atMost: Self.layoutMinimumInterval) }
                    if subscriptionStarted { isSubscribed = true }
                    if Set(agentPaneIDs) != Set(panes) || subscribesToLayout != layout || (snapshot?.herdrUnreadiness == nil) != subscribesToHerdr { break }
                }
                resubscribeNow = Set(agentPaneIDs) != Set(panes) || subscribesToLayout != layout
                    || (snapshot?.herdrUnreadiness == nil) != subscribesToHerdr
            } catch HerdrError.herdr(code: "events_lost", _) {
                resubscribeNow = true
            } catch HerdrError.herdr(code: "pane_not_found", _) where !subscriptionStarted && !readBeforeSubscribing {
                // 手上快照的 pane 已經不在：讀快照換成現有的 pane 再訂閱。剛讀過還這樣就照一般失敗退避。
                needsSnapshot = true
                resubscribeNow = true
            } catch let error as HostServiceError where error.requiresPairing {
                fail(with: error)
                await waitForUserRetry()
                if Task.isCancelled { return }
                failures = 0
                needsSnapshot = snapshot == nil
                continue
            } catch SSHConnectionError.tailscaleCheckCancelled {
                fail(with: SSHConnectionError.tailscaleCheckCancelled)
                await waitForUserRetry()
                if Task.isCancelled { return }
                // 取消後連線不再自己撥號(#831):使用者按了「再試一次」才放行,接著重連會再叫出驗證。
                await client.allowTailscaleCheckRetry()
                failures = 0
                needsSnapshot = snapshot == nil
                continue
            } catch {
                if Task.isCancelled { return }
                fail(with: error)
            }
            if Task.isCancelled { return }
            guard !resubscribeNow else { continue }
            failures += 1
            needsSnapshot = snapshot == nil
            do {
                try await backoff(Self.backoff(afterFailures: failures, error: lastFailure))
            } catch {
                return
            }
        }
    }

    /// 使用者按「重試」或網路恢復：正在退避就立刻重連;正在連就讓下一次退避直接跳過。
    public func retryNow() {
        retryDue.wake()
    }

    /// 使用者按「再試一次」(#221):讀不到的改回連線中並立刻重連;還在連的丟掉卡住的連線重新開始。
    public func retry() {
        // 取消 Tailscale 重新驗證而停著(#831):跟 `load()` 一樣讓即時更新重新開始。
        if isWaitingForRetry {
            isWaitingForRetry = false
            phase = .loading
            userRetry.wake()
            return
        }
        switch phase {
        case .failed:
            phase = .loading
            // 拆掉再建(#1211):失敗時連線可能還「開著」(半死),不重用它。
            let client = client
            Task { await client.disconnect() }
        case .loading:
            connectingSince = now()
            isRestarting = true
            let client = client
            Task { await client.disconnect() }
        case .loaded, .herdrNotReady:
            break
        }
        retryDue.wake()
    }

    /// 為了重新開始而丟掉連線：接下來那次失敗不算讀不到。
    @ObservationIgnored private var isRestarting = false

    /// 只有 `layout.updated` 觸發的讀取之間的最小間隔(#587):拖動分隔線時每一步都送,不限速會連續讀快照。
    package static let layoutMinimumInterval: Duration = .milliseconds(500)

    /// 沒有事件訂閱可用時重讀的間隔。
    package static let pollingInterval: Duration = .seconds(30)

    /// 1 秒起倍增、上限 30 秒。中繼模式的限制(裝置已滿、沒綁定)改等冷卻時間,不持續重撥(#980);
    /// 使用者按「再試一次」或網路恢復(`retryNow`)會提前結束等待。
    nonisolated package static func backoff(afterFailures failures: Int, error: (any Error)? = nil) -> Duration {
        if let relay = error as? RelayConnectionError, relay.isLimit {
            return .seconds(relay.retryDelay)
        }
        return .seconds(min(30, 1 << min(failures - 1, 5)))
    }

    /// 最近一次讀不到的原因(退避時間依它決定)。
    @ObservationIgnored private var lastFailure: (any Error)?

    /// herdr 的 Agent 的 Pane:只有它們能訂 herdr 的狀態事件。
    private var agentPaneIDs: [String] { snapshot?.agents.filter { $0.source == nil }.map(\.paneID) ?? [] }

    /// 有一段時間沒在收事件,還沒讀快照補上。訂閱一結束(或主機不能訂閱)就成立,只有更新迴圈自己讀到快照才清掉。
    @ObservationIgnored private var hasEventGap = true

    /// 更新迴圈的讀取:讀到就補上了缺口。
    private func followingRefresh(namedPanes: Set<String> = []) async throws {
        try await refresh(namedPanes: namedPanes)
        hasEventGap = false
    }

    private func refresh(namedPanes: Set<String> = []) async throws {
        isReading = true
        defer { isReading = false }
        let fresh: HostSnapshot
        do {
            fresh = try await client.hostSnapshot()
        } catch let error as HostServiceError {
            // 主機整個回「herdr 沒好」只發生在沒有其他來源時。
            if case .herdrUnavailable = error, !agentSources.isEmpty { agentSources = [] }
            throw error
        }
        let sourcesAppeared = agentSources.isEmpty && !fresh.agentSources.isEmpty
        // 來源狀態在丟錯之前記下:herdr 沒好、來源也不可用時,主機頁仍要拿得到。
        if agentSources != fresh.agentSources { agentSources = fresh.agentSources }
        if let reason = fresh.blockingHerdrUnreadiness { throw HostServiceError.herdrUnavailable(reason) }
        if snapshot != fresh { snapshot = fresh }
        isRestarting = false
        lastFailure = nil
        let isNewConnection = phase != .loaded
        if isNewConnection { phase = .loaded }
        lastLoadedAt = now()
        for id in paneWatchers.keys { paneWatchers[id]?.publish(from: fresh) }
        for reader in snapshotReaders.values { reader.yield(SnapshotRead(namedPanes: namedPanes, followsGap: hasEventGap)) }
        onSnapshot?(fresh)
        if isNewConnection {
            onConnected?()
        } else if sourcesAppeared {
            onAgentSourcesAppeared?()
        }
    }

    /// 幾條訂閱併成一條;任一條結束或失敗,整條跟著結束(上層重新訂閱)。
    private static func merged(_ streams: [AsyncThrowingStream<HerdrEvent, any Error>]) -> AsyncThrowingStream<HerdrEvent, any Error> {
        if streams.count == 1 { return streams[0] }
        let (merged, continuation) = AsyncThrowingStream<HerdrEvent, any Error>.makeStream()
        let forwards = streams.map { stream in
            Task {
                do {
                    for try await event in stream { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
        continuation.onTermination = { _ in forwards.forEach { $0.cancel() } }
        return merged
    }

    private static func isLayoutUpdated(_ event: HerdrEvent) -> Bool {
        if case .event(let name, nil) = event { return name == "layout_updated" || name == "layout.updated" }
        return false
    }

    /// 把訂閱的事件併成「要重讀」的觸發：最多暫存一個，讀取期間的事件都併進它。
    /// `endSubscription` 能從外面結束它(結束時取消轉送，關掉底層的訂閱通道)。
    private func coalesced(_ events: AsyncThrowingStream<HerdrEvent, any Error>) -> AsyncThrowingStream<Void, any Error> {
        let (stream, continuation) = AsyncThrowingStream<Void, any Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let forward = Task { @MainActor [weak self] in
            do {
                for try await event in events {
                    if event == .subscriptionStarted { self?.subscriptionStarted = true }
                    if !Self.isLayoutUpdated(event) {
                        self?.pendingNonLayoutEvent = true
                        if self?.layoutThrottle.isWaiting == true { self?.layoutThrottle.wake() }
                    }
                    if case .event(_, let paneID?) = event { self?.pendingNamedPanes.insert(paneID) }
                    if self?.isReading == true { self?.hasQueuedResync = true }
                    self?.eventsReceived += 1
                    continuation.yield()
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        let resync = Task { @MainActor [weak self] in
            while let resyncSleep = self?.resyncSleep, (try? await resyncSleep(Self.pollingInterval)) != nil, !Task.isCancelled {
                guard let self else { return }
                if isReading { continue }
                pendingNonLayoutEvent = true
                continuation.yield()
            }
        }
        continuation.onTermination = { _ in
            forward.cancel()
            resync.cancel()
        }
        endSubscription = { continuation.finish() }
        return stream
    }

    /// 退避等待：時間到，或有人要求立刻重試。
    private func backoff(_ duration: Duration) async throws {
        try await retryDue.wait(atMost: duration)
    }

    /// 等使用者按「再試一次」(`load()`);所在的 task 被取消時也結束。
    private func waitForUserRetry() async {
        isWaitingForRetry = true
        defer { isWaitingForRetry = false }
        try? await userRetry.wait(atMost: nil)
    }

    private func fail(with error: any Error) {
        if isRestarting {
            isRestarting = false
            let descriptor = ErrorDescriptor(error)
            diagnosticsObserver?(.failureSwallowed(reason: "\(descriptor.category).\(descriptor.code)"))
            return
        }
        failureDescriptor = ErrorDescriptor(error)
        lastFailure = error
        switch error {
        case HostServiceError.herdrUnavailable(let reason):
            phase = .herdrNotReady(reason)
        case HerdrError.herdr(_, let message):
            // 未知碼保留 herdr 原文(行為規格 §3.8)。
            phase = .failed(message)
        case is SSHConnectionError, is HostServiceError, is RelayConnectionError, BackendError.signedOut:
            phase = .failed(HostErrorText.message(for: error, savedHost: connection))
        default:
            phase = .failed(String(localized: "Couldn’t read this host’s status."))
        }
    }
}

/// 一個 `changes(for:)` 的訂閱者：只在它看的 Agent 改變時給值。
private struct PaneWatcher {
    let paneID: String
    let continuation: AsyncStream<Agent?>.Continuation
    private var last: Agent??

    init(paneID: String, continuation: AsyncStream<Agent?>.Continuation) {
        self.paneID = paneID
        self.continuation = continuation
    }

    mutating func publish(from snapshot: HostSnapshot) {
        let agent = snapshot.agents.first { $0.paneID == paneID }
        guard last != .some(agent) else { return }
        last = .some(agent)
        continuation.yield(agent)
    }
}
