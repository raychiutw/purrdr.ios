import Foundation
import PurrdrCore

/// 對話紀錄來源交給聊天套用的增量(#684):時間軸怎麼變，加上這次之後的 metadata、進度與「往上還有沒有」。
package struct TranscriptDelta {
    package enum Timeline: Sendable {
        /// 時間軸不變(只有狀態,例如補讀途中或往上翻的讀取進行中)。
        case none
        /// 整份換掉(開啟、還原快取、清空、補讀完)。
        case rebuild([TranscriptMessage])
        /// 接在後面;`droppedOldest` 是同時修剪掉的最舊訊息數(沒修剪是 `nil`)。
        case append([TranscriptMessage], droppedOldest: Int?)
        /// 往上補(舊頁接在最前面)。
        case prepend([TranscriptMessage])
        /// 整份換成這串訊息但原地更新(聊天通道的增量更正了已有的訊息:列身分不變)。
        case replace([TranscriptMessage])
    }

    package var timeline: Timeline
    package var metadata: TranscriptMetadata
    package var progress: AgentProgress
    package var older: ConversationModel.Older
}

/// 對話紀錄來源(Transcript feed,#684、GLOSSARY「對話紀錄來源」):一個聊天持續從它的對話紀錄取得增量。
///
/// 綁定 Agent 的 session、經聊天通道(`conversation.*`,ADR-0024)取快照並跟隨最新、往前翻頁、修剪過舊的內容，並還原與寫入本機快取。
/// 主機沒有聊天通道能力時讀取失敗(需要更新主機服務),不退回逐行讀法。
/// 對外只交出帶原因的增量(`TranscriptDelta`:整份換掉、新增、往上補),由聊天套到對話時間軸;
/// 換了 session 或已經過期的讀取結果在這裡丟掉(世代檢查只在這個 module 內,各步驟用 `isCurrent`),不會交出去。
@MainActor
package final class TranscriptFeed {
    /// 來源交給聊天的事件。
    package enum Event {
        case delta(TranscriptDelta)
        /// 追蹤途中讀取失敗(目前的 session 才會交出)。
        case readFailed(any Error)
        /// 追蹤又收到內容:先前的讀取失敗橫幅可以收起。
        case recovered
        /// 主機換了這段對話的建議提示詞(`nil` 是拿掉);頁面沒帶欄位不會有這個事件。
        case suggestion(String?)
    }

    /// 一次 `read` 的結果。
    package enum ReadResult: Equatable {
        /// 已追上主機;新內容之後由追蹤送來(或下次輪詢讀)。
        case caughtUp
        /// 讀取途中換了 session(或解除綁定):結果已丟掉,什麼都沒交出。
        case superseded
        /// 讀取失敗(目前的 session)。找不到檔案、不只一個、壓縮的情況來源已自己放掉檔案。
        case failed(any Error)

        package static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.caughtUp, .caughtUp), (.superseded, .superseded): true
            default: false
            }
        }
    }

    // MARK: 設定

    private let reader: TranscriptReader
    private let cache: any ConversationCache
    private let chatKey: String
    /// 列表傳來的 session:快取只在與它相同時秒開或離線顯示(F5.3、#97)。
    private let knownKey: ConversationKey?
    private let clock: ConversationClock
    private let timings: ChatOpenTimings
    /// 這一次讀取的限額(#656):每次讀取當下才問,網路換了就用新的。
    private let readLimits: @MainActor () -> TranscriptReadLimits
    private let pageLines: Int

    package var onEvent: (@MainActor (Event) -> Void)?
    /// 對話紀錄的路徑出現或換了(清單要連同 session 內的 skill 一起重讀,#469)。
    package var onPathChange: (@MainActor (String) -> Void)?
    /// 聊天通道頁面的解碼在背景做(#498);測試用:每次背景計算開頭呼叫(在背景執行緒上)。
    package var onTranscriptWork: (@Sendable () -> Void)?
    /// 畫面跟隨尾端(由畫面告知)。只有跟隨中才修剪最舊的訊息:讀者正在看的不會被拿掉。
    package var isFollowingLatest = true

    /// 跟隨尾端時記憶體裡最多保留的訊息數(含往上翻的舊頁;與快取的上限相同)。超過時整段修剪最舊的，可以往上翻回來。
    package static let followingMessageLimit = CachedConversation.maxMessages
    /// 往上翻讀到的舊訊息上限:不跟隨最新時不修剪(使用者正在讀),以這個上限擋住無限成長;回到最新才丟掉舊頁。
    package static let scrollbackMessageLimit = 4 * CachedConversation.maxMessages
    /// 補讀單頁行數上限。
    package static let maximumBackfillPageLines = 1_600
    /// 開啟視窗沒有可讀訊息時最多往前補讀幾頁(#656;頁大小是限額的 `maxBytes`)。
    package static let maximumEmptyWindowPages = TranscriptReadLimits.conservative.emptyWindowBackfillPages
    /// 追蹤事件觸發的快取寫入最短間隔(秒);離開聊天時一定補寫(#510)。
    package static let cacheSaveInterval: TimeInterval = 5

    // MARK: 狀態

    /// 目前綁定的對話(沒有 session 的來源是 pane)。
    package private(set) var boundKey: ConversationKey?
    /// 目前綁定的 session id(herdr 或來源回報的);沒有 session 的來源是 `nil`。
    package var boundSessionID: String? { boundKey?.sessionID }
    /// 對話紀錄的方言:由綁定時的 Agent 設定檔決定,還沒綁定(例如只從快取還原)時沒有。
    package private(set) var dialect: TranscriptDialect?
    /// 讀的是哪一段對話，以及開啟視窗前面還有沒有的標記(0 沒有、1 有;游標由主機產生、不進這裡)。
    private var file: (location: ConversationLocation, windowStart: Int)? {
        didSet {
            guard let path = file?.location.transcriptPath, path != oldValue?.location.transcriptPath else { return }
            onPathChange?(path)
        }
    }
    /// 綁定中那段對話的來源(herdr 是 `nil`),寫快取時帶著。
    private var conversationSource: ConversationSource?
    /// 讀到這個聊天的快取:交出它記住的來源(不論內容有沒有被採用)。
    package var onCachedOrigin: (@MainActor (ConversationOrigin) -> Void)?
    /// 開啟視窗的內容與它所屬的對話鍵綁成同一個值:換了對話(`bind`)之後手上的還是舊鍵的內容,只顯示、寫不進快取。
    private struct Window {
        let key: ConversationKey
        var messages: [TranscriptMessage] = []
        var segments: [(start: Int, count: Int)] = []
        var metadata = TranscriptMetadata()
        /// 內容裡最後讀到的那一批開始讀時的清除次數(#1724);之後清除過就不寫進快取。
        private(set) var eraseGeneration: Int
        /// 清除之前讀到的訊息:留在畫面上,但不寫回快取。
        private(set) var erasedIDs: Set<String> = []

        init(
            key: ConversationKey, messages: [TranscriptMessage] = [], segments: [(start: Int, count: Int)] = [],
            metadata: TranscriptMetadata, eraseGeneration: Int
        ) {
            self.key = key
            self.messages = messages
            self.segments = segments
            self.metadata = metadata
            self.eraseGeneration = eraseGeneration
        }

        /// 併入一批訊息前呼叫(`messages` 還是併入前的);`generation` 是這批開始讀時的清除次數。
        mutating func admit(_ ids: [String], readAt generation: Int) {
            if generation > eraseGeneration {
                erasedIDs.formUnion(messages.map(\.id))
                eraseGeneration = generation
            }
            if generation < eraseGeneration {
                erasedIDs.formUnion(ids)
            } else {
                erasedIDs.subtract(ids)
            }
        }
    }
    private var window: Window?
    /// 開啟視窗與之後追蹤到的訊息(會寫入快取);讀取與快取的真相(分段、修剪、寫快取、重整都以它為準)。
    package var recent: [TranscriptMessage] { window?.messages ?? [] }
    /// `recent` 由哪幾段讀取組成(每段的 byte 起點與訊息數，依序、加總等於 `recent.count`)。修剪與寫快取都以整段為單位，
    /// 視窗起點因此是某一段的開頭，往上翻接得上、不缺訊息(#130)。
    package var segments: [(start: Int, count: Int)] { window?.segments ?? [] }
    /// 往上翻載入的舊訊息(不寫入快取)。
    package private(set) var olderMessages: [TranscriptMessage] = []
    package var metadata: TranscriptMetadata { window?.metadata ?? TranscriptMetadata() }
    package private(set) var progress = AgentProgress()
    package private(set) var older: ConversationModel.Older = .reachedStart
    /// 每次綁定新 session 遞增;晚到的舊 session 結果直接丟棄(R-B07)。
    package private(set) var generation = 0
    /// 整份換上(`reset`:快照、rewind)的次數。往前翻的請求在途中遇到整份換上時,回來的舊分支那一頁要丟掉。
    /// 不併進 `generation`:追蹤串流與開啟流程用 `generation` 判斷「這個 session 還是不是它」,整份換上時它們仍然有效。
    private var resetEpoch = 0

    /// 游標只放記憶體、原樣帶回、不解讀、不寫入快取檔。
    private var channelCursor: String?
    /// 目前載入的最前面往前翻用的游標,與開啟視窗最前面的游標(跟隨時修剪往上翻的舊頁後回到它)。
    package private(set) var olderCursor: String?
    private var windowOlderCursor: String?
    private var channelFollow: ActiveChannelFollow?

    private struct ActiveChannelFollow {
        let id: UUID
        let streamID: String
        let channel: any ConversationChannel
        let task: Task<Void, Never>
    }

    /// 並行定位(#661):列表已知這個聊天的對話目標時,在讀主機狀態的同時就先找對話檔。
    private var prefetchedLocate: (target: TranscriptTarget, task: Task<TranscriptFile, any Error>)?
    /// 對話紀錄各段依到達順序套用的鎖:解析在背景做,結果回主執行緒以增量交出。
    private let applyGate = TranscriptSerialGate()
    private var isLeaving = false
    /// 有追蹤內容停在離開中(測試用)。
    package var hasLeavingWaiters: Bool { !leavingWaiters.isEmpty }
    private var leavingWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var lastCacheSaveAt: Date?
    package private(set) var cacheIsDirty = false
    private var cacheNoted = false

    package init(
        reader: TranscriptReader, cache: any ConversationCache, chatKey: String, knownKey: ConversationKey?, clock: ConversationClock,
        readLimits: @escaping @MainActor () -> TranscriptReadLimits = { .conservative }, pageLines: Int, timings: OperationTimingSink?
    ) {
        self.reader = reader
        self.cache = cache
        self.chatKey = chatKey
        self.knownKey = knownKey
        self.clock = clock
        self.readLimits = readLimits
        self.pageLines = pageLines
        self.timings = ChatOpenTimings(sink: timings)
    }

    /// 對話紀錄在主機上的路徑(還沒定位、找不到檔案,或讀的是不透明參照時是 `nil`)。
    package var path: String? { file?.location.transcriptPath }
    /// 目前持有的全部訊息(往上翻的舊頁加開啟視窗與之後追蹤到的)。
    package var messages: [TranscriptMessage] { olderMessages + recent }

    // MARK: - 綁定

    /// 綁定到這個 Agent 的對話紀錄:session 換了(輪替,或回收 slot 中的新聊天)就丟掉舊的游標與快取、舊內容留著到新內容讀回來(#329)。
    /// 方言每次都以 Agent 設定檔給的為準。回傳是不是換了 session。
    /// 換 session 之後的第一份快照接得上原本的內容(`/branch`:分支沿用原訊息的 id;#1577)。
    package private(set) var continuesPreviousSession = false
    /// 換 session 時手上的內容,等新 session 的第一份快照來判斷接不接得上。
    @ObservationIgnored private var previousSessionMessages: [TranscriptMessage] = []

    package func bind(to target: TranscriptTarget) async -> Bool {
        var changed = false
        if boundKey != target.key {
            // F5.1 第 4 點。
            if boundKey != nil { await cache.remove(chatKey: chatKey) }
            // 並行定位(#661)的結果屬於這個 session 時留著(第一次綁定就是這樣),別的 session 的丟掉。
            if prefetchedLocate?.target.key != target.key { discardPrefetchedLocate() }
            let previous = boundKey != nil ? messages : []
            resetBinding(keepingDisplay: true)
            previousSessionMessages = previous
            continuesPreviousSession = false
            boundKey = target.key
            changed = true
        }
        dialect = target.dialect
        conversationSource = target.conversationSource
        return changed
    }

    /// 解除綁定:停止追蹤、讓進行中的讀取過期。`keepingDisplay` 時內容留到新內容讀回來,否則清空。
    package func unbind(keepingDisplay: Bool) {
        discardPrefetchedLocate()
        resetBinding(keepingDisplay: keepingDisplay)
    }

    private func resetBinding(keepingDisplay: Bool) {
        stopFollowing()
        resetChannelCursors()
        generation += 1
        boundKey = nil
        file = nil
        previousSessionMessages = []
        if keepingDisplay { return }
        clear()
    }

    /// 清掉持有的內容(沒有新內容可換上時,例如新 session 還沒有對話紀錄)。
    package func clear() {
        window = nil
        olderMessages = []
        progress = AgentProgress()
        older = .reachedStart
        resetChannelCursors()
        emitRebuild()
    }

    private func resetChannelCursors() {
        channelCursor = nil
        olderCursor = nil
        windowOlderCursor = nil
    }

    /// 最後一個畫面不在了:請主機關掉這個聊天的串流。下次開啟帶記憶體裡的游標重新開始。
    package func stopHostFollowing() async {
        stopChannelFollow()
    }

    // MARK: - 讀取

    /// 有沒有還沒被 `read` 用掉的先行定位。
    package var hasPrefetchedLocate: Bool { prefetchedLocate != nil }

    /// 列表已知對話目標時,不等主機狀態回來就先找對話檔(#661)。已經定位過就不送;上一輪沒用到的結果丟掉(可能過時)。
    /// 之後 `read` 的目標相同就沿用結果,不同(session 換了)就丟掉重找。
    package func prefetchLocate(_ target: TranscriptTarget) {
        // 不透明參照不用定位,沒有東西可以先做。
        guard file == nil, target.location != nil else { return }
        discardPrefetchedLocate()
        let reader = reader
        let timings = timings
        prefetchedLocate = (target, Task { try await Self.locateTranscript(target, reader: reader, timings: timings) })
    }

    private static func locateTranscript(
        _ target: TranscriptTarget, reader: TranscriptReader, timings: ChatOpenTimings
    ) async throws -> TranscriptFile {
        try await timings.timed("locate") { try await reader.locate(target) }
    }

    private func discardPrefetchedLocate() {
        prefetchedLocate?.task.cancel()
        prefetchedLocate = nil
    }

    /// 讀對話紀錄:還沒追蹤就定位並 `conversation.open` 取快照、之後由串流送增量;已在追蹤就不讀(新內容由串流送來)。
    /// `savesCache` 為 false 時讀完不寫快取(背景預讀自己決定值不值得存,#663)。
    package func read(_ target: TranscriptTarget, savesCache: Bool = true) async -> ReadResult {
        let channel: any ConversationChannel
        do {
            channel = try await reader.requireConversationChannel()
        } catch {
            return .failed(error)
        }
        return await readViaChannel(target, channel: channel, savesCache: savesCache)
    }

    private func saveCacheIfBound(to target: TranscriptTarget) async {
        if boundKey == target.key { await saveCache() }
    }

    /// 這次讀取還是不是目前的(沒換 session、沒解除綁定)。
    private func isCurrent(_ generation: Int) -> Bool { generation == self.generation }

    /// 找不到檔案、不只一個、壓縮了:放掉檔案(下次輪詢重新定位)。其他錯誤保留檔案與內容,下次輪詢重試。
    private func releaseFileIfGone(_ error: any Error) {
        switch error {
        case TranscriptReadError.absent, TranscriptReadError.ambiguous, TranscriptReadError.compressed: file = nil
        // 主機不認得手上的路徑(連線重建後主機端忘了定位,#1201):放掉,下一次讀取重新定位;卡在同一個壞參考會永遠讀不到。
        case is TranscriptReferenceFailure: file = nil
        default: break
        }
    }

    // MARK: - 跟隨最新

    /// 請主機關掉這個聊天的串流(離開、換 session 或解除綁定;之後的讀取以游標重新開啟)。
    package func stopFollowing() {
        stopChannelFollow()
    }

    // MARK: 離開中(返回列表的轉場)

    /// 畫面開始離開或回來時呼叫(聊天列表的 `viewWillDisappear`／`viewWillAppear`)。
    /// 離開中每則追加都讓整個聊天畫面重算與重排,全塞進返回動畫(開頭停滯、尾段凍結),而這個畫面馬上就釋放;
    /// 所以暫停套用,回來(取消返回、從子頁回來)再接上。
    package func setLeaving(_ leaving: Bool) {
        guard isLeaving != leaving else { return }
        isLeaving = leaving
        if !leaving {
            let waiters = leavingWaiters
            leavingWaiters = [:]
            for waiter in waiters.values { waiter.resume() }
        }
    }

    /// 測試用(#1676):有內容因為離開中而扣著沒套用。「離開中不套用」的測試靠它確知訊息已經收到,不必固定等一段時間。
    var isHoldingUpdatesForTesting: Bool { !leavingWaiters.isEmpty }

    /// 離開中就等到回來或被取消。
    private func waitWhileLeaving() async {
        guard isLeaving else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if isLeaving, !Task.isCancelled {
                    leavingWaiters[id] = continuation
                } else {
                    continuation.resume()
                }
            }
        } onCancel: {
            Task { @MainActor in self.leavingWaiters.removeValue(forKey: id)?.resume() }
        }
    }

    // MARK: - 往上翻

    /// 讀上一頁(F5.4):用 `older_cursor` 往前接。失敗靜默;session 改變後才到的頁丟棄(R-B05)。
    package func loadOlder() async {
        guard let channel = try? await reader.requireConversationChannel() else { return }
        await loadOlderViaChannel(channel)
    }

    // MARK: - 聊天通道(ADR-0024、#824)

    /// 通道讀法:定位對話檔後 `conversation.open` 取快照並追蹤;已在追蹤就不讀(新內容由串流送來)。
    /// 斷線或串流結束後的下一次讀取以記憶體裡的游標重新開啟,主機游標失效時回 `reset` 快照整份換上。
    private func readViaChannel(_ target: TranscriptTarget, channel: any ConversationChannel, savesCache: Bool) async -> ReadResult {
        let generation = generation
        let eraseGeneration = cache.eraseGeneration
        var attempted: ConversationLocation?
        do {
            if channelFollow == nil || file == nil {
                let location = try await channelLocation(for: target)
                attempted = location
                guard isCurrent(generation) else { return .superseded }
                let limits = readLimits()
                let cursor = channelCursor
                let stream = try await timings.timed("conversationOpen") {
                    try await channel.openConversation(
                        location, limit: limits.openLines, maxBytes: limits.maxBytes > 0 ? limits.maxBytes : nil, cursor: cursor)
                }
                guard isCurrent(generation) else {
                    await channel.closeConversation(streamID: stream.streamID)
                    return .superseded
                }
                stopChannelFollow()
                if file?.location != location { file = (location, 0) }
                await applyChannelPage(stream.page, replacing: cursor == nil || stream.page.reset, generation: generation, eraseGeneration: eraseGeneration)
                guard isCurrent(generation) else {
                    await channel.closeConversation(streamID: stream.streamID)
                    return .superseded
                }
                if stream.ended == nil { startChannelFollow(stream, channel: channel, generation: generation) }
                try await backfillChannelUntilMessages(channel, location: location, generation: generation)
            }
        } catch {
            guard isCurrent(generation) else { return .superseded }
            let failure = TranscriptReferenceFailure.classify(error, attempted: attempted)
            releaseFileIfGone(failure)
            if savesCache { await saveCacheIfBound(to: target) }
            return .failed(failure)
        }
        guard isCurrent(generation) else { return .superseded }
        if savesCache { await saveCacheIfBound(to: target) }
        return .caughtUp
    }

    /// 這次要讀哪一段對話:路徑已定位(含從快取還原)就沿用,否則向主機定位。
    private func channelLocation(for target: TranscriptTarget) async throws -> ConversationLocation {
        try await target.conversationLocation { _ in
            // 只沿用有路徑的;手上的不透明參照不是這個目標的位置。
            if let path = file?.location.transcriptPath { return path }
            if let prefetched = prefetchedLocate, prefetched.target == target {
                prefetchedLocate = nil
                return try await prefetched.task.value.path
            }
            discardPrefetchedLocate()
            return try await Self.locateTranscript(target, reader: reader, timings: timings).path
        }
    }

    private func startChannelFollow(_ stream: ConversationStream, channel: any ConversationChannel, generation: Int) {
        let id = UUID()
        let task = Task { await self.consumeChannelUpdates(stream.updates, generation: generation, id: id) }
        channelFollow = ActiveChannelFollow(id: id, streamID: stream.streamID, channel: channel, task: task)
    }

    /// 停止追蹤並請主機關掉這個串流(只關 `conversation.open` 開的)。
    private func stopChannelFollow() {
        guard let follow = channelFollow else { return }
        channelFollow = nil
        follow.task.cancel()
        let channel = follow.channel
        let streamID = follow.streamID
        Task { await channel.closeConversation(streamID: streamID) }
    }

    /// 套用串流送來的增量;串流結束或失敗後放掉追蹤,下次讀取重新開啟。
    private func consumeChannelUpdates(
        _ updates: AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>, generation: Int, id: UUID
    ) async {
        do {
            for try await update in updates {
                guard isCurrent(generation), !Task.isCancelled else { break }
                let eraseGeneration = cache.eraseGeneration
                await waitWhileLeaving()
                guard isCurrent(generation), !Task.isCancelled else { break }
                await applyChannelPage(update.page, replacing: update.page.reset, generation: generation, eraseGeneration: eraseGeneration)
                onEvent?(.recovered)
                await saveCacheThrottled()
                if update.ended != nil { break }
                if windowIsOverGrown() {
                    // 視窗長太大又無法修剪(往前游標只對得上快照開頭):丟掉游標,下次讀取開新快照。
                    channelCursor = nil
                    break
                }
            }
        } catch is CancellationError {
        } catch {
            if isCurrent(generation) { onEvent?(.readFailed(error)) }
        }
        guard let follow = channelFollow, follow.id == id else { return }
        channelFollow = nil
        if channelCursor == nil { Task { await follow.channel.closeConversation(streamID: follow.streamID) } }
    }

    /// 跟隨最新時,追蹤累積的訊息超過上限加一個開啟視窗。
    private func windowIsOverGrown() -> Bool {
        isFollowingLatest && recent.count > Self.followingMessageLimit + readLimits().openLines
    }

    /// 往前一頁起點的標記:快取只需要知道前面還有沒有(游標不進快取)。
    private func windowMarker(hasOlder: Bool) -> Int { hasOlder ? 1 : 0 }

    /// 套用一頁:`replacing` 時整份換上(快照、reset),否則依 id 加入或取代。
    private func applyChannelPage(
        _ page: HostServiceProtocol.ConversationPage, replacing: Bool, generation: Int, eraseGeneration: Int
    ) async {
        await applyGate.run {
            guard isCurrent(generation) else { return }
            let decoded = await TranscriptProcessing.decodeChannelPage(page, probe: onTranscriptWork)
            guard isCurrent(generation), let key = boundKey else { return }
            // 手上的內容屬於別的對話:這一頁只能整份換上。
            let replacing = replacing || window?.key != key
            var next = replacing ? Window(key: key, metadata: metadata, eraseGeneration: eraseGeneration) : window!
            var snapshotPage = page
            if replacing { snapshotPage.reset = true }
            if let cursor = page.cursor { channelCursor = cursor }
            // 整頁重來卻沒帶建議:舊的那一句不屬於這一份內容。
            if let suggestion = page.suggestion { onEvent?(.suggestion(suggestion.text)) } else if page.reset { onEvent?(.suggestion(nil)) }
            next.metadata = ConversationPageDecoding.metadata(applying: snapshotPage, to: next.metadata)
            progress = ConversationPageDecoding.progress(applying: snapshotPage, to: progress)
            if replacing {
                resetEpoch &+= 1
                next.messages = ConversationPageDecoding.merge(decoded, into: []).merged
                // 快照還是空的(新 session 剛開始寫):留著舊內容等之後的內容來比對。
                olderMessages = next.messages.isEmpty ? [] : historyContinued(by: next.messages)
                olderCursor = page.olderCursor
                windowOlderCursor = page.olderCursor
                let hasOlder = olderCursor != nil
                next.segments = [(windowMarker(hasOlder: hasOlder), next.messages.count)]
                window = next
                file?.windowStart = windowMarker(hasOlder: hasOlder)
                older = hasOlder ? .available : .reachedStart
                emitRebuild()
                return
            }
            next.admit(decoded.map(\.id), readAt: eraseGeneration)
            let olderCount = olderMessages.count
            let merge = ConversationPageDecoding.merge(decoded, into: olderMessages + next.messages)
            olderMessages = Array(merge.merged.prefix(olderCount))
            next.messages = Array(merge.merged.dropFirst(olderCount))
            if !merge.added.isEmpty { next.segments.append((windowMarker(hasOlder: true), merge.added.count)) }
            window = next
            let dropped = trimScrollbackIfFollowing()
            if !previousSessionMessages.isEmpty, !recent.isEmpty {
                olderMessages = historyContinued(by: recent)
                if !olderMessages.isEmpty {
                    emitRebuild()
                    return
                }
            }
            if merge.replacedExisting {
                emit(.replace(olderMessages + recent))
            } else {
                emit(.append(merge.added, droppedOldest: dropped))
            }
        }
    }

    /// 換 session 後的第一份快照:有任何一則與原本的內容完全相同,就是同一段對話的分支——
    /// 留下快照起點之前、已經讀到的內容(往上翻的位置不丟)。不相干的聊天(回收的 Pane)一則都不會相同。
    private func historyContinued(by snapshot: [TranscriptMessage]) -> [TranscriptMessage] {
        let previous = previousSessionMessages
        previousSessionMessages = []
        let byID = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        guard previous.contains(where: { byID[$0.id] == $0 }),
              let start = previous.firstIndex(where: { byID[$0.id] != nil })
        else { return [] }
        continuesPreviousSession = true
        return Array(previous[..<start])
    }

    /// 跟隨最新且訊息超過上限:丟掉往上翻的舊頁,往前游標回到開啟視窗最前面的(視窗本身不修剪,游標對不上)。
    private func trimScrollbackIfFollowing() -> Int? {
        guard isFollowingLatest, !olderMessages.isEmpty, olderMessages.count + recent.count > Self.followingMessageLimit else { return nil }
        let droppedMessageCount = olderMessages.count
        olderMessages = []
        olderCursor = windowOlderCursor
        older = olderCursor != nil ? .available : .reachedStart
        return droppedMessageCount
    }

    /// 開啟視窗沒有可讀訊息但前面還有:一頁一頁往前讀到有為止(#418 的通道版),有頁數上限。
    private func backfillChannelUntilMessages(_ channel: any ConversationChannel, location: ConversationLocation, generation: Int) async throws {
        var pages = 0
        let epoch = resetEpoch
        let limits = readLimits()
        defer { if pages > 0, isCurrent(generation) { emitRebuild() } }
        while !Self.hasReadableMessage(in: olderMessages + recent), older == .available, let cursor = olderCursor,
            pages < limits.emptyWindowBackfillPages
        {
            pages += 1
            let lines = min(pageLines << min(pages - 1, 4), max(pageLines, Self.maximumBackfillPageLines))
            let eraseGeneration = cache.eraseGeneration
            let page = try await timings.timed("conversationOlder#\(pages)") {
                try await channel.readOlderConversation(
                    location, cursor: cursor, limit: lines, maxBytes: limits.maxBytes > 0 ? limits.maxBytes : nil)
            }
            guard isCurrent(generation), epoch == resetEpoch else { return }
            await prependChannelPage(page, generation: generation, epoch: epoch, eraseGeneration: eraseGeneration, intoWindow: true)
        }
    }

    /// 往上翻一頁(`older_cursor`);沒有游標了就是到頂。失敗靜默,過期的頁丟掉。
    private func loadOlderViaChannel(_ channel: any ConversationChannel) async {
        guard older == .available, let location = file?.location, var cursor = olderCursor else { return }
        let generation = generation
        let epoch = resetEpoch
        let maxBytes = readLimits().maxBytes
        older = .loading
        emit(.none)
        do {
            while true {
                let eraseGeneration = cache.eraseGeneration
                let page = try await channel.readOlderConversation(
                    location, cursor: cursor, limit: pageLines, maxBytes: maxBytes > 0 ? maxBytes : nil)
                guard isCurrent(generation), epoch == resetEpoch else { return }
                // 整頁都是手上已有的訊息(`/branch` 後保留的舊訊息,游標是新快照的):直接讀下一頁,
                // 翻一次一定看得到新內容或到頂(#1577)。
                if !page.reset, let next = page.olderCursor, next != cursor, await isAlreadyLoaded(page) {
                    guard isCurrent(generation), epoch == resetEpoch else { return }
                    olderCursor = next
                    cursor = next
                    continue
                }
                await prependChannelPage(page, generation: generation, epoch: epoch, eraseGeneration: eraseGeneration)
                return
            }
        } catch {
            guard isCurrent(generation), epoch == resetEpoch else { return }
            older = .available
            emit(.none)
        }
    }

    private func isAlreadyLoaded(_ page: HostServiceProtocol.ConversationPage) async -> Bool {
        let decoded = await TranscriptProcessing.decodeChannelPage(page, probe: onTranscriptWork)
        let known = Set((olderMessages + recent).map(\.id))
        return decoded.isEmpty ? false : ConversationPageDecoding.merge(decoded, into: []).merged.allSatisfy { known.contains($0.id) }
    }

    /// 把往前翻的一頁接在最前面;主機回 `reset`(游標對不上)時整份換上。
    private func prependChannelPage(
        _ page: HostServiceProtocol.ConversationPage, generation: Int, epoch: Int, eraseGeneration: Int, intoWindow: Bool = false
    ) async {
        if page.reset {
            await applyChannelPage(page, replacing: true, generation: generation, eraseGeneration: eraseGeneration)
            return
        }
        await applyGate.run {
            guard isCurrent(generation), epoch == resetEpoch else { return }
            let decoded = await TranscriptProcessing.decodeChannelPage(page, probe: onTranscriptWork)
            guard isCurrent(generation), epoch == resetEpoch else { return }
            let known = Set((olderMessages + recent).map(\.id))
            let olderPage = ConversationPageDecoding.merge(decoded, into: []).merged.filter { !known.contains($0.id) }
            let hasOlder = page.olderCursor != nil
            if intoWindow {
                window?.admit(olderPage.map(\.id), readAt: eraseGeneration)
                window?.messages.insert(contentsOf: olderPage, at: 0)
                window?.segments.insert((windowMarker(hasOlder: hasOlder), olderPage.count), at: 0)
                windowOlderCursor = page.olderCursor
            } else {
                olderMessages = olderPage + olderMessages
            }
            olderCursor = page.olderCursor
            file?.windowStart = windowMarker(hasOlder: hasOlder)
            older = hasOlder ? .available : .reachedStart
            if older == .available, !intoWindow, olderMessages.count >= Self.scrollbackMessageLimit { older = .scrollbackLimitReached }
            emit(intoWindow ? .none : .prepend(olderPage))
        }
    }

    // MARK: - 快取

    /// 快取符合列表給的 session(沒給時只看解析器版本)。
    private func matchesKnownSession(_ cached: CachedConversation) -> Bool {
        knownKey.map { cached.matches(sessionID: $0.stamp) } ?? (cached.parserVersion == CachedConversation.parserVersion)
    }

    /// 快取符合列表給的 session 且值得還原。
    private func accepts(_ cached: CachedConversation) -> Bool {
        matchesKnownSession(cached) && Self.isWorthRestoring(cached)
    }

    /// 同步還原記憶體層裡這個聊天最近的內容(打開時第一幀就有內容,不閃骨架)。回傳有沒有還原。
    @discardableResult
    package func restoreFromMemory() -> Bool {
        guard let cached = cache.cachedConversation(chatKey: chatKey) else { return false }
        noteCache(cached)
        guard accepts(cached) else { return false }
        restore(cached, eraseGeneration: cache.eraseGeneration)
        return true
    }

    /// 列表傳來的 session 與快取相同時，載入快取並從游標續讀(F5.3 第 1 點)。回傳有沒有還原。
    /// 列表還沒給 session(冷啟動、從推播打開)時也先還原這個聊天上次的快取(#356):之後快照回報的 session 不同，
    /// 綁定新 session 時丟掉快取，舊內容留著到新內容讀回來(#329)。
    package func restoreFromCache() async -> Bool {
        let eraseGeneration = cache.eraseGeneration
        let cached = await cache.load(chatKey: chatKey)
        noteCache(cached)
        guard let cached, accepts(cached) else { return false }
        restore(cached, eraseGeneration: eraseGeneration)
        return true
    }

    private func restore(_ cached: CachedConversation, eraseGeneration: Int) {
        let key = ConversationKey(stamp: cached.sessionID)
        boundKey = key
        conversationSource = cached.source
        file = cached.path.map { (.transcript(path: $0), cached.windowStart) }
        window = Self.window(of: cached, key: key, eraseGeneration: eraseGeneration)
        // 聊天通道的往前游標不進快取:開啟拿到快照前不能往上翻。
        older = .reachedStart
        emitRebuild()
    }

    private static func window(of cached: CachedConversation, key: ConversationKey, eraseGeneration: Int) -> Window {
        Window(
            key: key, messages: cached.messages, segments: [(cached.windowStart, cached.messages.count)], metadata: cached.metadata,
            eraseGeneration: eraseGeneration)
    }

    /// 連不上主機(或來源不能用):唯讀顯示同一段對話的快取(只在快取屬於列表看到的 session 時,R-B16)。不綁定、不設游標。
    /// `display` 為 `false` 時只回傳快取(畫面上已有內容,只要最後更新時間);沒有可用的快取回 `nil`。
    package func showCachedWhileOffline(display: Bool = true, key current: ConversationKey? = nil) async -> CachedConversation? {
        let eraseGeneration = cache.eraseGeneration
        let loaded = await cache.load(chatKey: chatKey)
        noteCache(loaded)
        guard let key = boundKey ?? current ?? knownKey, let cached = loaded, cached.matches(sessionID: key.stamp),
            Self.isWorthRestoring(cached)
        else { return nil }
        guard display else { return cached }
        window = Self.window(of: cached, key: key, eraseGeneration: eraseGeneration)
        emitRebuild()
        return cached
    }

    /// 丟掉這個聊天的快取(重新載入、換 session)。
    package func removeCache() async {
        await cache.remove(chatKey: chatKey)
    }

    /// 本機快取有沒有命中、命中後有沒有被採用(每個來源只記第一次)。
    private func noteCache(_ cached: CachedConversation?) {
        if let cached { onCachedOrigin?(cached.source.map(ConversationOrigin.source) ?? .herdr) }
        guard timings.isEnabled, !cacheNoted else { return }
        cacheNoted = true
        guard let cached else { return timings.note("cache miss") }
        timings.note("cache hit")
        if !matchesKnownSession(cached) {
            timings.note("cache rejected session")
        } else if !Self.isWorthRestoring(cached) {
            timings.note("cache rejected content")
        } else {
            timings.note("cache used")
        }
    }

    /// 寫入快取：最多 `CachedConversation.maxMessages` 則(R-B13),以整段為單位從尾端取，視窗起點是取到的第一段開頭，
    /// 從快取恢復後往上翻接得上;往上翻的舊頁不寫入(F5.2)。最後一段本身就超過上限時只存它的最後幾則(往上翻會缺這段的前面)。
    package func saveCache() async {
        guard window?.eraseGeneration == cache.eraseGeneration, let snapshot = cacheSnapshot() else { return }
        lastCacheSaveAt = clock.now()
        cacheIsDirty = false
        await cache.save(snapshot, chatKey: chatKey)
    }

    /// 追蹤事件套用後的寫入:距離上次寫入不到 `cacheSaveInterval` 就只記下「有未寫入的內容」,
    /// 之後的事件、`flushCache()`(離開聊天時)再寫;串流中每則事件都重組、重新編碼最多 2000 則訊息會一直占主執行緒(#510)。
    package func saveCacheThrottled() async {
        if let last = lastCacheSaveAt, clock.now().timeIntervalSince(last) < Self.cacheSaveInterval {
            cacheIsDirty = true
            return
        }
        await saveCache()
    }

    /// 把節流期間累積、還沒寫入的內容寫進快取(離開聊天、進背景時呼叫)。
    package func flushCache() async {
        guard cacheIsDirty else { return }
        await saveCache()
    }

    /// 在主執行緒組出要存的內容(只做同步的整理;編碼與寫入在快取 actor)。
    package func cacheSnapshot() -> CachedConversation? {
        // 讀取位置可能已放掉(主機不認得參照、檔案不見):已讀到的內容照樣寫得進去。
        // 存檔用內容自己的鍵;換了對話、新內容還沒到時手上是舊鍵的內容,不寫。
        guard let window, window.key == boundKey, file != nil || !window.messages.isEmpty else { return nil }
        var count = 0
        var first = segments.count
        while first > 0, count + segments[first - 1].count <= CachedConversation.maxMessages {
            first -= 1
            count += segments[first].count
        }
        if first == segments.count, let last = segments.last {
            first = segments.count - 1
            count = last.count
        }
        // 尾端只有工具步驟(補讀過才找到可讀訊息):多留到包含可讀訊息，否則下次開啟的快取不值得還原、又得整段補讀(#508)。
        // 只掃新納入那一段的訊息(線性),不重建畫面項目(#510)。
        var limit = CachedConversation.maxMessages
        if count > 0, !Self.hasReadableMessage(in: recent.suffix(count)) {
            while first > 0, count < CachedConversation.maxMessagesWithReadable {
                first -= 1
                let added = segments[first].count
                count += added
                limit = CachedConversation.maxMessagesWithReadable
                if Self.hasReadableMessage(in: recent[(recent.count - count)..<(recent.count - count + added)]) { break }
            }
        }
        let windowStart = first < segments.count ? segments[first].start : file?.windowStart ?? 0
        let tail = Array(recent.suffix(count))
        let kept = window.erasedIDs.isEmpty ? tail : tail.filter { !window.erasedIDs.contains($0.id) }
        // 清除前的內容都不寫;這時前面一定還有沒存的。
        if !window.erasedIDs.isEmpty, kept.isEmpty { return nil }
        return CachedConversation(
            sessionID: window.key.stamp, messages: kept, metadata: metadata, path: file?.location.transcriptPath,
            cursor: 0, windowStart: kept.count < tail.count ? windowMarker(hasOlder: true) : windowStart, limit: limit, updatedAt: clock.now(), source: conversationSource
        )
    }

    // MARK: - 可讀訊息

    /// 訊息裡有沒有會變成「可讀項目」的內容(`hasReadableMessage(in: items)` 的線性版本,不重建畫面項目,#510):
    /// 使用者文字(去掉上傳圖片路徑後非空)或圖片、Agent 文字、委派卡、skill、備註、shell 指令、檔案卡都算;
    /// 工具呼叫、結果、thinking、通知不算;sidechain 訊息不顯示所以不算。
    package static func hasReadableMessage<Messages: Sequence>(in messages: Messages) -> Bool where Messages.Element == TranscriptMessage {
        messages.contains { message in
            guard !message.isSidechain else { return false }
            var userTexts: [String] = []
            var images = 0
            for part in message.parts {
                switch part {
                case .text(let text):
                    if message.role == .user { userTexts.append(text) } else { return true }
                case .delegation, .skill, .note, .shellInput, .agentFile, .agentMessages, .quiet: return true
                case .images(let count): images += count
                default: break
                }
            }
            guard !userTexts.isEmpty || images > 0 else { return false }
            let content = message.userContent(texts: userTexts, images: images)
            return !content.text.isEmpty || content.imageCount > 0 || !content.filePaths.isEmpty
        }
    }

    /// 快取的訊息組出的畫面有可讀訊息才值得還原。空的快取不還原:它不能證明現在還是空的,還原會讓畫面以為已經知道內容。尾端只有工具步驟的快取會讓開啟時看到一片空白的步驟串(#473)。
    package static func isWorthRestoring(_ cached: CachedConversation) -> Bool {
        hasReadableMessage(in: cached.messages)
    }

    // MARK: - 交出增量

    private func emitRebuild() {
        emit(.rebuild(olderMessages + recent))
    }

    private func emit(_ timeline: TranscriptDelta.Timeline) {
        onEvent?(.delta(TranscriptDelta(
            timeline: timeline, metadata: metadata, progress: progress, older: older)))
    }

    // MARK: - 觀察範圍的測試入口(#593)

    /// 有沒有一條還開著的追蹤串流(測試等串流收尾用,不靠時間)。
    package var isFollowingForTesting: Bool { channelFollow != nil }

    package func touchForTesting(_ field: ConversationModel.ObservationIgnoredField, message: TranscriptMessage) {
        switch field {
        case .olderMessages: olderMessages = [message]
        case .segments: window?.segments = [(0, 1)]
        case .generation: generation += 1
        case .dialect: dialect = dialect == .claude ? .codex : .claude
        default: break
        }
    }
}

/// 點進聊天的步驟計時(#659):名稱固定 `chatOpen.*`,只有毫秒與成敗,不含內容;沒接計時時直接執行。
struct ChatOpenTimings: Sendable {
    let sink: OperationTimingSink?

    var isEnabled: Bool { sink != nil }

    func timed<T>(_ name: String, isolation: isolated (any Actor)? = #isolation, _ body: () async throws -> T) async throws -> T {
        try await OperationTimer.measure("chatOpen.\(name)", sink: sink, body)
    }

    func note(_ name: String, milliseconds: Int = 0) {
        sink?(OperationTiming(name: "chatOpen.\(name)", milliseconds: milliseconds, at: Date()))
    }
}


/// 讀對話時 `TranscriptReadError.invalidReference` 的原因(#1201):診斷只記這個固定代碼,不記路徑或內容。
/// 同一個 `invalidReference` 可能是 app 自己擋下不安全的值,也可能是主機說「這條連線沒定位過這個路徑」。
public enum TranscriptReferenceFailure: Error, Equatable {
    /// 定位用的 session 識別或資料夾不安全(app 端檢查,沒送請求)。
    case targetNotSafe
    /// 路徑不是安全的絕對 `.jsonl` 路徑(app 端檢查,沒送請求)。
    case pathNotSafe
    /// 主機不認得這個路徑:它不是這條連線定位過的(連線重建後主機端忘了)。放掉路徑重新定位即可。
    case notLocated

    static func classify(_ error: any Error, attempted: ConversationLocation?) -> any Error {
        guard case TranscriptReadError.invalidReference = error else { return error }
        switch attempted {
        case nil: return TranscriptReferenceFailure.targetNotSafe
        // 主機不認得手上的參照(連線重建):放掉,下一次讀取用 Agent 列表給的新參照。
        case .hostReference: return TranscriptReferenceFailure.notLocated
        case .transcript(let path):
            return TranscriptReader.isValidPath(path) ? TranscriptReferenceFailure.notLocated : TranscriptReferenceFailure.pathNotSafe
        }
    }
}
