import Foundation
import Observation
import PurrdrCore

/// 對話畫面的時鐘(測試注入)。
public struct ConversationClock: Sendable {
    public var now: @Sendable () -> Date

    public init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }
}

/// 對話畫面(閱讀)的 model(行為規格 F5)。
///
/// - 聊天的身分是 Agent 的 **session**,不是 pane:herdr 會回收 pane id,session 改變就是另一個聊天(R-I01)。
/// - 沒有 session id 就等待，**永不猜檔**(R-I02)。
/// - 以主機上的 UTF-8 byte 游標增量讀取：開啟讀最後 `openLines` 行，之後每次輪詢只讀游標之後的完整行;
///   落後超過 64KB 或檔案被換掉時重讀視窗(R-B08)。
/// - 往上翻以第一個視窗的起點為錨點，每頁 `pageLines` 行;舊頁不寫入快取(F5.4)。
/// - 主機連不上時唯讀顯示同一 session 的快取並標示離線(R-B16)。
@MainActor
@Observable
public final class ConversationModel {
    public enum Phase: Equatable {
        case loading
        /// 有可讀對話紀錄的 agent,但還沒回報 session。
        case waitingForSession
        /// 等了 80 秒仍沒有 session:無法分辨是哪個對話(其他原因;整合沒裝的是 `.needsIntegration`)。
        case missingSession
        /// 沒有 session,而且這個 Agent 的 herdr 整合還沒裝好(沒裝、安裝中、失敗,或裝好但 Agent 要重開;#828):
        /// 畫面顯示說明與安裝鈕,取代空等。`integrationStatus` 說明目前是哪一步。
        case needsIntegration
        /// 這種 agent 沒有可讀的對話紀錄。
        case unsupported
        /// 其他來源的對話現在讀不了(能力沒有讀、或沒有參照):請使用者到那個工具看。
        case sourceUnreadable
        /// pane 沒有 agent 種類:agent 沒有啟動或一啟動就結束(#745)。
        case agentNotStarted
        /// 這個 pane 已經沒有 agent。
        case agentGone
        case ready
        /// 已知 session,但它的對話紀錄檔還不存在(`/clear`、重開、resume 後，Claude Code 要到第一則提示詞才建立新檔)。
        /// 電腦上的 Pane 此時可能還顯示舊 session 的畫面，所以不說「還沒有訊息」(#418)。送出後檔案出現，下一次讀取就接上。
        case newConversation
    }

    /// 沒有內容可顯示時,對這段對話紀錄知道多少。畫面只有在 `confirmed` 才說「沒有訊息」。
    public enum EmptyHistory: Equatable {
        /// 還不知道有沒有訊息(還沒讀到、讀取失敗會重試、前面還有沒讀的):保持骨架。
        case unknown
        /// 成功讀過,而且已經讀到對話最前面:真的沒有訊息。
        case confirmed
        /// 讀不了,重試也不會變(沒權限、不只一個、壓縮、太大、主機服務太舊);原因在橫幅。
        case unavailable
    }

    /// 對話內的非干擾式標示(HIG 20.5:不在進入畫面時跳 alert)。
    public enum Banner: Equatable {
        /// 主機上的對話紀錄讀不到(權限)。
        case unreadable
        /// 連不上主機;畫面上是上次讀到的內容。
        case offline
        /// 這段對話的來源現在不能用(帶來源名稱):畫面上是已讀到的內容,恢復後自動接續。
        case sourceUnavailable(String)
        /// 讀取失敗，稍後重試。
        case readFailed
        /// 使用者下拉重新載入後仍讀不到(已重新定位、重新讀過;#1201):說明還是連不上,稍後再試。
        case refreshFailed
        /// 符合這個 session 的對話紀錄不只一個:不猜(行為規格 §4.3、§4.5)。
        case ambiguous
        /// 對話紀錄被壓縮了(Codex 會壓縮 7 天未動的 rollout,行為規格 §4.2):目前讀不了，但不是不存在。
        case compressed
        /// 對話紀錄超過主機服務的讀取上限(#729):手機讀不了,到電腦上看。
        case tooLarge
    }

    public enum Older: Equatable {
        case available
        case loading
        case reachedStart
        /// 往上翻已讀滿 `scrollbackMessageLimit` 則(不跟隨最新時舊頁的上限,#586);回到最新後會修剪並可再往上讀。
        case scrollbackLimitReached
    }

    public private(set) var phase: Phase = .loading
    /// 重新載入、換 session 的讀取進行中:畫面保留舊訊息，只顯示不遮擋的更新指示(#329)。
    public private(set) var isRefreshing = false
    /// 目前綁定的對話紀錄成功讀過(換 session、解除綁定就重來)。
    private var hasReadHistory = false
    /// 沒有內容時的原因;由讀取結果與「往上還有沒有」推導,不另外存。
    public var emptyHistory: EmptyHistory {
        if transcriptUpdateRequiredMessage != nil { return .unavailable }
        switch banner {
        case .unreadable, .ambiguous, .compressed, .tooLarge: return .unavailable
        case nil, .offline, .sourceUnavailable, .readFailed, .refreshFailed: break
        }
        // 已讀滿往上翻的上限還是沒有可顯示的內容:不會再往前讀,不能一直畫骨架。
        if older == .scrollbackLimitReached { return .unavailable }
        return hasReadHistory && older == .reachedStart ? .confirmed : .unknown
    }
    /// 畫面沒有內容時要畫骨架:進入聊天的準備中,或還不知道有沒有訊息。
    public var showsOpenSkeleton: Bool {
        isHoldingForOpen || phase == .ready && emptyHistory == .unknown
    }
    /// 載入超過這麼久才出現系統進度指示(HIG〈Loading〉:內容理想上立刻出現，等待超過一兩秒才用進度指示)。
    nonisolated public static let loadingIndicatorDelay: Duration = .seconds(1.5)
    private var loadingIndicatorArmed = false
    /// 沒命中快取時骨架延後出現的時間:一般讀取在這段內完成,使用者只看到 push 動畫的底,不會看到骨架換成列表。
    nonisolated public static let loadingSkeletonDelay: Duration = .milliseconds(300)
    private var loadingSkeletonArmed = false
    /// 還沒有任何內容、載入已超過 `loadingSkeletonDelay`:畫面才畫骨架。
    public var showsLoadingSkeleton: Bool { loadingSkeletonArmed && phase == .loading && items.isEmpty }
    /// 還沒有任何內容、載入已超過 `loadingIndicatorDelay`:畫面在骨架下方加系統進度指示。有快取或內容先到就不會出現。
    public var showsLoadingIndicator: Bool { loadingIndicatorArmed && phase == .loading && items.isEmpty }
    public private(set) var items: [ConversationItem] = []
    /// 畫面上是快取的內容(離線)。
    public private(set) var isOffline = false
    /// 離線時畫面上快取的最後更新時間(舊快取沒有時間就是 `nil`)。
    public private(set) var offlineUpdatedAt: Date?
    /// 搜尋的範圍:時間軸上已載入的訊息(離線時是快取的內容)。
    public var searchableMessages: [TranscriptMessage] { timeline.loadedMessages }
    /// 搜尋欄的文字;空白時畫面不顯示搜尋結果。
    public var searchQuery = ""
    /// 目前搜尋文字的命中訊息(依對話順序)。
    public var searchResults: [ConversationSearch.Match] { ConversationSearch.matches(query: searchQuery, in: searchableMessages) }

    /// 搜尋命中後要捲到的列;每次都帶新的 `token`,畫面據此捲動。
    public struct RevealRequest: Equatable, Sendable {
        public var rowID: String
        public var token: Int
    }

    public private(set) var revealRequest: RevealRequest?
    /// 搜尋命中後短暫標示的列。
    public private(set) var highlightedRowID: String?
    /// 標示持續多久。
    public static let highlightDuration: Duration = .seconds(2)
    @ObservationIgnored private var revealCount = 0
    @ObservationIgnored private var highlightTask: Task<Void, Never>?

    /// 點了搜尋命中的訊息:收起搜尋結果、捲到那一列並短暫標示。
    public func reveal(messageID: String) {
        searchQuery = ""
        guard let rowID = timeline.rowID(forMessageID: messageID) else { return }
        revealCount += 1
        revealRequest = RevealRequest(rowID: rowID, token: revealCount)
        highlightedRowID = rowID
        highlightTask?.cancel()
        highlightTask = Task { [weak self, sleep] in
            try? await sleep(Self.highlightDuration)
            guard !Task.isCancelled else { return }
            self?.highlightedRowID = nil
        }
    }
    public private(set) var banner: Banner?
    public private(set) var older: Older = .reachedStart
    /// 導覽列標題;永不顯示 `w1` 這類 id(R-V10)。
    public private(set) var title = ""
    /// Tab 名稱(#476):標題膠囊顯示;每次輪詢由 snapshot 更新。
    public private(set) var tabName = ""
    public private(set) var agentStatus: AgentStatus?
    public private(set) var metadata = TranscriptMetadata()
    /// context 百分比與待辦進度(#307),由讀到的對話紀錄推得;標題列與待辦 sheet 用。
    public private(set) var progress = AgentProgress()
    /// Claude Code 的 status line 為這個 session 回報的狀態(#388);沒有(未安裝、API key、舊版主機服務、讀不到)時是 `nil`,
    /// context 退回對話紀錄算法(`progress`)。
    public private(set) var sessionStatus: ClaudeSessionStatus?
    /// 讀 session 狀態的來源(SSH 主機上的 session 檔、HTTPS 的 `usage.session_context`);`nil` 時只用退回算法。
    public let sessionStatusReader: (any ClaudeSessionStatusReading)?
    /// 這台主機的 Agent 整合(#828):沒有 session 時說明原因並提供安裝。
    public let agentIntegration: AgentIntegrationModel?
    /// 各 Agent 種類自己的 session 狀態來源(Antigravity 的 statusline 包裝,#448);沒有的種類用 `sessionStatusReader`。
    public let agentSessionStatusReaders: [AgentID: any ClaudeSessionStatusReading]

    /// 還沒讀到第一次結果(有資料、沒資料或錯誤都算讀到)前是 `true`(#644):頂列用量環這段時間顯示系統載入動畫。
    /// 沒有讀取來源、不是支援的 Agent 或不知道 session 時讀不到東西,第一次輪詢就結束載入。
    public private(set) var isSessionStatusLoading = true
    @ObservationIgnored private var sessionStatusReadAt: Date?
    /// 兩次讀 session 狀態的最短間隔(秒):輪詢每 2 秒一輪,不必每輪都問主機。
    nonisolated public static let sessionStatusInterval: TimeInterval = 10

    /// 標題列與面板用的進度:有 status line 的 context 就以它為準(與 Claude Code 實際顯示一致),否則是對話紀錄算出的。
    public var displayProgress: AgentProgress {
        var result = progress
        if let percent = sessionStatus?.contextPercent { result.contextPercent = Int(percent.rounded()) }
        return result
    }
    /// 查方案用量要帶的 Pane:其他來源的聊天用的帳號可能和主機登入的不同;herdr 的 Pane 與省略一樣,不帶。
    public var sourceUsagePaneID: String? { features.isFromConversationSource ? paneID : nil }
    /// context 用量(用量 sheet):有上限時有百分比,查不到上限只給 token 數;什麼都沒讀到是 `nil`。
    public var contextUsage: ContextUsage? { ContextUsage(progress: progress, status: sessionStatus) }
    /// context 的已用 token 數與視窗上限(用量 sheet 的「已用／總 token」);讀不到上限時是 `nil`。
    /// status line 有上限時以它為準;已用數沒有時由百分比推回。
    public var contextTokenCounts: (used: Int, limit: Int)? {
        guard let limit = sessionStatus?.contextWindowSize ?? progress.contextLimit, limit > 0 else { return nil }
        if let percent = sessionStatus?.contextPercent { return (Int((Double(limit) * percent / 100).rounded()), limit) }
        guard let used = progress.contextTokens else { return nil }
        return (used, limit)
    }

    /// Claude 的背景 agents 窗格(F10「背景 agents 列」),由主機判讀(`pane.screen_state` 的 agents_pane,ADR-0037);沒有窗格是 `nil`。
    public private(set) var agentsPane: ReportedAgentsPane?
    /// 目前背景子 Agent 清單屬於哪個 session。
    @ObservationIgnored private var subagentListSession: String?
    /// 上次讀到窗格的時間：執行中列的經過時間 = 畫面值 + 之後經過的秒數。
    public private(set) var agentsPaneReadAt: Date?

    /// 輪詢間隔：agent 工作中、等你回答，或背景 agents 窗格有執行中的列時 2 秒，否則 4 秒。
    /// 例外快速路徑(#163):herdr 在背景 agent 執行時回報 idle(commit 0a3b0d7)、多題問答期間一直 blocked,
    /// 都沒有狀態事件，靠這個 2 秒讀畫面確認。工作中讀畫面另有節奏，約每 6 秒一次(#204,`WorkingScreenReads`)。
    public var pollInterval: Duration {
        let paneRunning = agentsPane?.rows.contains { $0.state == .running } ?? false
        return agentStatus?.isBusy == true || paneRunning ? .seconds(2) : .seconds(4)
    }

    /// Subagent 卡的畫面 model。還沒有 session 資料夾(對話紀錄未定位)或卡片沒有呼叫 id 時沒有(箭頭停用)。
    /// subagent 的 subagent 平放在同一個主 session 下，所以巢狀的卡也從這裡開。
    public func subagentModel(for card: SubagentCard) -> SubagentModel? {
        guard let path = transcriptPath, card.callID != nil else { return nil }
        return SubagentModel(transcripts: transcripts, parentTranscript: path, card: currentCard(card))
    }

    /// 被截斷的工具輸出的全文讀取(#901):快取與可用性規則在 `ToolOutputModels`。
    public let toolOutputs = ToolOutputModels()

    /// 能不能提供「讀取全文」(主機支援且對話紀錄已定位);沒有副作用,畫面計算中可呼叫。
    public func canReadFullOutput() -> Bool { toolOutputs.canRead(path: transcriptPath) }

    /// 這則輸出的讀取 model(使用者按「讀取全文」時才呼叫);不能讀時為 `nil`。
    public func toolOutputModel(source: String) -> ToolOutputModel? {
        let reader = transcripts
        return toolOutputs.model(path: transcriptPath, source: source) { try await reader.toolOutputPage($0) }
    }

    /// 主機明確沒宣告 `delegation_info`(舊版主機服務):委派卡沒有結構化資訊,只顯示原文並提示更新。
    /// 不知道(還沒問到、連不上)時為 `false`,不提示。
    public private(set) var hostLacksDelegationInfo = false

    package func refreshDelegationInfoSupport() async {
        hostLacksDelegationInfo = await client.hostAdvertises(.delegationInfo) == false
    }

    /// 問主機有沒有宣告 `paged_tool_output`。
    func refreshToolOutputSupport() async {
        toolOutputs.supported = await transcripts.supportsPagedToolOutput()
    }

    /// 同主機另一個 Pane 在聊天列上的名稱(「另有 Agent 等你」的卡片標示是哪個 Agent,#893);查不到時是「Agent」。
    public func paneLabel(_ otherPaneID: String) -> String {
        AgentListProjection.displayLabel(paneID: otherPaneID, in: updates?.snapshot)
    }

    /// 同主機另一個 Pane 的對話來源顯示名稱;herdr 的 Pane 是 `nil`。
    public func sourceName(paneID otherPaneID: String) -> String? {
        updates?.snapshot?.agents.first { $0.paneID == otherPaneID }?.source?.name
    }

    /// 同主機另一個 Pane 的請求不能在這裡答時的來源顯示名稱;能答或是 herdr 的 Pane 是 `nil`。
    public func sourceNameWithoutAnswer(paneID otherPaneID: String) -> String? {
        guard let source = updates?.snapshot?.agents.first(where: { $0.paneID == otherPaneID })?.source,
            !source.capabilities.contains(.answer)
        else { return nil }
        return source.name
    }

    /// 卡片的箭頭能不能開(不建立 model)。
    public func canOpen(_ card: SubagentCard) -> Bool {
        transcriptPath != nil && card.callID != nil
    }

    /// Workflow 的進度 model:每個 run 一個，卡片與畫面共用(每個 run 同時只有一個讀取在途)。
    public func workflowModel(for card: WorkflowCard) -> WorkflowModel? {
        guard let path = transcriptPath else { return nil }
        if let existing = workflowModels[card.id] { return existing }
        let model = WorkflowModel(transcripts: transcripts, sessionFolder: ClaudeTranscript.sessionFolder(ofTranscript: path), card: card, clock: clock)
        workflowModels[card.id] = model
        return model
    }

    /// Workflow 裡某個 agent 的對話紀錄畫面。
    public func workflowAgentModel(card: WorkflowCard, agent: WorkflowAgent) -> SubagentModel? {
        guard let path = transcriptPath, let runID = card.runID, let agentID = agent.agentID,
              let transcript = ClaudeTranscript.workflowAgentTranscript(
                  sessionFolder: ClaudeTranscript.sessionFolder(ofTranscript: path), runID: runID, agentID: agentID
              ) else { return nil }
        return SubagentModel(transcripts: transcripts, transcriptPath: transcript, title: agent.label, subtitle: agent.model, status: agent.state)
    }

    /// 卡片的最新狀態(畫面上的卡可能是舊的)。
    private func currentCard(_ card: SubagentCard) -> SubagentCard {
        for case .subagent(let current) in items where current.id == card.id { return current }
        return card
    }

    /// 任務文字與某張 subagent 卡描述**完全相同**時，背景 agents 列可以打開那張卡的對話紀錄。
    public func subagentCard(forTask task: String) -> SubagentCard? {
        for case .subagent(let card) in items where card.title == task { return card }
        return nil
    }

    /// 同一個子 Agent 的卡(`agent_id` 與委派結果的相同);打開它的對話紀錄用,不靠名稱。
    public func subagentCard(forAgentID agentID: String) -> SubagentCard? {
        for case .subagent(let card) in items where card.agentID == agentID { return card }
        return nil
    }

    // MARK: 送出(F6)

    /// 輸入框的文字。改動即存進 `DraftStore`(離開聊天保留)。
    public var draft = "" {
        didSet {
            drafts.save(draft, chatKey: chatKey, session: boundSessionID ?? knownSessionID)
            if !isComposingDraft { slash.update(draft: draft, caret: draftCaret) }
        }
    }
    /// 輸入框回報的游標(UTF-16 位置;有選取範圍時為 `nil`),連同當時的文字。
    @ObservationIgnored private var reportedCaret: (text: String, caret: Int?)?
    /// 草稿的游標(UTF-16 位置;有選取範圍時為 `nil`)。輸入框沒回報過這份草稿時視為在結尾。
    public var draftCaret: Int? {
        if let reportedCaret, reportedCaret.text == draft { return reportedCaret.caret }
        return draft.utf16.count
    }
    /// 已知的游標(輸入框回報過或選定 slash 指令時指定);輸入框程式改寫草稿時把游標放這裡。
    public var knownDraftCaret: Int? {
        guard let reportedCaret, reportedCaret.text == draft else { return nil }
        return reportedCaret.caret
    }

    /// 輸入框的游標或選取範圍改變時呼叫(#230)。文字先回報游標再寫草稿，slash 選單只更新一次。
    public func updateDraftCaret(_ caret: Int?, in text: String) {
        if let reportedCaret, reportedCaret.text == text, reportedCaret.caret == caret { return }
        reportedCaret = (text, caret)
        guard text == draft, !isComposingDraft else { return }
        slash.update(draft: draft, caret: caret)
    }
    /// 訊息選單的「回覆」能不能用(#1525):看輸入框能不能送(離線排佇列也算),與草稿有沒有字無關。
    public var canReply: Bool { features.composer && (hasTarget || canQueueOffline) }
    /// 引用 Agent 的一整則訊息(#894、#1525 的「回覆」):以 `>` 引用格式接在輸入框後面,使用者接著打字再送出。內容只有空白時不動。
    public func quote(_ text: String) {
        guard let appended = QuoteReply.appending(text, to: draft) else { return }
        draft = appended
        composerFocusRequest += 1
    }
    /// 要求輸入列取得焦點的次數(引用後遞增);輸入列看到變動就叫出鍵盤,不在畫面更新中改焦點。
    public private(set) var composerFocusRequest = 0
    /// 輸入框正在組字(有 marked text)。組字中不拿暫時文字篩選 slash 選單(#138)。
    public var isComposingDraft = false {
        didSet {
            if oldValue, !isComposingDraft { slash.update(draft: draft, caret: draftCaret) }
        }
    }
    /// 選取中主機的「You should know」註記(#23);由 `HostsModel` 接上，沒有時不顯示。
    public let youShouldKnow: YouShouldKnowModel?
    /// 圖片卡片的縮圖載入(#225):聊天所在主機的那份，由 `HostsModel` 接上;沒有時卡片不載入縮圖。
    public let agentFiles: AgentFileLoads?
    /// 變更頁的 git 讀取(#310):聊天所在主機的連線方式，由 `HostsModel` 接上;沒有時不顯示變更鈕。
    public let gitChanges: (any GitChangesReading)?

    /// 這個 Agent 工作目錄的變更頁;沒有 git 讀取或還不知道工作目錄時是 `nil`。
    /// 還有沒送出的評論時沿用同一份:離開變更頁再進來,評論還在(只在記憶體,離開聊天就沒了,#1723)。
    /// Agent 換了 session 或工作目錄時也沿用(不重讀):那一份顯示「對話已經換了」,讓使用者拷貝或刪除,不能送。
    public func makeChanges() -> ChangesModel? {
        guard let gitChanges, let cwd = currentAgent?.cwd else { return nil }
        let sessionID = boundSessionID ?? knownSessionID
        if let openedChanges, !openedChanges.comments.isEmpty {
            if openedChanges.canReopen(cwd: cwd, sessionID: sessionID) {
                openedChanges.reopen()
            } else {
                openedChanges.cancelReview()
            }
            return openedChanges
        }
        let changes = ChangesModel(
            reader: gitChanges, cwd: cwd, sessionID: sessionID, canSend: { [weak self] in self?.canSendReview ?? false },
            currentSessionID: { [weak self] in self?.reviewSessionID }, latestSessionID: { [weak self] in await self?.latestSessionID() },
            currentWorkingDirectory: { [weak self] in self?.currentAgent?.cwd })
        openedChanges = changes
        return changes
    }

    @ObservationIgnored private var openedChanges: ChangesModel?

    private var reviewSessionID: String? { boundSessionID ?? knownSessionID }

    /// 向主機重讀這個 Pane 的 session;讀不到時用目前知道的(送出前仍會以新鮮的快照比對)。
    private func latestSessionID() async -> String? {
        var snapshot = liveSnapshot
        if snapshot == nil { snapshot = try? await snapshotRetryingOnce() }
        return snapshot?.agents.first { $0.paneID == paneID }?.sessionID ?? reviewSessionID
    }

    /// 能不能開變更頁(有 git 讀取、知道 Agent 的工作目錄)。
    public var canOpenChanges: Bool { features.gitChanges && gitChanges != nil && currentAgent?.cwd != nil }

    /// 更多選單裡「Git 變更」項目的狀態(#381):可用時帶分支與檔案數，不可用時停用並寫原因。
    public enum GitMenuState: Sendable, Equatable {
        /// 還沒讀過(或暫時讀不到):項目可點，進變更頁自己再讀。
        case checking
        case available(branch: String?, fileCount: Int)
        case unavailable(GitUnavailableReason)

        public var isEnabled: Bool {
            if case .unavailable = self { false } else { true }
        }
    }

    public enum GitUnavailableReason: Sendable, Equatable {
        /// 這種連線方式或主機讀不了 git(含還不知道 Agent 的工作目錄)。
        case unsupported
        case notGitRepository
        case gitNotInstalled
        case agentMoved
        case hostServiceUpdateRequired
    }

    public private(set) var gitMenu: GitMenuState = .checking

    /// 讀一次 git 狀態，更新更多選單的「Git 變更」項目。只有明確的原因才停用;暫時讀不到維持可點。
    public func refreshGitMenu() async {
        guard features.gitChanges else { return }
        guard let gitChanges else {
            gitMenu = .unavailable(.unsupported)
            return
        }
        guard let cwd = currentAgent?.cwd else {
            gitMenu = .checking
            return
        }
        do {
            let status = try await gitChanges.gitStatus(cwd: cwd)
            gitMenu = .available(branch: status.branch, fileCount: status.files.count)
        } catch {
            switch ChangesProblem(error) {
            case .unsupported: gitMenu = .unavailable(.unsupported)
            case .notGitRepository: gitMenu = .unavailable(.notGitRepository)
            case .gitNotInstalled: gitMenu = .unavailable(.gitNotInstalled)
            case .agentMoved: gitMenu = .unavailable(.agentMoved)
            case .hostServiceUpdateRequired: gitMenu = .unavailable(.hostServiceUpdateRequired)
            case .failed: gitMenu = .checking
            }
        }
    }

    /// 能不能送出變更頁的評論：與輸入列相同的目標條件(唯讀、離線、送出中都不行)。
    public var canSendReview: Bool { hasTarget && features.composer && !isSending }

    /// 主機取檔的存取範圍(#225):Agent 的工作目錄、目前對話紀錄裡 Agent 寫出的路徑(#229)、對話紀錄本身(附檔資料夾),
    /// 與使用者 prompt 裡的路徑(只放行 Purrdr 上傳資料夾，#428)。
    public var fileAccessScope: HostFileAccessScope {
        HostFileAccessScope(
            workingDirectories: currentAgent?.cwd.map { [$0] } ?? [], mentionedPaths: HostFileAccessScope.mentionedPaths(in: items),
            transcriptPaths: transcriptPath.map { [$0] } ?? [], promptMentionedPaths: HostFileAccessScope.promptMentionedPaths(in: items))
    }

    /// 存取範圍有沒有工作目錄:快取先還原時(輪詢前)還不知道 Agent 的工作目錄(對話紀錄路徑已由快取還原),
    /// 此時載入工作目錄底下的圖片會被拒(#663)。
    public var hasFileAccessAnchor: Bool { currentAgent?.cwd != nil }

    /// 輸入列上方的註記：只顯示這個輸入框要送往的 session 的那則(行為規格 F17)。
    public var note: YouShouldKnowNote? {
        guard let session = boundSessionID ?? knownSessionID else { return nil }
        return youShouldKnow?.note(forSession: session)
    }

    /// 把文字放進輸入框(「在聊天中討論」):空的就放入，已有文字就空一行接在後面，不蓋掉使用者打的字。
    public func insertIntoDraft(_ text: String) {
        draft = draft.isEmpty ? text : draft + "\n\n" + text
    }

    /// 輸入 `/` 時的 slash 選單(#15)。
    public let slash: SlashMenuModel
    public private(set) var isSending = false
    /// 這支裝置配對成唯讀(HTTPS):不能送 prompt、回答或中斷。
    public var isReadOnly: Bool { readOnlyState.isReadOnly }
    /// 唯讀的唯一切換入口:輪詢、回答被拒、送出被拒都經 `readOnlyState.observe(_:)`。
    /// 與主機總頁共用同一份(`HostState`,#669);沒有注入時是這個聊天自己的。
    private let readOnlyState: ReadOnlyDeviceTracker

    // MARK: 附件(F7、#286、#474;邏輯在 `ComposerAttachments`,#562)

    /// 一則最多幾個附件(圖片與檔案合計,#352)。
    public static let maximumAttachments = ComposerAttachments.maximumCount
    /// 附件 module:清單、準備、上傳、行動網路確認與草稿保存都在它裡面。聊天 model 只在送出時要路徑、依安全送出的結果收尾。
    public let composerAttachments: ComposerAttachments

    /// 輸入列上的附件(主機收下或可能收下時才清)。
    public var attachments: [ComposerAttachment] { composerAttachments.items }
    /// 這台主機能不能附加圖片(有上傳器;目前只有 Unix 主機)。
    public var canAttachImages: Bool { features.attachments }
    public var remainingImageSlots: Int { composerAttachments.remainingSlots }

    /// 拿走附件 module 剛產生的提示(沒有就不動既有提示)。
    private func collectAttachmentNotice() {
        if let attachmentNotice = composerAttachments.takeNotice() { notice = attachmentNotice }
    }

    /// 加入圖片(相簿、相機、貼上):長邊縮到 2048px、JPEG,存手機副本。超過額度的部分、原始大小超過單張上限的不加入並提示。
    public func addImages(_ items: [Data]) async {
        await composerAttachments.addImages(items)
        collectAttachmentNotice()
    }

    /// 已滿時點「附加」:提示上限(F7)。
    public func noteImageLimit() { notice = .attachmentLimit }

    /// 「+」現在能不能用(#382):離線停用、滿了提示上限。
    public var attachAvailability: ComposerAttachAvailability {
        ComposerAttachAvailability.resolve(isOffline: isOffline, remainingSlots: remainingImageSlots)
    }

    /// 點「+」:可以就回傳 `true`(畫面升起面板);否則放說明提示、回傳 `false`。
    public func requestAttach() -> Bool {
        switch attachAvailability {
        case .available: return true
        case .offline: notice = .attachOffline
        case .limitReached: notice = .attachmentLimit
        }
        return false
    }

    /// 輸入框提示文字的種類(#382)。來源的聊天要送出的文字真的會當成回答(能附文字的拒絕選項)才提示「告訴 Agent 怎麼做」。
    public var placeholderKind: ComposerPlaceholderKind {
        ComposerPlaceholderKind.choose(hasPendingPrompt: hasAwaitingRequest && (sourceName == nil || sendsAsDenyReason), groupPost: groupPost)
    }

    /// 現在送出的文字會貼到哪個群組;不是群組聊天,或文字會當成拒絕理由時是 `nil`。
    public var groupPost: GroupPost? {
        guard features.postsToGroup, !sendsAsDenyReason, !holdsUnconfirmedDenyReason else { return nil }
        return GroupPost(name: currentAgent?.source?.groupName)
    }

    /// 為什麼這段對話不能從手機送訊息;能送、唯讀裝置(另有說明)或還不知道時是 `nil`。
    public var sendLock: SendLock? {
        guard !isReadOnly, !features.composer, let source = currentAgent?.source,
              source.capabilities.contains(.read), !source.capabilities.contains(.terminal) else { return nil }
        return source.groupName.map { .group(name: $0, source: source.name) } ?? .chat(source: source.name)
    }

    /// 移除附件。送出(上傳)中不能移除。
    public func removeAttachment(_ id: String) {
        guard !isSending else { return }
        composerAttachments.remove(id)
    }

    /// 泡泡裡的主機圖片路徑 → 手機上的副本(依檔名;找不到就是 `nil`,畫面顯示「圖片」標籤)。
    public func localImage(forHostPath path: String) -> URL? {
        guard let name = path.split(separator: "/").last else { return nil }
        return localImage(named: String(name))
    }

    public func localImage(named name: String) -> URL? {
        composerAttachments.localImage(named: name)
    }

    /// 正在讀取、準備加成附件的檔案(原始檔名);沒有時是 `nil`。
    public var loadingFileName: String? { composerAttachments.loadingFileName }
    /// 能不能附加檔案:有上傳到主機、不是唯讀裝置。
    public var canAttachFiles: Bool { features.attachments && composerAttachments.canAttachFiles(isReadOnly: isReadOnly) }

    /// 附加一般檔案:讀進來存手機副本、在輸入列成一張附件卡,送出時才上傳(#352)。已知大小超過上限時不讀內容。
    /// 圖片檔(副檔名 png、jpg…)走圖片附件,與相簿一致。
    public func addFile(named originalName: String, size: Int?, load: @Sendable () async throws -> Data) async {
        await composerAttachments.addFile(named: originalName, size: size, isReadOnly: isReadOnly, load: load)
        collectAttachmentNotice()
    }

    /// 影片準備中(取出、壓縮)的進度;沒有時是 `nil`。
    public var videoPreparation: VideoPreparation? { composerAttachments.videoPreparation }
    /// 能不能附加影片:能附加檔案、又有壓縮器。
    public var canAttachVideos: Bool { features.attachments && composerAttachments.canAttachVideos(isReadOnly: isReadOnly) }

    /// 附加相簿影片(#474):`load` 取出影片檔(可能要從 iCloud 下載;檔案交給這裡，用完會刪)。
    public func addVideo(displayName: String, load: @escaping @Sendable () async throws -> URL) async {
        await addPickedVideo(displayName: displayName, load: { VideoSourceFile(try await load()) })
    }

    /// 附加相簿影片(#474):壓縮階梯、上限與取消見 `ComposerAttachments.addPickedVideo`。
    public func addPickedVideo(displayName: String, load: @escaping @Sendable () async throws -> VideoSourceFile) async {
        await composerAttachments.addPickedVideo(displayName: displayName, isReadOnly: isReadOnly, load: load)
        collectAttachmentNotice()
    }

    /// 取消影片準備(取出或壓縮中):立刻恢復輸入列;不加入、不提示，暫存檔刪掉。
    public func cancelVideoPreparation() { composerAttachments.cancelVideoPreparation() }

    /// 影片大到行動網路上傳前要先提醒的大小(10 MiB)。
    package nonisolated static let cellularWarningBytes = ComposerAttachments.cellularWarningBytes
    /// 等使用者確認的行動網路上傳提醒(這次要上傳的影片位元組數);沒有提醒時是 `nil`。
    public var cellularUploadWarning: Int? { composerAttachments.cellularUploadWarning }

    /// 使用者確認用行動網路上傳:接著照常送出。
    public func confirmCellularUpload() async {
        composerAttachments.beginConfirmedUpload()
        defer { composerAttachments.endConfirmedUpload() }
        await send()
    }

    public func dismissCellularWarning() { composerAttachments.dismissCellularWarning() }

    /// 送出時上傳中的附件進度;沒有在上傳時是 `nil`。
    public var uploadProgress: UploadProgress? { composerAttachments.uploadProgress }

    /// 取消送出時的上傳(使用者按取消):附件與草稿留著,不提示。SSH 主機上的暫存檔因連線提早結束而刪掉。
    public func cancelUpload() { composerAttachments.cancelUpload() }

    /// 還沒被對話紀錄確認的回音。
    public private(set) var echoes: [PromptEcho] = []
    /// 畫面上的列：對話紀錄的項目，加上依時間併入的回音。
    public private(set) var entries: [ConversationEntry] = []
    /// 列表結構(列的 id 與順序)每變一次遞增。畫面觀察它，不必每次 body 都配置整個 id 陣列(#130)。
    @ObservationIgnored public private(set) var entriesRevision = 0
    /// 時間軸目前的列(身分穩定,回音確認後仍沿用回音的 id);聊天列表用它的 id 當 diffable 的 identifier(#487)。
    public private(set) var rows: [ConversationRow] = []
    /// 掛在這個聊天上的列表(iPad 兩欄、多視窗可能同時有好幾個);每個都收時間軸變更。只弱持有,列表釋放就不再送。
    @ObservationIgnored private var listAttachments: [ObjectIdentifier: WeakListAttachment] = [:]
    /// 正在離開中的列表。只要還有一個沒歸還,增量就先不套用。
    @ObservationIgnored private var leavingAttachments: Set<ObjectIdentifier> = []
    /// Agent 文字的 Markdown 解析結果:沿用時間軸的快取,同一則、文字沒變時不再解析。
    public func markdownBlocks(for text: AgentText) -> [MarkdownBlock] {
        timeline.markdownBlocks(for: text)
    }

    /// 單一列(或列內子項)的展開版本:只有讀它的觀察者會因這一列展開而失效(#592)。
    @Observable
    final class ExpansionStamp {
        var revision = 0
    }

    /// 以「列 id + 子項 id」為 key 的版本戳,不讓任一列展開就讓所有讀過的列失效。
    @ObservationIgnored private var expansionStamps: [String: ExpansionStamp] = [:]

    fileprivate func expansionStamp(rowID: String, partID: String?) -> ExpansionStamp {
        let key = partID.map { "\(rowID)\u{0}\($0)" } ?? rowID
        if let stamp = expansionStamps[key] { return stamp }
        let stamp = ExpansionStamp()
        expansionStamps[key] = stamp
        return stamp
    }

    /// 列(或列內以 `partID` 區分的子項)是否展開。狀態存在時間軸,跟著列走。
    public func isExpanded(rowID: String, partID: String? = nil) -> Bool {
        _ = expansionStamp(rowID: rowID, partID: partID).revision
        return timeline.isExpanded(rowID: rowID, partID: partID)
    }

    public func setExpanded(_ expanded: Bool, rowID: String, partID: String? = nil) {
        timeline.setExpanded(expanded, rowID: rowID, partID: partID)
        expansionStamp(rowID: rowID, partID: partID).revision &+= 1
    }
    /// 送出與中斷的提示。輪詢成功不清它(R-P11)。
    public private(set) var notice: SendNotice?
    public var isStopping: Bool { stopPhase == .stopping }
    /// 停止列顯示的停止進度或結果(#220)。
    public private(set) var stopPhase: StopPhase?
    /// 強制結束的確認對話框是否開著(#220;停止列與「仍在工作」結果共用)。
    public var confirmsForceQuit = false
    /// 工作中膠囊的子 Agent 數被點了(#349、#515):聊天畫面據此開背景子 Agent sheet 後歸零。
    public var showsBackgroundAgentsSheet = false
    /// 輸入 `/model`、`/effort` 時要開的控制項 sheet(同「⋯ → 模型」;#1413)。畫面開了就把它設回 `false`。
    public var showsModelSheet = false
    /// 停止中最多等多久，之後當成仍在工作。
    public nonisolated static let stopTimeout: Duration = .seconds(10)
    /// 只停一個的期限:主機要打開 Agent 自己的清單、停完再以對話紀錄確認,比停主回合久。
    public nonisolated static let subagentStopTimeout: Duration = .seconds(20)
    /// 「已停止」結果停多久後自動收起。UI 測試啟動時由 composition root 拉長(#740):
    /// 主執行緒被佔住時,取快照的檢查要等它,等到回來 2 秒早已過、結果已收起,測試就看不到。
    public static var stoppedResultDuration: Duration = .seconds(2)

    // MARK: 回答「需要你」(F8)

    public let paneID: String
    /// 這段來源對話在等回答、但不能在這裡答(主機看不完整,或來源不收):回傳來源的顯示名稱。
    public var answerAtSourceName: String? {
        guard features.answerAtSource, !isOffline, agentStatus == .blocked || hasAwaitingRequest,
            case .source(let source)? = origin
        else { return nil }
        return source.name
    }

    /// 來源對話在等回答、能在這裡答,但請求內容還沒到。
    public var isReadingSourceRequest: Bool {
        !features.herdrPane && features.answer && !isOffline && agentStatus == .blocked && !hasAwaitingRequest
            && agentRequests?.requestsAdvertised == true
    }

    /// 來源持有尺寸的終端機開著時,「在等你」要說什麼。
    public enum TerminalPrompt: Equatable, Sendable { case card, answerInTerminal, answerOnHost }
    public var terminalPrompt: TerminalPrompt? {
        guard features.isFromConversationSource, !isOffline, agentStatus == .blocked || hasAwaitingRequest else { return nil }
        if features.answer, hasAwaitingRequest || isReadingSourceRequest { return .card }
        return isReadOnly ? .answerOnHost : .answerInTerminal
    }

    /// 「需要你」那一列現在有東西:等回答或剛結束的卡,或題目讀取中。
    public var hasNeedsYouContent: Bool {
        approvalCard != nil || agentRequests?.awaitingQuestionCard(forPane: paneID) != nil || isReadingSourceRequest
    }

    /// 這台主機的 Agent 請求(手機核准,#762);沒有主機服務的連線方式是 `nil`。建立後由主機成員交進來。
    @ObservationIgnored public var agentRequests: AgentRequestsModel?
    /// 這個聊天(Pane)等待中或剛結束的核准卡。
    public var approvalCard: AgentRequestCard? { agentRequests?.card(forPane: paneID) }
    /// 使用者在哪一張核准卡上取消了「輸入列文字當拒絕理由」(#976);只管那一張。請求識別碼不會重複,
    /// 所以那張卡結束後留著的舊值不會誤傷下一張,不必另外清掉。
    public private(set) var plainSendApprovalID: String?

    /// 這個聊天等著的核准卡,而且輸入列的文字有機會當它的拒絕理由(不看使用者取消與草稿內容):
    /// 聊天連得上、沒有附件,加上 `AgentRequestsModel.denyReasonCard` 的條件(能答、有 `deny_reason`)。
    private var awaitingDenyReasonCard: AgentRequestCard? {
        guard features.answer, !isOffline, attachments.isEmpty else { return nil }
        return agentRequests?.denyReasonCard(forPane: paneID)
    }

    /// 輸入列現在的文字會當這個聊天核准卡的拒絕理由(#976)。使用者取消、或文字以 `!`(shell 指令)、`/`(slash 指令)
    /// 開頭時是 `nil`:指令照原本的路徑處理,不會被當成理由(要寫以這兩個字開頭的理由,用核准卡的「Deny with Note…」)。
    public var denyReasonCard: AgentRequestCard? {
        guard let card = awaitingDenyReasonCard, card.id != plainSendApprovalID, !Self.isCommandLike(draft) else { return nil }
        return card
    }

    public var sendsAsDenyReason: Bool { denyReasonCard != nil }

    /// 拒絕理由送出後結果不明:放回輸入框的理由,在使用者明確改成一般訊息(或清空)前不會當成一般訊息送出。
    public var holdsUnconfirmedDenyReason: Bool {
        drafts.isHeld(chatKey: chatKey, session: boundSessionID ?? knownSessionID)
            && denyReasonCard == nil && !Self.isCommandLike(draft)
    }

    /// 取消「當作拒絕理由」:這張核准卡上輸入列改回一般送出(文字會送給 Agent)。
    public func cancelDenyReason() {
        plainSendApprovalID = awaitingDenyReasonCard?.id
        drafts.setHeld(false, chatKey: chatKey)
    }

    private static func isCommandLike(_ text: String) -> Bool {
        guard let first = text.drop(while: \.isWhitespace).first else { return false }
        return first == "!" || first == "/"
    }

    /// 不是選取中主機時的主機名(標題列第一段);選取中主機為 `nil`。每次算標題列時才問，
    /// 換選取中主機或主機改名後，已開啟的聊天也跟著更新(#31)。
    private let hostName: @MainActor () -> String?
    private let client: HerdrClient
    private let transcripts: TranscriptReader
    /// 對話紀錄來源(#684):讀取、跟隨、往前補讀、修剪與快取都在裡面,對外只交出增量(`apply(_:)` 套到時間軸)。
    private let feed: TranscriptFeed
    /// 追蹤內容停在離開中(測試用)。
    package var isHoldingFollowForLeaving: Bool { feed.hasLeavingWaiters }
    private let clock: ConversationClock
    /// 點進聊天的步驟計時(#659);`nil` 時不量。
    private let timings: OperationTimingSink?
    let diagnosticEvents: DiagnosticEvents?
    /// 上一次記進診斷的讀取失敗原因(同一個原因重試時不重記)。
    private var lastReadFailure: ErrorDescriptor?
    /// 點進聊天(model 建立)的時間,算到第一次顯示可讀訊息。
    private let openedAt = ContinuousClock.now
    @ObservationIgnored private var openTiming = OpenTimingState()
    /// 列表傳來的 session:快取只在與它相同時秒開或離線顯示(F5.3、#97)。
    private let knownSessionID: String?
    /// 列表已看到的對話目標(#661):讀主機狀態時就先並行定位。
    private let knownTarget: TranscriptTarget?
    /// 列表看到的對話來源:第一份快照之前就知道不是 herdr 的 Pane。
    private let knownOrigin: ConversationOrigin?
    /// 快取記住的來源:快照與列表都還沒有時用。
    private var cachedOrigin: ConversationOrigin?
    /// 這段聊天從哪裡來,依序:快照、列表看到的 Agent、快取;都沒有是 `nil`。
    private var origin: ConversationOrigin? { currentAgent.map(ConversationOrigin.init) ?? knownOrigin ?? cachedOrigin }
    public var isOriginKnown: Bool { origin != nil }
    /// 這段對話能用哪些入口。
    public var features: ConversationFeatures {
        ConversationFeatures(
            origin: origin, isReadOnly: isReadOnly,
            supportsAttachments: composerAttachments.isAvailable,
            hasSession: (boundSessionID ?? knownSessionID) != nil)
    }
    private let drafts: DraftStore
    private let delivery: PromptDelivery
    private let safeSend: SafeSend
    /// 同一個對話依序送出(#892)。
    private let sendLane: SendLane
    /// 送出前依序經過的步驟(#299):機密偵測、離線佇列…由建立者注入。
    private let sendPipeline: SendPipeline
    /// 管線裡的離線佇列(#301):離線時送出的訊息排在這台主機的佇列;沒有這個步驟時離線不能送出。
    public var offlineQueue: OfflineQueue? { offlineQueueStep?.queue }
    private let offlineQueueStep: OfflineQueueStep?
    /// 這個聊天(pane)排隊中與沒送出的訊息，畫在對話最下面。
    public var queuedPrompts: [QueuedPrompt] { offlineQueue?.entries(forPane: paneID) ?? [] }

    /// 放回輸入框：拿出佇列，文字接在目前的草稿前面(不蓋掉新打的)。
    public func putBack(_ id: QueuedPrompt.ID) {
        guard let entry = offlineQueue?.takeBackEntry(id) else { return }
        putBackInDraft(entry.text)
        // 「可能已送出」的訊息:使用者原文再送時沿用原識別碼與 session(改過文字就是另一則,換新的)。
        // 依放回順序保存(FIFO,同文字多筆各留各的,先放回的先用);只有「可能已送出」的才記,最多 `carriedSendLimit` 筆。
        if entry.problem == .mayHaveBeenSent, let key = entry.idempotencyKey {
            carriedSends.append(CarriedSend(text: entry.text, key: key, session: entry.sessionID))
            if carriedSends.count > Self.carriedSendLimit { carriedSends.removeFirst(carriedSends.count - Self.carriedSendLimit) }
        }
    }

    private struct CarriedSend {
        let text: String
        let key: String
        let session: String?
    }
    public static let carriedSendLimit = 8
    /// 放回輸入框的「可能已送出」訊息的原識別碼。只在放回到使用者下一次送出之間有效:
    /// 下一次送出的文字等於某筆放回項就沿用最早那筆,不等於任何一筆就整批丟棄(改過文字就是另一則,之後同樣的字也不能誤用)。
    private var carriedSends: [CarriedSend] = []

    /// 取消排隊中的訊息，或刪除沒送出的。
    public func deleteQueued(_ id: QueuedPrompt.ID) {
        offlineQueue?.remove(id)
    }

    /// 主機上的 Send When Done 佇列(#305);這個聊天沒有時是 `nil`。
    public var visibleSendWhenDoneQueue: SendWhenDoneModel? { features.sendWhenDone ? sendWhenDoneQueue : nil }
    package let sendWhenDoneQueue: SendWhenDoneModel?

    /// 編輯 Send When Done 佇列裡的一則:從主機佇列拿掉，文字放回輸入框(接在目前的草稿前面)。
    public func editSendWhenDone(_ id: SendWhenDoneItem.ID) async {
        guard let text = await visibleSendWhenDoneQueue?.takeBack(id) else { return }
        putBackInDraft(text)
    }

    /// 管線裡的機密偵測步驟(#302):畫面依它的 `review` 開說明 sheet。
    public let secretCheck: SecretCheck?
    private let slashDiscovery: (any SlashDiscovering)?
    private let modelCatalogProvider: (any ModelCatalogProviding)?
    private let haptics: any Haptics
    /// 主機收下 prompt(成功送出)時呼叫;請求評分用(#34)。
    @ObservationIgnored public let onPromptDelivered: (@MainActor () -> Void)?
    @ObservationIgnored private var kickTask: Task<Void, Never>?
    /// 「已停止」2 秒後的收起;agent 又開始工作或有新的停止時取消(#220)。
    @ObservationIgnored private var stoppedCollapseTask: Task<Void, Never>?
    /// 每輪的 Pane 畫面(#559):所有看畫面的用途向它要,同一輪最多讀一次。
    @ObservationIgnored private var screens: PaneScreenRound
    /// 工作中讀畫面的節奏(#204)。
    @ObservationIgnored private var workingScreenReads = WorkingScreenReads()
    /// 這次輪詢若在工作中，可以讀畫面更新即時預覽與背景 agents 窗格;不行時沿用上次的。
    @ObservationIgnored private var workingScreenDue = true
    private let sleep: Sleep
    /// 這台主機的主機更新來源(#163);沒有時自己讀快照。
    private let updates: HostUpdates?
    /// `run()` 期間下一次輪詢的等待(間隔到或被叫醒)。
    @ObservationIgnored private var pollDue: WakeSignal?
    /// 來源每交出一次事件就加一:畫面讀的路徑、session 與即時預覽(都來自來源,來源本身不被觀察)靠它重算。
    private var feedRevision = 0
    /// 目前綁定的 session(herdr 回報的 id 或路徑)。
    private var boundSessionID: String? {
        _ = feedRevision
        return feed.boundSessionID
    }
    /// 對話紀錄在主機上的路徑。
    private var transcriptPath: String? {
        _ = feedRevision
        return feed.path
    }
    /// 聊天通道頁面的解碼在背景做(#498);測試用:每次背景計算開頭呼叫(在背景執行緒上)。
    package var onTranscriptWork: (@Sendable () -> Void)? {
        get { feed.onTranscriptWork }
        set { feed.onTranscriptWork = newValue }
    }
    /// 畫面跟隨尾端(由畫面告知)。只有跟隨中才修剪最舊的訊息：讀者正在看的不會被拿掉。
    public var isFollowingLatest: Bool {
        get { feed.isFollowingLatest }
        set { feed.isFollowingLatest = newValue }
    }
    /// 跟隨尾端時記憶體裡最多保留的訊息數(含往上翻的舊頁;與快取的上限相同)。
    public static let followingMessageLimit = TranscriptFeed.followingMessageLimit
    /// 往上翻讀到的舊訊息上限(見 `TranscriptFeed.scrollbackMessageLimit`)。
    public static let scrollbackMessageLimit = TranscriptFeed.scrollbackMessageLimit
    /// 對話時間軸:列身分由它分配,新內容只以增量餵給它(#481)。
    @ObservationIgnored private var timeline = ConversationTimeline()
    @ObservationIgnored private var waitingSince: Date?
    /// 最近一次輪詢看到的 agent(送出時重讀失敗的後備)。
    /// 知道 Agent 後預載 slash 清單(#469);之後每次輪詢檢查是否過期,超過 60 秒在背景重讀。
    private var currentAgent: Agent? {
        didSet {
            preloadSlash()
            // 送出的去處變了(例如改成貼到群組):畫面上的選單不能再用。
            if let oldValue, let currentAgent, Self.offersSkills(oldValue) != Self.offersSkills(currentAgent) {
                slash.markStale()
                slash.refreshIfNeeded()
            }
        }
    }

    private static func offersSkills(_ agent: Agent) -> Bool { ConversationFeatures(origin: ConversationOrigin(agent)).skills }

    /// 預載 slash 清單:要等 Agent 已知、對話紀錄路徑也找到(session 內的 skill 才讀得到)才開始,
    /// 不為預載自己讀 snapshot 或定位。
    private func preloadSlash() {
        guard currentAgent != nil, feed.path != nil else { return }
        slash.refreshIfNeeded()
    }
    /// 最近一次輪詢看到的 Agent 種類(畫面依種類調整說明，例如 Codex 等 session 的提示)。
    public var agentKind: String? { currentAgent?.kind }
    /// 第一則訊息送出後才有對話紀錄的 Agent(Codex):等待畫面換成對應說明。
    public var transcriptStartsAfterFirstMessage: Bool { AgentCatalog.profile(forHerdrName: currentAgent?.kind ?? "").screen.transcriptStartsAfterFirstMessage }
    /// Agent 所在的 workspace(更多選單的「顯示版面」用,#381)。
    public var workspaceID: String? { currentAgent?.workspaceID }
    @ObservationIgnored private var lastPolledStatus: AgentStatus?
    /// 這一輪有沒有宣告要背景 agents 窗格(`screenStateWants` 算出,`applyAgentsPane` 讀)。
    @ObservationIgnored private var agentsPaneRequested = false
    /// 卡片在 body 中取用時才建立，所以不參與觀察(避免在畫面更新中改變被觀察的狀態)。
    @ObservationIgnored private var workflowModels: [String: WorkflowModel] = [:]
    @ObservationIgnored private var presenceSequence = PresenceSequence()

    // MARK: 離開期間摘要(#308)

    /// 上次離開這個聊天的時間(由 `MergedAgentListModel.awayStart(for:)` 接上;沒開過的聊天是 `nil`)。
    @ObservationIgnored public let awayStart: (@MainActor () -> Date?)?
    /// 第一次讀到離開起點時定下來的(離開起點，進來的時間);之後不變，聊天開著時發生的項目不會被算進去。
    @ObservationIgnored private var awayLatch: (from: Date, cutoff: Date)?
    /// 離開超過 15 分鐘回來時的摘要;其餘為 `nil`。
    package private(set) var awaySummary: AwaySummary?
    /// 離開期間那段是否收合(只留最後一句)。
    package var isAwayCollapsed = false

    /// 畫面上要畫的列:收合時藏起離開期間那段(最後一句留著)。
    package var visibleEntries: [ConversationEntry] {
        guard isAwayCollapsed, let awaySummary else { return entries }
        let hidden = awaySummary.hiddenIDs(in: entries.map(\.id))
        return entries.filter { !hidden.contains($0.id) }
    }

    /// app 進背景的時間(聊天一直開著時的離開起點，#308)。
    @ObservationIgnored private var backgroundedAt: Date?

    /// app 進背景或回到前景(由畫面的 scenePhase 回報):進背景記起點，回來時離開起點與這次進來的時間重新定下來，
    /// 之後的摘要規則同進出聊天畫面(離開 15 分鐘以上才出現)。
    public func scenePhaseChanged(isBackground: Bool) {
        if isBackground {
            if backgroundedAt == nil { backgroundedAt = clock.now() }
            return
        }
        guard let from = backgroundedAt else { return }
        backgroundedAt = nil
        awayLatch = (from, clock.now())
        updateAwaySummary()
    }

    private func updateAwaySummary() {
        if awayLatch == nil, !items.isEmpty, let from = awayStart?() { awayLatch = (from, clock.now()) }
        awaySummary = awayLatch.flatMap { AwaySummary.make(items: items, awayFrom: $0.from, cutoff: $0.cutoff) }
    }
    /// 聊天所在主機接上的來源與回呼(#566):建立時一次給齊,之後畫面不能改。
    public struct HostLinks {
        public var youShouldKnow: YouShouldKnowModel?
        public var agentFiles: AgentFileLoads?
        public var gitChanges: (any GitChangesReading)?
        public var sessionStatusReader: (any ClaudeSessionStatusReading)?
        public var agentSessionStatusReaders: [AgentID: any ClaudeSessionStatusReading]
        /// 這台主機的 Agent 整合(#828):聊天讀不到 session 時說明並提供安裝;`nil` 時行為不變。
        public var agentIntegration: AgentIntegrationModel?
        public var onPromptDelivered: (@MainActor () -> Void)?
        public var awayStart: (@MainActor () -> Date?)?
        /// 點進聊天的步驟計時(#659);`nil` 時不量。
        public var operationTimings: OperationTimingSink?
        /// 作答結果的診斷事件(#713):只記種類與代碼;`nil` 時不記。
        public var diagnosticEvents: DiagnosticEvents?
        /// 點進聊天的讀取限額(#656):每次讀取當下問,由平台注入的網路類型決定;沒給時用保守值。
        public var readLimits: @MainActor () -> TranscriptReadLimits
        /// 同一台主機的依序送出(#892,與離線佇列共用):同一個對話一次只送一則;`nil` 時這個聊天自己一條。
        public var sendLane: SendLane?
        /// 主機上的 Send When Done 佇列(#305),只讀回與整理,不排入新訊息。
        public var sendWhenDoneQueue: SendWhenDoneModel?

        public init(
            youShouldKnow: YouShouldKnowModel? = nil, agentFiles: AgentFileLoads? = nil,
            gitChanges: (any GitChangesReading)? = nil, sessionStatusReader: (any ClaudeSessionStatusReading)? = nil,
            agentSessionStatusReaders: [AgentID: any ClaudeSessionStatusReading] = [:],
            onPromptDelivered: (@MainActor () -> Void)? = nil, awayStart: (@MainActor () -> Date?)? = nil,
            operationTimings: OperationTimingSink? = nil, readLimits: @escaping @MainActor () -> TranscriptReadLimits = { .conservative },
            diagnosticEvents: DiagnosticEvents? = nil, agentIntegration: AgentIntegrationModel? = nil, sendLane: SendLane? = nil,
            sendWhenDoneQueue: SendWhenDoneModel? = nil
        ) {
            self.sendWhenDoneQueue = sendWhenDoneQueue
            self.sendLane = sendLane
            self.agentIntegration = agentIntegration
            self.diagnosticEvents = diagnosticEvents
            self.youShouldKnow = youShouldKnow
            self.agentFiles = agentFiles
            self.gitChanges = gitChanges
            self.sessionStatusReader = sessionStatusReader
            self.agentSessionStatusReaders = agentSessionStatusReaders
            self.onPromptDelivered = onPromptDelivered
            self.awayStart = awayStart
            self.operationTimings = operationTimings
            self.readLimits = readLimits
        }
    }

    public init(
        client: HerdrClient, transcripts: TranscriptReader, paneID: String, knownSessionID: String?, knownTarget: TranscriptTarget? = nil, knownAgent: Agent? = nil,
        awaitsNewAgent: Bool = false, cache: any ConversationCache, clock: ConversationClock = ConversationClock(), openLines: Int? = nil,
        openMaxBytes: Int? = nil, pageLines: Int = 200,
        drafts: DraftStore = DraftStore(), slashDiscovery: (any SlashDiscovering)? = nil, haptics: any Haptics = SilentHaptics(),
        hostName: @escaping @MainActor () -> String? = { nil },
        images: ComposerAttachments.Dependencies? = nil,
        updates: HostUpdates? = nil,
        sendStages: SendStages = SendStages(),
        links: HostLinks = HostLinks(),
        modelCatalog: (any ModelCatalogProviding)? = nil,
        sleep: @escaping Sleep = Sleeping.task,
        readOnlyDevice: ReadOnlyDeviceTracker = ReadOnlyDeviceTracker()
    ) {
        self.awaitsNewAgent = awaitsNewAgent
        self.readOnlyState = readOnlyDevice
        self.modelCatalogProvider = modelCatalog
        self.updates = updates
        composerAttachments = ComposerAttachments(dependencies: images, drafts: drafts, chatKey: paneID)
        self.client = client
        self.transcripts = transcripts
        self.paneID = paneID
        self.knownSessionID = knownSessionID
        self.knownTarget = knownTarget ?? knownAgent?.transcriptTarget
        self.knownOrigin = knownAgent.map(ConversationOrigin.init)
        // 其他來源的對話可能直接以終端機開啟(不讀對話),標題先取列表看到的那個。
        if let knownAgent, knownAgent.source != nil { title = AgentRowText.title(for: knownAgent, siblings: []) }
        self.timings = links.operationTimings
        self.diagnosticEvents = links.diagnosticEvents
        self.clock = clock
        feed = TranscriptFeed(
            reader: transcripts, cache: cache, chatKey: paneID,
            knownKey: knownAgent?.conversationKey ?? knownTarget?.key ?? knownSessionID.map { .session($0) }, clock: clock,
            readLimits: { [readLimits = links.readLimits] in
                // 測試可以指定開啟的行數與上限(覆蓋網路類型的限額)。
                var limits = readLimits()
                if let openLines { limits.openLines = openLines }
                if let openMaxBytes { limits.maxBytes = openMaxBytes }
                return limits
            }, pageLines: pageLines, timings: links.operationTimings)
        self.drafts = drafts
        self.haptics = haptics
        self.hostName = hostName
        self.sleep = sleep
        delivery = PromptDelivery(client: client, sleep: sleep)
        safeSend = SafeSend(client: client, sleep: sleep)
        sendLane = links.sendLane ?? SendLane(diagnostics: { [events = links.diagnosticEvents] in events ?? .discarding })
        screens = PaneScreenRound()
        secretCheck = sendStages.secretCheck
        sendWhenDoneQueue = links.sendWhenDoneQueue
        offlineQueueStep = sendStages.offlineQueue
        youShouldKnow = links.youShouldKnow
        agentFiles = links.agentFiles
        gitChanges = links.gitChanges
        sessionStatusReader = links.sessionStatusReader
        agentSessionStatusReaders = links.agentSessionStatusReaders
        agentIntegration = links.agentIntegration
        onPromptDelivered = links.onPromptDelivered
        awayStart = links.awayStart
        sendPipeline = SendPipeline(steps: sendStages.steps, clock: SendPipelineClock(now: clock.now, sleep: sleep))
        self.slashDiscovery = slashDiscovery
        slash = SlashMenuModel(loader: { nil })
        draft = drafts.text(chatKey: paneID, session: knownSessionID)
        slash.loader = { [weak self] in await self?.slashCatalog() }
        slash.onPick = { [weak self] command in self?.pick(slash: command) }
        screens.readState = { [weak self] want in await self?.readScreenState(want) }
        slash.update(draft: draft, caret: draftCaret)
        controlSwitcher.host = self
        feed.onEvent = { [weak self] event in self?.handle(event) }
        feed.onCachedOrigin = { [weak self] origin in self?.cachedOrigin = origin }
        feed.onPathChange = { [weak self] path in
            // 對話紀錄的路徑出現或換了:清單要連同 session 內的 skill 一起重讀(#469)。
            self?.slash.markStale()
            self?.preloadSlash()
        }
        // 記憶體層有這個聊天最近的內容:同步還原,打開時第一幀就有內容(不閃骨架)。
        if feed.restoreFromMemory() {
            phase = .ready
            var next = openPrepare
            next.apply(.cacheLoaded(hasContent: true), at: clock.now())
            openPrepare = next
        }
    }

    /// 這個 agent 的 slash 清單(#15):Claude 在主機上發現;Antigravity 用固定清單;其他沒有選單(`nil`)。
    /// 還沒輪詢過時先讀一次 snapshot 以知道 agent 種類。沒有發現器時(測試)只有內建指令並標示不完整。
    private func slashCatalog() async -> SlashCatalog? {
        var agent = currentAgent
        if agent == nil {
            var snapshot = liveSnapshot
            if snapshot == nil { snapshot = try? await client.snapshot() }
            agent = snapshot?.agents.first { $0.paneID == paneID }
        }
        guard let agent else { return nil }
        // 確定沒有選單是「完整的空清單」:換得掉先前載入的,也不重試。
        guard Self.offersSkills(agent) else { return SlashCatalog(sections: [], isComplete: true) }
        let menu = AgentCatalog.profile(forHerdrName: agent.kind).transcript?.slashMenu ?? .none
        if agent.source != nil, menu != .none { return await sourceSkills(of: agent) }
        switch menu {
        case .none:
            return nil
        case .fixed(let commands):
            let fixed = SlashCatalog(fixed: commands)
            // Codex、Antigravity 的 skill 由主機回報(#1509);主機沒宣告或沒有發現器就維持內建清單。
            guard let slashDiscovery else { return fixed }
            let list: AgentSkillList?
            do {
                list = try await slashDiscovery.agentSkills(paneID: paneID)
            } catch {
                // 請求失敗:先給內建清單、標示不完整,照既有機制重試;不是 Agent 不符,不記診斷。
                return SlashCatalog(sections: fixed.sections, isComplete: false)
            }
            guard let list else { return fixed }
            guard belongs(list, to: agent) else { return fixed }
            let skills = list.catalog
            let builtIn = commands.map { (source: SlashSource.builtIn, command: $0) }
            let listed = skills.sections.flatMap { section in section.commands.map { (source: section.source, command: $0) } }
            return SlashCatalog.merged(builtIn + listed, isComplete: skills.isComplete)
        case .discovered:
            guard let slashDiscovery else { return SlashCatalog(sections: [SlashSection(source: .builtIn, commands: ClaudeBuiltinCommands.all)], isComplete: false) }
            return await slashDiscovery.catalog(cwd: agent.cwd, transcriptPath: feed.path, paneID: paneID)
        }
    }

    /// 其他來源的對話只列主機回報的 skill 與自訂指令。`nil` 是沒讀到或主機服務還不能列,由選單照既有間隔重試。
    private func sourceSkills(of agent: Agent) async -> SlashCatalog? {
        guard let slashDiscovery, await client.hostAdvertises(.slashListSources) == true,
              let list = try? await slashDiscovery.agentSkills(paneID: paneID)
        else { return nil }
        return belongs(list, to: agent) ? list.catalog : nil
    }

    /// 主機回的必須是這個聊天的 Agent;不符就不用這份清單,並記診斷。
    private func belongs(_ list: AgentSkillList, to agent: Agent) -> Bool {
        let mismatch = UnknownInterpretation.kinds(slashListAgent: list.agent, expected: agent.kind)
        unknownInterpretations.note(mismatch, agent: agentKind, to: diagnosticEvents)
        return mismatch.isEmpty
    }

    /// 快取 key。目前一個聊天對應一個 pane;多 agent 的 workspace 聊天(合併多個 pane)是之後的票。
    private var chatKey: String { paneID }

    // MARK: - 開啟

    /// 畫面變成可見(開啟聊天、回到前景;`run()` 一開始):當作重新開啟。已在追蹤時，離開期間落後太多就讀新視窗，
    /// 不逐段重播積壓(R-B08、F5.3 第 3 點);畫面還空著時先顯示快取。
    public func reopen() async {
        preloadSlash()
        await restoreFromCache()
    }

    /// 列表傳來的 session 與快取相同時，立刻顯示快取並從游標續讀(F5.3 第 1 點)。
    /// 列表還沒給 session(冷啟動、從推播打開)時也先顯示這個聊天上次的快取(#356):之後快照回報的 session 不同，
    /// 輪詢綁定新 session 時丟掉快取，舊內容留著到新內容讀回來(#329)。
    public func restoreFromCache() async {
        defer { applyOpen(.cacheLoaded(hasContent: !items.isEmpty)) }
        guard items.isEmpty else { return }
        if await feed.restoreFromCache() { phase = .ready }
    }

    // MARK: - 進入聊天的準備(#942、spec #940 選 B)

    /// 準備狀態機(#941)。畫面在 `isHoldingForOpen` 時顯示骨架、列表不收到內容;放出時一次渲染並貼底。
    public private(set) var openPrepare = OpenPrepare()
    @ObservationIgnored private var openTickTask: Task<Void, Never>?

    /// 點進聊天(`run()` 一開始):準備開始計時。重複呼叫沒有作用(狀態機只認第一次)。
    public func beginOpen() {
        applyOpen(.started)
    }

    /// 時間到(測試直接呼叫;正式由 `scheduleOpenTick` 的計時叫)。
    package func openTick() {
        applyOpen(.tick)
    }

    private func applyOpen(_ event: OpenPrepare.Event) {
        if case .ready = openPrepare.phase { return }
        // 沒變就不寫回:列表內容的觀察範圍(#584)不該因為重複的主機事件重算。
        var next = openPrepare
        next.apply(event, at: clock.now())
        if next != openPrepare { openPrepare = next }
        scheduleOpenTick()
    }

    /// 下一個需要 `.tick` 的時間點到了就送一次;換了時間點就重排。
    private func scheduleOpenTick() {
        openTickTask?.cancel()
        openTickTask = nil
        guard let wake = openPrepare.nextWake else { return }
        let remaining = max(0, wake.timeIntervalSince(clock.now()))
        let sleep = self.sleep
        openTickTask = Task { @MainActor [weak self] in
            do { try await sleep(.seconds(remaining)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.openTick()
        }
    }

    /// 還在準備:列表不收到內容、畫面是骨架。只對「會有對話內容」的狀態(載入中、就緒)生效;
    /// 等 session、缺整合、無紀錄等說明畫面不必等主機。
    public var isHoldingForOpen: Bool {
        guard openPrepare.showsSkeleton else { return false }
        return phase == .loading || phase == .ready
    }

    /// 進入聊天的準備超過約 0.4 秒:工具列顯示小型進度指示(規則在 `OpenPrepare.showsProgress`)。
    public var showsOpenProgress: Bool { isHoldingForOpen && openPrepare.showsProgress }

    /// 沒快取且主機失敗:骨架加錯誤與重試(不渲染空畫面)。
    public var showsOpenFailure: Bool { openPrepare.phase == .failed || isOffline && showsOpenSkeleton && items.isEmpty && !isHoldingForOpen }

    /// 骨架上的「再試一次」:立刻重讀主機。
    public func retryOpen() {
        pollDue?.wake()
    }

    // MARK: - 點進聊天的步驟計時(#659)

    /// 記一步(名稱固定 `chatOpen.*`,只有毫秒與成敗,不含內容);沒接計時時直接執行。
    private func timed<T>(_ name: String, _ body: () async throws -> T) async throws -> T {
        try await OperationTimer.measure("chatOpen.\(name)", sink: timings, body)
    }

    private func noteTiming(_ name: String, milliseconds: Int = 0) {
        timings?(OperationTiming(name: "chatOpen.\(name)", milliseconds: milliseconds, at: Date()))
    }

    /// 第一次有可讀訊息可看(快取或主機讀回來的)時記從點進聊天起的總時間,只記一次。
    private func noteFirstReadableIfNeeded() {
        guard timings != nil, !openTiming.firstReadableNoted, Self.hasReadableMessage(in: items) else { return }
        openTiming.firstReadableNoted = true
        let elapsed = ContinuousClock.now - openedAt
        noteTiming("firstReadable", milliseconds: Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
    }

    private struct OpenTimingState {
        var snapshotNoted = false
        var firstReadableNoted = false
    }

    // MARK: - 輪詢

    /// 畫面可見且 app 在前景時執行，直到所在的 task 被取消。agent 工作中或等你回答時每 2 秒，否則每 4 秒
    /// (指令預算：工作中每分鐘 ≤60 個主機指令、閒置 ≤30,R-F01);同時每 30 秒回報在場。
    /// 有主機更新來源時一起保持它的即時更新，這個 Agent 在快照裡變了就立刻再輪詢一次，不等間隔(#163)。
    /// 期間連線快速偵測斷線(最壞約 15 秒顯示離線)。
    public func run(sleep: @escaping Sleep = Sleeping.task) async {
        let runID = UUID()
        currentRunID = runID
        slash.restartRetries()
        let pollDue = WakeSignal(sleep: sleep)
        self.pollDue = pollDue
        // 不讀快照時靠 keepalive／心跳發現離線：畫面可見期間縮短到最壞約 15 秒。
        await client.beginQuickDisconnectDetection()
        beginOpen()
        await reopen()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.reportPresence(sleep: sleep) }
            group.addTask { await self.refreshToolOutputSupport() }
            group.addTask { await self.refreshDelegationInfoSupport() }
            group.addTask { await self.armLoadingIndicator(sleep: sleep) }
            group.addTask { await self.armLoadingSkeleton(sleep: sleep) }
            if let updates {
                group.addTask { await updates.liveUpdates.attach() }
                group.addTask { await self.wakeOnChanges(from: updates) }
            }
            while !Task.isCancelled {
                await poll()
                await refreshSessionStatusIfDue()
                await refreshControlsIfDue()
                do {
                    // 輪詢期間被叫醒就不等。
                    try await pollDue.wait(atMost: pollInterval)
                } catch {
                    break
                }
            }
            group.cancelAll()
        }
        // 場景重新可見時新的 run 可能已經開始(#219):追蹤與節奏是它的，不收。
        let isCurrentRun = currentRunID == runID
        if isCurrentRun {
            currentRunID = nil
            feed.stopFollowing()
            self.pollDue = nil
        }
        if isCurrentRun { slash.cancelBackgroundReload() }
        await feed.flushCache()
        await client.endQuickDisconnectDetection()
        // 畫面不在了：主機推送尾端的連線方式(HTTPS)停止追蹤。下次開啟從游標重新開始。
        if isCurrentRun, currentRunID == nil { await feed.stopHostFollowing() }
    }

    /// 讀這個 session 的 status line 狀態(#388):只有 Claude Code、知道 session id 時;至少隔 `sessionStatusInterval` 秒才再讀。
    /// 讀不到(沒有檔案、未安裝、舊版主機服務、連線錯誤)一律清成 `nil`,畫面退回對話紀錄算法、不空白。
    package func refreshSessionStatusIfDue() async {
        let reader = agentKind.flatMap { agentSessionStatusReaders[AgentID(herdrName: $0)] } ?? sessionStatusReader
        guard features.herdrPane, let reader, feed.dialect?.readsSessionStatus == true, let session = boundSessionID ?? knownSessionID,
              ClaudeSessionStatus.isValidSessionID(session) else {
            sessionStatus = nil
            if isSessionStatusLoading { isSessionStatusLoading = false }
            return
        }
        let now = clock.now()
        if let last = sessionStatusReadAt, now.timeIntervalSince(last) < Self.sessionStatusInterval { return }
        sessionStatusReadAt = now
        let statuses = try? await reader.sessionStatuses(sessionIDs: [session])
        guard !Task.isCancelled else { return }
        let status = statuses?[session].flatMap { $0.isFresh(at: now) ? $0 : nil }
        if status != sessionStatus { sessionStatus = status }
        if isSessionStatusLoading { isSessionStatusLoading = false }
    }

    /// 載入超過 `loadingSkeletonDelay` 還沒有內容才畫骨架。
    private func armLoadingSkeleton(sleep: Sleep) async {
        loadingSkeletonArmed = false
        guard phase == .loading, items.isEmpty else { return }
        do { try await sleep(Self.loadingSkeletonDelay) } catch { return }
        loadingSkeletonArmed = true
    }

    /// 載入超過 `loadingIndicatorDelay` 還沒有內容才開啟進度指示。
    private func armLoadingIndicator(sleep: Sleep) async {
        loadingIndicatorArmed = false
        guard phase == .loading, items.isEmpty else { return }
        do { try await sleep(Self.loadingIndicatorDelay) } catch { return }
        loadingIndicatorArmed = true
    }

    /// 剛建立的聊天:列表還沒出現時先重讀一次清單,仍沒有才說明 Agent 不在了。
    @ObservationIgnored private var awaitsNewAgent = false

    /// 手上的對話參照主機不認得了,下一次輪詢先重讀 Agent 清單。
    @ObservationIgnored private var needsFreshAgents = false

    /// 目前的 `run()`;舊的 run 晚於新的結束時據此不收新的資源。
    @ObservationIgnored private var currentRunID: UUID?

    /// 這個 Agent 在主機更新來源的快照裡變了(狀態事件觸發的重讀):叫醒輪詢。
    private func wakeOnChanges(from updates: HostUpdates) async {
        for await agent in updates.changes(for: paneID) where agent != currentAgent {
            pollDue?.wake()
        }
    }

    /// 主機更新來源在訂閱事件時用它的快照;還沒連上、斷線或沒有事件訂閱時是 `nil`,改自己讀(#163)。
    private var liveSnapshot: HostSnapshot? {
        guard let updates, updates.isSubscribed else { return nil }
        return updates.snapshot
    }

    /// 輪詢有沒有先行送出定位(測試斷言「沒有」用)。
    package var hasPrefetchedLocate: Bool { feed.hasPrefetchedLocate }

    /// 一次輪詢：快照(主機更新來源的，或自己讀)→ 綁定 session → 讀對話紀錄。
    public func poll() async {
        // 沒有新的列時也要記看不懂的核准種類(診斷)。
        defer { noteUnknownPermission() }
        var reachedHost = true
        defer { if reachedHost, !Task.isCancelled { applyOpen(.hostArrived) } }
        let snapshot: HostSnapshot
        // 列表已知對話目標時,找對話檔與讀主機狀態同時開始(#661);session 換了的話 `feed.read` 會丟掉這次結果重找。
        if needsFreshAgents {
            needsFreshAgents = false
            await updates?.load()
        }
        if liveSnapshot == nil, let knownTarget { feed.prefetchLocate(knownTarget) }
        if let liveSnapshot {
            snapshot = liveSnapshot
            openTiming.snapshotNoted = true
        } else {
            do {
                if openTiming.snapshotNoted {
                    snapshot = try await snapshotRetryingOnce()
                } else {
                    openTiming.snapshotNoted = true
                    snapshot = try await timed("snapshot") { try await snapshotRetryingOnce() }
                }
            } catch {
                reachedHost = false
                await showOffline()
                return
            }
        }
        isOffline = false
        offlineUpdatedAt = nil
        if banner == .offline { banner = nil }
        // 重連後的 Agent 列表交給離線佇列比對、補送(#301;主機更新來源讀到的也會交給它)。
        offlineQueue?.receive(snapshot)
        // 送出時被拒過就維持唯讀。
        readOnlyState.observe(.reported((try? await client.isReadOnlyDevice()) == true))
        currentAgent = snapshot.agents.first { $0.paneID == paneID }
        controlSwitcher.noteSession(controlSessionKey)
        if currentAgent != nil { awaitsNewAgent = false }
        // 背景子 Agent 清單只屬於取得它的那個 session(#1722);清單開著就重讀。
        let stopsOne = await client.hostAdvertises(.agentStopOne) == true
        if hostStopsOneAgent != stopsOne { hostStopsOneAgent = stopsOne }
        if currentAgent?.sessionID != subagentListSession {
            subagentListSession = currentAgent?.sessionID
            dropSubagentList()
            if showsBackgroundList { await readBackgroundAgents() }
        }
        guard let agent = currentAgent else {
            if awaitsNewAgent {
                awaitsNewAgent = false
                needsFreshAgents = true
                return
            }
            clearSuggestion()
            unbind()
            phase = .agentGone
            agentStatus = nil
            updateWorkingSince()
            return
        }
        agentStatus = agent.inputPending && agent.status != .working ? .blocked : agent.status
        settleStopResult()
        screens.begin()
        workingScreenDue = workingScreenReads.allowsRead(isWorking: agentStatus == .working, at: clock.now())
        // 這一輪要主機判讀的項目一次宣告,合成一個 `pane.screen_state` 請求(結構上一輪最多一次)。
        // 其他來源沒有 herdr Pane,不讀畫面。
        screens.declare(features.herdrPane ? screenStateWants(for: agent) : [])
        title = AgentRowText.title(for: agent, siblings: snapshot.siblings(of: agent))
        tabName = AgentListProjection.tabPosition(of: agent.tabID, in: snapshot).map { AgentListProjection.tabName(label: $0.tab.label, position: $0.position) } ?? ""
        if agent.source != nil {
            await readSourceConversation(agent, sources: snapshot.agentSources)
            return
        }
        // 讀 Pane 畫面(建議提示詞、即時預覽、背景 agents 窗格)排在讀對話紀錄之後(#356):
        // 慢網路下對話內容先出來，不等這幾個依序的請求。沒有對話紀錄可讀的情況(不支援、還沒有 session)照舊先讀畫面。
        let agentDialect = AgentCatalog.profile(forHerdrName: agent.kind).transcript
        let readScreens = { [self] in
            // 有只能到終端機回答的請求時由 model 讀一次設定狀態,入口才有依據;不靠卡片 view 的 `.task`(#1288)。
            if awaitsTerminalAnswer { prepareQuestionIntegrationInBackground() }
            noteScreenRequestInterpretations(agent)
            let suggestionRead = await readSuggestion(agent)
            applySuggestion(suggestionRead, agent: agent)
            await refreshLivePreview()
            // 背景 agents 窗格只有支援 subagent 的方言(Claude)有。
            if agentDialect?.supportsSubagents == true { await applyAgentsPane() }
        }
        guard !agent.kind.isEmpty else {
            clearSuggestion()
            unbind()
            phase = .agentNotStarted
            return
        }
        guard agentDialect != nil else {
            await readScreens()
            unbind()
            phase = .unsupported
            return
        }
        guard let target = agent.transcriptTarget else {
            await readScreens()
            if isRefreshing { clearDisplay() }
            await waitForSession(agent)
            return
        }
        waitingSince = nil
        // 新的 session(輪替，或回收 slot 中的新聊天):來源丟掉舊對話、游標與快取(F5.1 第 4 點),畫面留著舊內容到新內容讀回來(#329)。
        if await feed.bind(to: target) {
            workflowModels = [:]
            hasReadHistory = false
            isRefreshing = true
        }
        await read(target)
        carryDraftToContinuedSession()
        await readScreens()
    }

    /// 其他來源的聊天:能不能讀只看主機給的能力與參照;不看 Agent 種類、不等 session、不談 herdr 整合。
    private func readSourceConversation(_ agent: Agent, sources: [AgentSourceStatus]) async {
        guard let target = agent.transcriptTarget else {
            // 來源能不能用看主機回報的狀態;好好的只是這段對話不能讀,已經讀過的留在畫面上。
            if sources.contains(where: { $0.id == agent.source?.id && $0.state != .available }) {
                await showSourceUnavailable(agent)
            } else if feed.boundKey == nil {
                phase = .sourceUnreadable
            }
            return
        }
        waitingSince = nil
        if await feed.bind(to: target) {
            clearSuggestions()
            workflowModels = [:]
            hasReadHistory = false
            isRefreshing = true
        }
        await read(target)
        carryDraftToContinuedSession()
    }

    /// 來源不能用:停止追蹤(恢復後下一次讀取用新參照重開、游標接著讀),畫面上是已讀到的或快取的內容。
    private func showSourceUnavailable(_ agent: Agent) async {
        feed.stopFollowing()
        if items.isEmpty { _ = await feed.showCachedWhileOffline(key: agent.conversationKey) }
        isRefreshing = false
        markSourceUnavailable()
    }

    private var isSourceUnavailable: Bool {
        if case .sourceUnavailable = banner { return true }
        return phase == .sourceUnreadable
    }

    private func markSourceUnavailable() {
        guard let name = currentAgent?.source?.name else { return }
        if items.isEmpty {
            banner = nil
            phase = .sourceUnreadable
        } else {
            banner = .sourceUnavailable(name)
            phase = .ready
        }
    }

    /// `/branch` 換了 session 而對話接得上:草稿改以新 session 存,重開聊天才找得回來(#1577)。
    private func carryDraftToContinuedSession() {
        guard feed.continuesPreviousSession, let session = boundSessionID, session != draftCarriedSession else { return }
        draftCarriedSession = session
        drafts.save(draft, chatKey: chatKey, session: session)
    }

    /// 背景 agents 窗格的讀取時機(F10、R-W05):工作中約每 6 秒讀(#204);問題開著時沿用上次;閒置時只在上次有窗格、
    /// 或工作中之後的第一次閒置時讀(一輪可能在兩次輪詢之間開始背景 agent 並結束,commit e0d34ce)。
    /// 只決定「這一輪要不要問」,問的動作併進這一輪的 `pane.screen_state`(`screenStateWants`)。
    private func agentsPaneReadDue(for agent: Agent) -> Bool {
        guard AgentCatalog.profile(forHerdrName: agent.kind).transcript?.supportsSubagents == true else { return false }
        return switch agentStatus {
        case .working: workingScreenDue
        case .blocked: false
        default: agentsPane != nil || lastPolledStatus == .working
        }
    }

    /// 套用主機這一輪判讀的背景 agents 窗格(沒問或讀失敗沿用上次;畫面上沒有、看不懂、這個 Agent 沒有都不顯示)。
    private func applyAgentsPane() async {
        defer { lastPolledStatus = agentStatus }
        guard agentsPaneRequested, let state = await screens.screenState(for: .agentsPane), let reading = state.agentsPane else { return }
        agentsPane = reading.value
        agentsPaneReadAt = clock.now()
    }

    /// 換了 session:舊清單與上一次的結果都不再適用;確認還開著就說明對話已換、不送。那句說明留到使用者收掉。
    private func dropSubagentList() {
        agentsPane = nil
        agentsPaneReadAt = nil
        backgroundReading = nil
        backgroundSession = nil
        backgroundReadEpoch += 1
        if let request = subagentStopRequest {
            subagentStop = SubagentStop(request: request, outcome: .conversationChanged)
            subagentStopRequest = nil
        } else if subagentStop?.outcome != .conversationChanged {
            subagentStop = nil
        }
    }

    /// 有 agent 但沒有 session id:等待;80 秒後變缺少。agent 在等回答時 id 要等回答後才來，計時歸零(R-I08)。
    /// 整合沒裝好時改顯示整合說明(#828),不空等、也不判成「無法辨識」。
    private func waitForSession(_ agent: Agent) async {
        let now = clock.now()
        if agentStatus == .blocked || waitingSince == nil { waitingSince = now }
        guard feed.boundKey == nil else { return }
        if await integrationBlocksSession(agent) {
            phase = .needsIntegration
            return
        }
        phase = now.timeIntervalSince(waitingSince ?? now) > 80 ? .missingSession : .waitingForSession
    }

    /// 這個 Agent 的整合還沒好:讀過主機的狀態、而且沒裝、安裝中、失敗,或剛裝好等 Agent 重開。
    /// 讀不到狀態時(#989)也算:不空等 80 秒,顯示「讀不到」的說明、再試一次與可拷貝的指令(`readFailure` 有值才算,還沒讀過不算)。
    private func integrationBlocksSession(_ agent: Agent) async -> Bool {
        guard let integration = agentIntegration else { return false }
        let id = AgentID(herdrName: agent.kind)
        guard AgentIntegrationCatalog.isInstallable(id) else { return false }
        await integration.refreshIfNeeded()
        // 沒設定好就自動送一次啟用(沒有同意畫面);失敗時卡片給原因與「再試一次」。
        await integration.enableIfNeeded(id)
        switch integration.status(for: id) {
        case .needsInstall, .installing, .installed, .failed: return true
        case .unknown: return integration.readFailure != nil
        case .fine: return false
        }
    }

    /// 聊天卡片上這個 Agent 的整合狀態(沒有接整合或沒有 Agent 時是 `nil`)。
    /// 對話來源的顯示名稱;herdr 的 Agent 是 `nil`。
    public var sourceName: String? { currentAgent?.source?.name }

    /// herdr 整合只談 herdr 的 Agent:其他來源沒有種類可言。
    private var integrationKind: String? {
        guard features.herdrPane, let agent = currentAgent, !agent.kind.isEmpty else { return nil }
        return agent.kind
    }

    public var integrationStatus: AgentIntegrationStatus? {
        guard let integration = agentIntegration, let kind = integrationKind else { return nil }
        return integration.status(for: AgentID(herdrName: kind))
    }

    /// 提問或核准只能「到終端機回答」時的整合入口狀態(#949):這個 Agent 能裝整合、而且還沒有現成的整合
    /// (需要安裝、安裝中、失敗、剛裝好要重開、讀不到狀態)時才有值;整合已是最新或不用處理時為 `nil`。
    public var integrationOfferStatus: AgentIntegrationStatus? {
        guard let integration = agentIntegration, let kind = integrationKind else { return nil }
        let id = AgentID(herdrName: kind)
        // Codex 的核准與提問走 agent_requests(共用 daemon),不需要 herdr 整合:卡片上不提供入口。
        // 聊天讀不到對話時的整合提示卡與設定頁 Agent 列另有入口,不受影響。
        guard id != .codex, AgentIntegrationCatalog.isInstallable(id) else { return nil }
        switch integration.status(for: id) {
        case .fine: return nil
        case let status: return status
        }
    }

    /// 這個 Pane 有等著你回答的請求(核准卡或提問卡,含只能到終端機回答的)。
    private var hasAwaitingRequest: Bool { agentRequests?.card(forPane: paneID)?.isAwaiting == true }

    /// 這個聊天有等著回答、但**只能到終端機回答**的請求:主機讀不懂畫面(畫面來源的提問帶 `terminal_only`)、
    /// 選項太多等。卡片顯示「到終端機回答」,Agent 整合與 Claude Code hook 的入口依這個出現。
    public var awaitsTerminalAnswer: Bool {
        guard let requests = agentRequests else { return false }
        return requests.board.cards.contains {
            $0.request.paneId == paneID && $0.isAwaiting && $0.request.question?.terminalOnly == true
        }
    }

    /// 主機服務太舊,沒有 `screen_requests`:這個 Agent 在等你,但沒有 hook 的 Pane 不會有結構化請求,app 也不讀畫面。
    /// 顯示白話提示更新主機服務(只有能力已讀到、Agent 確實卡住、沒有卡片可答時;離線時不提示)。
    public var needsHostServiceUpdateToAnswer: Bool {
        guard features.herdrPane, let requests = agentRequests, requests.needsScreenRequestsUpdate, !isOffline, agentStatus == .blocked else { return false }
        return !requests.board.cards.contains { $0.request.paneId == paneID && $0.isAwaiting }
    }

    @ObservationIgnored private let screenRequestReports = UnknownInterpretationReporter()

    /// 主機讀不懂畫面(畫面來源的提問帶 `terminal_only`)時記診斷:只記類別與 Agent 種類,同一次對話同類只記一次。
    private func noteScreenRequestInterpretations(_ agent: Agent) {
        guard let requests = agentRequests else { return }
        let mine = requests.board.cards.filter { $0.request.paneId == paneID && $0.isAwaiting }.map(\.request)
        screenRequestReports.note(requests: mine, agent: agent.kind.isEmpty ? nil : agent.kind, to: diagnosticEvents)
    }

    /// 這個聊天的 Agent 是 Claude Code。
    private var isClaudeChat: Bool {
        guard let kind = currentAgent?.kind else { return false }
        return AgentID(herdrName: kind) == .claude
    }

    /// 這個聊天的 Agent 在主機上自己安裝整合的指令(讀不到狀態時卡片給使用者拷貝,#989);沒有 Agent 或不能裝時為 `nil`。
    public var integrationManualCommand: String? {
        guard let kind = currentAgent?.kind, !kind.isEmpty else { return nil }
        let id = AgentID(herdrName: kind)
        guard AgentIntegrationCatalog.isInstallable(id) else { return nil }
        return AgentIntegrationCatalog.manualCommand(for: id)
    }

    /// 讀不到整合狀態的原因(卡片顯示用)。
    public var integrationReadFailure: AgentIntegrationModel.ReadFailure? { agentIntegration?.readFailure }

    @ObservationIgnored package var integrationPreparation: Task<Void, Never>?

    /// 背景讀一次(進行中不再啟動第二次),不擋輪詢。
    func prepareQuestionIntegrationInBackground() {
        guard integrationPreparation == nil, agentIntegration != nil else { return }
        integrationPreparation = Task { [weak self] in
            await self?.prepareQuestionIntegration()
            self?.integrationPreparation = nil
        }
    }

    /// 提問卡出現時讀一次整合狀態(讀過就不再讀);沒設定好就自動送一次啟用,卡片顯示「正在設定…」。
    public func prepareQuestionIntegration() async {
        guard features.herdrPane else { return }
        await agentIntegration?.refreshIfNeeded()
        guard let integration = agentIntegration, let kind = integrationKind else { return }
        let id = AgentID(herdrName: kind)
        guard id != .codex else { return }
        await integration.enableIfNeeded(id)
    }

    /// 讀不到狀態時卡片上的「再試一次」。
    public func retryIntegrationStatus() async {
        await agentIntegration?.refresh()
        // 讀到了就接著自動啟用(與卡片第一次出現時相同,沒有同意畫面)。
        guard let integration = agentIntegration, let kind = integrationKind else { return }
        let id = AgentID(herdrName: kind)
        guard id != .codex else { return }
        await integration.enableIfNeeded(id)
    }

    /// 卡片上的「再試一次」:再送一次啟用(主機只補沒裝好的項目),沒有同意畫面。
    public func installIntegration() async {
        guard let integration = agentIntegration, let kind = integrationKind else { return }
        await integration.enable(AgentID(herdrName: kind))
    }

    /// 停在 `.missingSession` 時,這種 Agent 的解法指令(Codex 的 `codex --no-daemon`,#400);其他情況與沒有解法的種類為 `nil`。
    public var missingSessionCommand: String? {
        guard phase == .missingSession, let kind = currentAgent?.kind else { return nil }
        return AgentCatalog.profile(forHerdrName: kind).session.launchCommand
    }

    /// 讀對話紀錄(交給來源);來源只交出目前 session 的增量(由 `apply(_:)` 套用),過期的讀取它已丟掉。
    private func read(_ target: TranscriptTarget) async {
        switch await feed.read(target) {
        case .superseded:
            return
        case .caughtUp:
            banner = nil
            transcriptUpdateRequiredMessage = nil
            hasReadHistory = true
            phase = .ready
            await loadOlderUntilFirstMessage()
        case .failed(let error):
            // 主機不認得手上的參照(連線重建):列表的快照可能還是舊的,下一輪先重讀清單拿新參照。
            if target.location == nil, error as? TranscriptReferenceFailure == .notLocated { needsFreshAgents = true }
            showReadFailure(error)
        }
        isRefreshing = false
    }

    /// 讀到的視窗沒有任何內容、但前面還有:往前讀到有內容或到頂,不靠畫面觸發。
    /// 一頁讀不到(失敗,或列表正在讀)就停,下一輪輪詢再接著讀;每輪有頁數上限。
    private func loadOlderUntilFirstMessage() async {
        for _ in 0..<Self.maximumAutoLoadPages {
            guard items.isEmpty, feed.older == .available, !Task.isCancelled else { return }
            let cursor = feed.olderCursor
            await feed.loadOlder()
            if feed.olderCursor == cursor { return }
        }
    }

    // MARK: - 離開中(返回列表的轉場)

    /// 聊天列表掛上這個聊天(#1502)。時間軸變更送給每個掛著的列表;「離開中」由每個列表自己的掛載各自持有、各自歸還。
    /// 掛載被拆掉(`detach()`)或釋放時一定歸還,所以列表換新(聊天 ⇄ 終端機切換)不會留下沒人解除的離開中,
    /// 舊列表晚到的拆除也只影響它自己。
    package func attachList() -> ChatListAttachment {
        let attachment = ChatListAttachment(model: self)
        listAttachments[ObjectIdentifier(attachment)] = WeakListAttachment(attachment)
        return attachment
    }

    /// 還有列表在離開中(增量先不套用)。
    package var isListLeaving: Bool { !leavingAttachments.isEmpty }
    /// 測試用(#1676):離開中收到、扣著沒套用的內容。
    var isHoldingUpdatesForTesting: Bool { feed.isHoldingUpdatesForTesting }

    private func notifyLists(_ update: ConversationTimeline.Update) {
        for entry in listAttachments.values { entry.attachment?.onTimelineUpdate?(update) }
    }

    fileprivate func setLeaving(_ leaving: Bool, by id: ObjectIdentifier) {
        if leaving { leavingAttachments.insert(id) } else { leavingAttachments.remove(id) }
        feed.setLeaving(!leavingAttachments.isEmpty)
    }

    fileprivate func release(_ id: ObjectIdentifier) {
        setLeaving(false, by: id)
        listAttachments[id] = nil
    }

    // MARK: - 對話紀錄來源的增量

    private func handle(_ event: TranscriptFeed.Event) {
        switch event {
        case .delta(let delta): apply(delta)
        case .suggestion(let text):
            hostSuggestion = text
            hostSuggestionRevision &+= 1
        case .readFailed(let error): showReadFailure(error)
        case .recovered: if banner == .readFailed || banner == .refreshFailed { banner = nil }
        }
    }

    /// 把來源交出的增量套到對話時間軸;metadata、進度與「往上還有沒有」跟著更新。
    private func apply(_ delta: TranscriptDelta) {
        feedRevision &+= 1
        if delta.metadata != metadata { metadata = delta.metadata }
        if delta.progress != progress { progress = delta.progress }
        if delta.older != older { older = delta.older }
        switch delta.timeline {
        case .none:
            break
        case .rebuild(let messages):
            noteUnknownInterpretations(messages)
            applyTimeline(timeline.reset(messages))
        case .append(let added, let dropped):
            noteUnknownInterpretations(added)
            let appendUpdate = timeline.append(added)
            if let dropped {
                let trimUpdate = timeline.dropOldest(messageCount: dropped)
                applyTimeline(ConversationTimeline.Update(cause: appendUpdate.cause, changes: appendUpdate.changes + trimUpdate.changes))
            } else {
                applyTimeline(appendUpdate)
            }
        case .prepend(let page):
            noteUnknownInterpretations(page)
            applyTimeline(timeline.prependOlder(page))
        case .replace(let messages):
            noteUnknownInterpretations(messages)
            applyTimeline(timeline.replaceAll(messages))
        }
    }

    private let unknownInterpretations = UnknownInterpretationReporter()

    private func noteUnknownInterpretations(_ messages: [TranscriptMessage]) {
        unknownInterpretations.note(messages, agent: agentKind, to: diagnosticEvents)
    }

    /// 讀對話紀錄失敗時的畫面狀態(找不到檔案、不只一個、壓縮了:來源已放掉檔案)。
    private func showReadFailure(_ error: any Error) {
        switch error {
        case HostServiceError.agentSourceUnavailable:
            markSourceUnavailable()
        case TranscriptReadError.absent:
            // 新 session 在第一個 prompt 前可能還沒有檔案：可用的空聊天，下次輪詢再找(R-I09)。
            if isRefreshing { clearDisplay() }
            banner = nil
            phase = .newConversation
        case TranscriptReadError.unreadable:
            banner = .unreadable
            phase = .ready
        case TranscriptReadError.ambiguous:
            // 不開任何檔、不依新舊猜;下次輪詢重新定位(使用者可能已刪掉多餘的檔)。
            if isRefreshing { clearDisplay() }
            banner = .ambiguous
            phase = .ready
        case TranscriptReadError.compressed:
            // 只有 `.zst`:不是「還沒有檔案」,也不在手機上解壓;下次輪詢重新定位(Codex 可能又寫了新的 rollout)。
            if isRefreshing { clearDisplay() }
            banner = .compressed
            phase = .ready
        case HostServiceError.hostServiceUpdateRequired(let feature, let installedVersion):
            // 主機服務太舊(沒有聊天通道):說明怎麼處理,不當一般讀取失敗而一直「重試」。
            transcriptUpdateRequiredMessage = HostErrorText.hostServiceMessage(
                .hostServiceUpdateRequired(feature, installedVersion: installedVersion))
            banner = nil
            if items.isEmpty { phase = .ready }
        case TranscriptReadError.tooLarge:
            // 檔案還在、只是太大:不清畫面上已有的內容,讀不到就說明原因(不當成一般讀取失敗而一直「重試」)。
            banner = .tooLarge
            if items.isEmpty { phase = .ready }
        default:
            // 保留畫面上的內容，下次輪詢重試;永不退回從 byte 0 追蹤。原因只記種類(橫幅不說原因，診斷靠這筆)。
            // 重試期間同一個原因只記一次(每 2 秒一輪，不洗掉診斷檔)。
            let cause = ErrorDescriptor(error)
            let alreadyShowing = banner == .readFailed || banner == .refreshFailed
            if !alreadyShowing || cause != lastReadFailure {
                diagnosticEvents?.record(.conversationRead(error: "\(cause.category).\(cause.code)"))
            }
            lastReadFailure = cause
            // 下拉重新載入後的失敗說明留著,不被下一輪輪詢換回「重試中」。
            if banner != .refreshFailed { banner = .readFailed }
            if items.isEmpty { phase = .ready }
        }
    }

    /// 畫面上有沒有「可讀訊息」(#473):使用者訊息、Agent 文字、備註、skill、subagent、workflow、shell、檔案卡都算;
    /// 只有摺起來的工具串(`.toolRun`)不算。
    private var hasReadableMessage: Bool { Self.hasReadableMessage(in: items) }

    private static func hasReadableMessage(in items: [ConversationItem]) -> Bool {
        items.contains { if case .toolRun = $0 { false } else { true } }
    }

    /// 訊息裡有沒有會變成「可讀項目」的內容(見 `TranscriptFeed.hasReadableMessage(in:)`)。
    package static func hasReadableMessage<Messages: Sequence>(in messages: Messages) -> Bool where Messages.Element == TranscriptMessage {
        TranscriptFeed.hasReadableMessage(in: messages)
    }

    /// 開啟視窗沒有訊息時最多往前補讀幾頁(#656)。
    package static let maximumEmptyWindowPages = TranscriptFeed.maximumEmptyWindowPages
    /// 畫面在內容還填不滿時自動往前讀的頁數上限(維持 25 頁;每頁受讀取限額的位元組上限約束,#656)。
    package static let maximumAutoLoadPages = 25
    /// 補讀單頁行數上限。
    package static let maximumBackfillPageLines = TranscriptFeed.maximumBackfillPageLines

    /// 讀上一頁(F5.4)。失敗靜默;session 改變後才到的頁丟棄(R-B05)。
    public func loadOlder() async {
        await feed.loadOlder()
    }

    // MARK: - 離線

    /// 讀 snapshot;失敗就立刻靜默重試一次，連續第二次失敗才往外丟(R-B11、F5.3 第 6 點、#133)。
    ///
    /// 第一次失敗多半是連線剛被丟棄(keepalive 逾時、網路切換、喚醒探測):重試在新連線上撥號，使用者不會看到「連線中斷」。
    /// snapshot 是唯讀請求，重送不違反「連線層失敗不重送」(行為規格 §7.3 針對的是寫入)。
    private func snapshotRetryingOnce() async throws -> HostSnapshot {
        do {
            return try await client.snapshot()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return try await client.snapshot()
        }
    }

    /// 連不上主機：畫面空著時，唯讀顯示同一 session 的快取(只在快取屬於列表看到的 session 時,R-B16)。
    private func showOffline() async {
        isOffline = true
        isRefreshing = false
        // 斷線前的狀態已過時：不能留著 working 讓停止鈕可按(#220)。
        agentStatus = nil
        // 看不到主機畫面，建議可能已過時;恢復連線後重讀(#123)。
        clearSuggestion()
        banner = .offline
        updateWorkingSince()
        offlineUpdatedAt = await feed.showCachedWhileOffline(display: items.isEmpty)?.updatedAt
        if phase == .loading { phase = .ready }
        applyOpen(.cacheLoaded(hasContent: !items.isEmpty))
        applyOpen(.hostFailed)
    }

    // MARK: - 在場回報

    /// 每 30 秒回報一次「手機正在看」(F5.13,ttl 45 秒),直到所在的 task 被取消。純裝飾，失敗不影響任何事。
    /// 只回報 herdr 的 Pane;還不知道是哪一種聊天時(例如從推播冷啟動)先等,不送出。
    public func reportPresence(sleep: @escaping Sleep) async {
        while !Task.isCancelled {
            guard isOriginKnown else {
                do { try await sleep(.seconds(2)) } catch { return }
                continue
            }
            let nowMillis = UInt64(max(0, clock.now().timeIntervalSince1970 * 1000))
            guard features.herdrPane else { return }
            // herdr 忽略不大於上次的 seq(即使過了 TTL):以時鐘起算並保持單調(R-H22)。
            let seq = presenceSequence.next(nowMilliseconds: nowMillis)
            // 目前模型與控制項同一個來源(主機的 `agent.controls`),不另讀對話紀錄 metadata。
            try? await client.reportPresence(paneID: paneID, model: controls.modelName, seq: seq)
            do {
                try await sleep(.seconds(30))
            } catch {
                return
            }
        }
    }

    // MARK: - 送出

    /// 可送 = 不是唯讀裝置、修剪後非空或有圖片、沒有送出進行中、目標可用(載入完、有 agent、連得上)(F6.1)。
    public var canSend: Bool {
        guard !isReadOnly else { return false }
        let hasText = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // 離線時排進離線佇列(#301):只排文字(圖片要上傳到主機)、不排自訂回答。
        if canQueueOffline { return !isSending && hasText && attachments.isEmpty }
        guard hasTarget else { return false }
        return !isSending && loadingFileName == nil && (hasText || !attachments.isEmpty)
    }

    /// Shell 模式(F6.4):Claude 聊天的草稿以 `!` 開頭，輸入列上方提示會在 agent 的 shell 執行。
    public var isShellMode: Bool {
        guard features.shellMode, let kind = currentAgent?.kind else { return false }
        return PromptDelivery.isShellCommand(draft, kind: kind)
    }

    /// 停止只在 working 時;**永不對 blocked 的 agent**(中斷可能把問題關掉,F6.7)。
    public var canStop: Bool { showsComposerStop && !isStoppingSubagent }

    /// 輸入框的停止鈕在不在:停某一個的期間仍在原位(停用),不換成送出。
    private var showsComposerStop: Bool { features.stop && agentStatus == .working && !isStopping && !isOffline }

    public var composerActionMode: ComposerActionMode {
        ComposerActionMode(canSend: canSend, canStop: showsComposerStop, isSending: isSending)
    }

    /// 停止列與強制結束確認裡的 agent 名稱(#220)。
    public var agentName: String {
        currentAgent.flatMap { AgentID.displayName(forHerdrName: $0.kind) } ?? String(localized: "Agent")
    }

    /// 輸入卡片最上面的停止列(#220):工作中或有停止進度、結果時;唯讀、離線時沒有。
    public var showsStopBar: Bool {
        features.stop && !isOffline && (agentStatus == .working || stopPhase != nil)
    }

    /// 輪詢讀到狀態後：agent 不在工作就收起失敗結果;「無法確認」此時已確認，仍在工作就換成仍在工作。
    /// 「已停止」遇到又在工作立刻換回停止鈕;「需要你」留到 agent 不再需要你。
    private func settleStopResult() {
        // 確認還開著時 Agent 已經不在工作、唯讀或離線:沒有東西可停了。
        if backgroundStopRequest != nil, agentStatus != .working || isReadOnly || isOffline { backgroundStopRequest = nil }
        switch stopPhase {
        case .stillWorking?, .failed?, .unconfirmed?, .forceQuitFailed?, .backgroundStillRunning?, .unreadable?, .requested?, .refused?:
            if agentStatus != .working {
                stopPhase = nil
            } else if stopPhase == .unconfirmed, features.herdrPane {
                stopPhase = .stillWorking
            }
        case .stopped?:
            if agentStatus == .working { setStopPhase(nil) }
        case .needsAnswer?:
            if agentStatus != .blocked { stopPhase = nil }
        // 「還有東西在跑」留著給使用者看;停完之後又看到它工作、再看到它結束,說明就過時了。
        case .stoppedWithRemaining?, .nothingRunning?:
            if agentStatus == .working {
                sawWorkingAfterStop = true
            } else if sawWorkingAfterStop {
                setStopPhase(nil)
            }
        case .stopping?, nil:
            break
        }
    }

    @ObservationIgnored private var sawWorkingAfterStop = false
    @ObservationIgnored private var draftCarriedSession: String?

    /// 換停止列的狀態;換掉「已停止」時一併取消它的自動收起。
    private func setStopPhase(_ phase: StopPhase?) {
        stoppedCollapseTask?.cancel()
        stoppedCollapseTask = nil
        stopPhase = phase
        sawWorkingAfterStop = false
        guard phase == .stopped || phase == .nothingRunning(shells: 0) else { return }
        let duration = Self.stoppedResultDuration
        stoppedCollapseTask = Task { [weak self, sleep] in
            do { try await sleep(duration) } catch { return }
            guard let self, !Task.isCancelled, self.stopPhase == phase else { return }
            self.stopPhase = nil
        }
    }

    /// 送出新訊息:上一次停止的「還在跑」說明不再適用。
    private func clearRemainingStopResult() {
        switch stopPhase {
        case .stoppedWithRemaining?, .nothingRunning?: setStopPhase(nil)
        default: break
        }
    }

    /// 關閉停止列的失敗結果。
    public func dismissStopResult() {
        if stopPhase != .stopping { setStopPhase(nil) }
    }

    /// 強制結束同停止，只對 working 的 agent;唯讀、離線時不可用(#220)。
    public var canForceQuit: Bool { features.forceQuit && agentStatus == .working && !isOffline && !isStoppingSubagent }

    /// 離線，但知道對象(上次讀到的 Agent),送出會排進離線佇列。
    public var canQueueOffline: Bool {
        isOffline && offlineQueue != nil && currentAgent != nil && phase != .agentGone
    }

    private var hasTarget: Bool {
        phase != .loading && phase != .agentGone && !isOffline && currentAgent != nil
    }

    /// 送出輸入框的文字(F6.5)。
    ///
    /// 先經過送出管線(`SendPipeline`,#299):步驟擋下時不碰主機，依步驟決定草稿放回或維持清空。
    /// 輸入框樂觀清空、立刻顯示回音;送出當下重讀**新鮮的** snapshot 重新確認目標 pane(2 秒前的 pane 可能已被回收,R-P06)。
    /// 什麼都沒送出(agent 不在、session 換了、在等回答、herdr 拒絕)→ 拿掉回音、草稿放回;
    /// 送了但不確定(沒有反應、無法確認)→ 回音標示失敗，可重試，**不自動重送**(§7.3)。
    public func send() async {
        guard canSend else { return }
        // 行動網路上要傳大影片:先提醒會用掉多少流量,使用者確認才送(#474)。
        if composerAttachments.requestCellularConfirmation() { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // 核准等待中:文字當拒絕理由,不經送出管線(拒絕送出也不排隊;機密偵測在 `AgentRequestsModel.answer`)(#976)。
        if let card = denyReasonCard, !text.isEmpty {
            await sendAsDenyReason(text, to: card.id)
            return
        }
        // 結果不明的拒絕理由:要先明確改成一般訊息。
        if holdsUnconfirmedDenyReason {
            notice = unconfirmedDenyNotice
            return
        }
        // `/model`、`/effort`(沒帶參數):Claude Code 且主機有 `agent.controls` 時不送到終端機、不讀畫面,
        // 改開與「⋯ → 模型」相同的控制項 sheet,切換由主機執行(#1413、ADR-0037)。其他 Agent 或主機沒有能力時照一般指令送出。
        if opensControlsSheet(for: text) {
            draft = ""
            showsModelSheet = true
            return
        }
        draft = ""
        clearRemainingStopResult()
        await submit(text)
    }

    /// 這段文字是不是要開控制項 sheet 的指令:恰好是 `/model` 或 `/effort`、Claude Code 聊天、主機沒有被判定缺 `agent.controls`。
    private func opensControlsSheet(for text: String) -> Bool {
        guard text == "/model" || text == "/effort", features.modelAndPermission, isClaudeChat, !controlsNeedHostUpdate,
              // 其他來源要主機真的回過控制狀態才開(能力有才開)。
              controlSource == .herdrPane || reportedControls != nil else { return false }
        return true
    }

    /// 把輸入列的文字當核准的拒絕理由送出(#976、#1063)。與一般送出一樣先清掉送出的那段文字,
    /// 送出期間新打的字因此不會被吃掉;沒送出(機密、連線問題、請求已結束、過長)或主機說理由沒送到 Agent 時,
    /// 理由原文放回輸入框(接在新打的字前面)並說明原因,不提供「仍要送出」。
    private func sendAsDenyReason(_ text: String, to requestID: String) async {
        guard let requests = agentRequests else { return }
        isSending = true
        defer { isSending = false }
        notice = nil
        draft = ""
        let outcome: AgentRequestsModel.AnswerOutcome = await requests.answer(.denyWithReason(text), forPane: paneID, requestID: requestID)
        // 拒絕送出了(理由沒送到也算):那一輪之前的建議不再適用。
        if outcome == .sent || outcome == .sentReasonNotDelivered { clearSuggestions() }
        if outcome == .sent { return }
        putBackInDraft(text)
        switch outcome {
        // 拒絕永遠不在收起的範圍,`approvalWithheld` 走不到這裡。
        // 卡片剛換上來:什麼都沒送,文字已放回輸入框,不另外提示,再按一次就好。
        case .sent, .approvalWithheld, .tooSoon:
            break
        case .sentReasonNotDelivered:
            // 拒絕已送出、核准已結束,輸入列回到一般送出;理由放回讓使用者能當一般訊息再送。
            notice = .denyReasonNotDelivered
        case .secretDetected:
            notice = .denyReasonHasSecret
        case .terminalOnly:
            notice = .denyReasonTerminalOnly
        case .screenChanged:
            notice = .denyReasonScreenChanged
        case .reasonTooLong:
            notice = .denyReasonTooLong
        case .blocked(let availability):
            notice = Self.denyReasonNotice(for: availability)
        case .failed:
            // 送出失敗時 model 會記下原因:改成唯讀或離線就照那個說明(重試沒用),其餘才是「再試一次」。
            if requests.isReadOnly {
                notice = .readOnlyDevice
            } else if !requests.isOnline {
                notice = .offline
            } else {
                notice = .denyReasonNotSent
            }
        case .unconfirmed:
            drafts.setHeld(true, chatKey: chatKey)
            notice = unconfirmedDenyNotice
        case .ended, .timedOut, .answeredElsewhere:
            notice = .denyReasonEnded
        case .requestChanged:
            notice = .denyReasonRequestChanged
        case .rejected(let message):
            notice = .denyReasonRejected(message)
        }
    }

    private var unconfirmedDenyNotice: SendNotice {
        sourceName.map(SendNotice.denyReasonUnconfirmedAtSource) ?? .denyReasonUnconfirmed
    }

    private static func denyReasonNotice(for availability: AgentRequestAvailability) -> SendNotice {
        switch availability {
        case .readOnly: .readOnlyDevice
        case .offline: .offline
        case .canAnswer, .unsupported: .denyReasonNotSent
        }
    }

    /// 變更頁組好的評論訊息送給 Agent(#310):與輸入列同一條送出管線;輸入框裡打到一半的字留著，
    /// 擋下而要放回時評論接在草稿前面。
    /// - Returns: 收下時是送出中的工作(送不到時文字放回輸入框或標成傳送失敗);現在不能送出是 `nil`,什麼都沒動。
    @discardableResult
    public func sendReview(_ text: String, sessionID: String?) -> Task<Void, Never>? {
        // 評論屬於寫它時的對話,換了就不收。
        guard canSendReview, sessionID == reviewSessionID else { return nil }
        // 立刻擋住第二次送出,不等工作排到。
        isSending = true
        return Task { await submit(text, source: .review, pinnedSession: sessionID) }
    }

    /// 送出一段文字：送出管線 → 主機。呼叫端已清空(或不動)輸入框。
    private func submit(_ text: String, source: SendSource = .submit, pinnedSession: String? = nil) async {
        isSending = true
        updateWorkingSince()
        defer {
            isSending = false
            updateWorkingSince()
        }
        notice = nil
        // 沿用的識別碼要等管線通過(或離線佇列接手)才算用掉:被擋下而放回草稿時留著,再送仍是同一則。
        let carried = carriedSends.first { $0.text == text && (pinnedSession == nil || $0.session == pinnedSession) }
        if carried == nil { carriedSends.removeAll() }
        let outgoing: OutgoingPrompt
        if let carried {
            outgoing = OutgoingPrompt(
                text: text, paneID: paneID, expectedSession: carried.session, createdAt: clock.now(),
                workspaceID: currentAgent?.workspaceID, idempotencyKey: carried.key)
        } else {
            outgoing = OutgoingPrompt(
                text: text, paneID: paneID, expectedSession: pinnedSession ?? boundSessionID ?? knownSessionID, createdAt: clock.now(),
                workspaceID: currentAgent?.workspaceID)
        }
        // 連線狀態在步驟輪到時才讀。
        switch await sendPipeline.prepare(outgoing, isHostReachable: { [weak self] in !(self?.isOffline ?? false) }) {
        case .proceed(let prepared):
            if let carried { carriedSends.removeAll { $0.key == carried.key } }
            await deliver(prepared, source: source)
        case .halt(let halt):
            // 離線佇列接手時(不放回草稿),佇列保存的 OutgoingPrompt 已帶這個識別碼,在這裡用掉。
            if !halt.restoresDraft, let carried { carriedSends.removeAll { $0.key == carried.key } }
            // 放回的是使用者打的原文(不是步驟改過的);步驟等待期間(機密偵測)又打了字時，原文放在前面、不蓋掉新打的。
            if halt.restoresDraft { putBackInDraft(text) }
        }
    }

    /// 管線通過後交給主機：回音、上傳圖片、重新確認目標、送出。
    private func deliver(_ outgoing: OutgoingPrompt, source: SendSource) async {
        let text = outgoing.text
        // 送出後舊建議已不適用;下次完成時重讀(herdr 可能來不及回報工作中,#123)。
        let heldSuggestion = hostSuggestion
        clearSuggestions()
        let suggestionRevision = hostSuggestionRevision
        let sentImages = attachments
        let echo = PromptEcho(
            id: UUID().uuidString, text: text, date: clock.now(), knownUserIDs: userMessageIDs,
            imageCount: sentImages.filter { $0.kind == .image }.count,
            imageFiles: sentImages.filter { $0.kind == .image }.map(\.fileName.value),
            idempotencyKey: outgoing.idempotencyKey, expectedSession: outgoing.expectedSession
        )
        echoes.append(echo)
        rebuildEntries()
        // 同一個對話依序送出:前一則(重試、離線佇列補送)還沒結束就先等,回音顯示「傳送中」。
        let nothingSent = await sendLane.run(pane: paneID, attempt: SendAttempt(source: source, idempotencyKey: outgoing.idempotencyKey, text: text)) { await self.uploadAndSend(outgoing, echo: echo, attachments: sentImages) }
        // 什麼都沒送到:主機不會重送沒改的建議,自己放回去;期間主機推了新的(或又清過)就以新的為準。
        if nothingSent, suggestionRevision == hostSuggestionRevision { hostSuggestion = heldSuggestion }
    }

    /// 回傳 `true` 表示主機什麼都沒收到,而且對象還是原來那段對話。
    private func uploadAndSend(_ outgoing: OutgoingPrompt, echo: PromptEcho, attachments sentImages: [ComposerAttachment]) async -> Bool {
        let text = outgoing.text
        // 圖片先逐張上傳;任何一張失敗 → 整則不送，草稿與圖片保留(F6.5、F7)。
        let paths: [String]
        do {
            paths = try await composerAttachments.upload()
        } catch is CancellationError {
            // 使用者取消上傳:什麼都沒送出,草稿與附件留著,不提示。
            removeEcho(echo.id)
            putBackInDraft(text)
            return true
        } catch {
            removeEcho(echo.id)
            putBackInDraft(text)
            notice = ComposerAttachments.notice(forUploadError: error)
            return true
        }
        if let index = echoes.firstIndex(where: { $0.id == echo.id }) {
            echoes[index].imagePaths = paths
            echoes[index].filePaths = zip(sentImages, paths).filter { $0.0.kind == .file }.map(\.1)
            rebuildEntries()
        }
        let prompt = UploadedImages.prompt(text: text, paths: paths)
        let target = destination(expectedSession: outgoing.expectedSession, idempotencyKey: outgoing.idempotencyKey)
        let result = await send(prompt, to: target, echoID: echo.id)
        apply(result, toEcho: echo.id, text: text, isRetry: false)
        // 附件收尾由附件 module 依安全送出的結果決定(沒送出就留著,已上傳的不重傳)。
        composerAttachments.settle(sent: sentImages, after: result)
        switch result {
        case .notSent(.agentGone), .notSent(.conversationChanged): return false
        default: return result.sentNothing
        }
    }

    /// 重試失敗的回音：送同樣的文字。同一則同時最多一個重試在途(連點曾送兩次,#100)。
    public func retry(echoID: String) async {
        guard let index = echoes.firstIndex(where: { $0.id == echoID }), case .failed(let failure) = echoes[index].state else { return }
        let text = echoes[index].text
        // 重試送同樣文字與已上傳的路徑，不重傳(F6.5)。
        let prompt = UploadedImages.prompt(text: text, paths: echoes[index].imagePaths)
        // 主機沒回覆(連線中斷)才沿用識別碼:主機認得就回第一次的結果,Agent 不會收到兩次。
        // 其他失敗主機已經記下結果(含錯誤),沿用只會拿回同一個結果,要換新的。
        let keepsKey = if case .unconfirmed(let reason) = failure { reason.hostDidNotReply } else { false }
        if !keepsKey || echoes[index].idempotencyKey == nil {
            echoes[index].idempotencyKey = PromptSubmission.makeKey()
            echoes[index].expectedSession = boundSessionID ?? knownSessionID
        }
        let target = destination(expectedSession: echoes[index].expectedSession, idempotencyKey: echoes[index].idempotencyKey)
        echoes[index].state = .sending
        rebuildEntries()
        notice = nil
        let result = await sendLane.run(pane: paneID, attempt: SendAttempt(source: .retry, idempotencyKey: echoes[index].idempotencyKey, text: text)) { await self.send(prompt, to: target, echoID: echoID) }
        apply(result, toEcho: echoID, text: text, isRetry: true, previousFailure: failure)
    }

    /// 重試被「對話已變更」擋下後,使用者明確點「改送到目前的對話」:同一段文字以新識別碼、目前的 session 送出。
    /// 不會自動發生——舊訊息進哪個對話由使用者決定。
    public func redirectToCurrentConversation(echoID: String) async {
        guard let index = echoes.firstIndex(where: { $0.id == echoID }), case .failed(let failure) = echoes[index].state,
            echoes[index].offersRedirect
        else { return }
        let text = echoes[index].text
        let prompt = UploadedImages.prompt(text: text, paths: echoes[index].imagePaths)
        // 換成目前的對話:新識別碼(主機沒有為這個對話記過它)與目前的 session。
        echoes[index].idempotencyKey = PromptSubmission.makeKey()
        // 以最新讀到的 Agent 的 session 為準(送出前主機比對的就是它);還沒讀到才退回綁定的。
        echoes[index].expectedSession = currentAgent?.sessionID ?? boundSessionID ?? knownSessionID
        echoes[index].offersRedirect = false
        let target = destination(expectedSession: echoes[index].expectedSession, idempotencyKey: echoes[index].idempotencyKey)
        echoes[index].state = .sending
        rebuildEntries()
        notice = nil
        let result = await sendLane.run(pane: paneID, attempt: SendAttempt(source: .redirect, idempotencyKey: echoes[index].idempotencyKey, text: text)) { await self.send(prompt, to: target, echoID: echoID) }
        apply(result, toEcho: echoID, text: text, isRetry: true, previousFailure: failure)
    }

    /// 送出;主機收下(`request.accepted`)時回音先改成「已送達」,不等 Agent 的反應。
    private func send(_ prompt: String, to target: SafeSend.Destination, echoID: String) async -> SafeSend.Result {
        // 斷線後自動重送期間(最久約 30 秒)顯示「重新傳送中」,讓使用者知道不是卡住(#1064)。
        let result = await safeSend.send(
            prompt, to: target,
            onAccepted: { [weak self] in
                Task { @MainActor in self?.markAccepted(echoID: echoID) }
            },
            onResend: { [weak self] in
                Task { @MainActor in self?.notice = .resending }
            })
        if notice == .resending { notice = nil }
        return result
    }

    private func markAccepted(echoID: String) {
        // 只動傳送中的:結果已經回來(失敗)就不蓋掉。
        guard echoes.first(where: { $0.id == echoID })?.state == .sending else { return }
        setEcho(echoID, state: .sent)
    }

    /// `agent.background` 的讀取;`nil` = 還沒讀、清單沒開,或主機沒有這項能力(照畫面清單,只能停止全部)。
    public private(set) var backgroundReading: BackgroundAgentsReading?
    /// 主機能只停一個時的清單:整份以主機給的為準,不與畫面清單用名稱對起來。
    public var stoppableAgents: [BackgroundAgentList.Agent]? {
        guard case .loaded(let list)? = backgroundReading, list.canStopOne else { return nil }
        return list.agents
    }
    /// 沒有畫面清單的 Agent(Codex、Antigravity):主機有能力就給入口,打開才問,不增加固定輪詢。
    public var offersBackgroundAgentList: Bool {
        guard features.herdrPane, hostStopsOneAgent,
            let dialect = AgentCatalog.profile(forHerdrName: agentKind ?? "").transcript
        else { return false }
        return dialect.listsBackgroundAgents && !dialect.supportsSubagents
    }
    private var hostStopsOneAgent = false
    /// 清單開著:換 session 與停止之後重讀。
    @ObservationIgnored private var showsBackgroundList = false
    /// 每次開始讀或丟掉清單就加一:較舊的回應回來時丟掉。
    @ObservationIgnored private var backgroundReadEpoch = 0
    /// 取得目前清單時的 session;停某一個時送的就是它。
    @ObservationIgnored private var backgroundSession: String?

    public func openBackgroundAgents() async {
        showsBackgroundList = true
        await readBackgroundAgents()
    }

    public func closeBackgroundAgents() {
        showsBackgroundList = false
        backgroundReadEpoch += 1
        if backgroundReading == .loading { backgroundReading = nil }
    }

    private func readBackgroundAgents() async {
        guard features.herdrPane, currentAgent != nil else { return }
        backgroundReadEpoch += 1
        let epoch = backgroundReadEpoch
        let advertises = await client.hostAdvertises(.agentStopOne)
        guard epoch == backgroundReadEpoch else { return }
        guard advertises != false else {
            backgroundReading = nil
            return
        }
        if backgroundReading == nil || backgroundReading == .unreadable { backgroundReading = .loading }
        let session = currentAgent?.sessionID
        let reading: BackgroundAgentsReading?
        do {
            reading = .loaded(try await client.backgroundAgents(paneID: paneID))
        } catch HostServiceError.hostServiceUpdateRequired, HostServiceError.unsupported {
            reading = nil
        } catch {
            reading = .unreadable
        }
        guard epoch == backgroundReadEpoch else { return }
        backgroundReading = reading
        backgroundSession = session
    }
    public private(set) var subagentStopRequest: SubagentStopRequest?
    public private(set) var subagentStop: SubagentStop?
    /// 停某一個的請求還在路上(到主機回覆或逾時);期間停止全部與強制結束都不能送。
    public private(set) var isStoppingSubagent = false
    /// 清單看得到、但現在不能停的原因。
    public var subagentStopLock: SubagentStopLock? {
        if isReadOnly { return .readOnly }
        if isOffline { return .offline }
        if isStopping { return .stoppingAll }
        // 「需要你」的 agent 永不中斷(F6.7)。
        return agentStatus == .blocked ? .needsAnswer : nil
    }

    /// 現在可以停某一個:沒有停止原因,也沒有另一個停止在路上。
    public var canStopSubagent: Bool {
        features.stop && features.herdrPane && subagentStopLock == nil && !isStoppingSubagent
    }

    public func requestSubagentStop(_ agent: BackgroundAgentList.Agent) {
        guard canStopSubagent, let agentID = agent.agentID, stoppableAgents?.contains(agent) == true else { return }
        subagentStopRequest = SubagentStopRequest(agentID: agentID, name: agent.name, session: backgroundSession)
    }

    public func cancelSubagentStop() { subagentStopRequest = nil }

    /// 確認停這一個:先同步取走確認再開 Task(#1002)。確認期間清單裡沒有它了就不送,不改停別的。
    @discardableResult
    public func acceptSubagentStop() -> Task<Void, Never>? {
        guard let request = subagentStopRequest else { return nil }
        subagentStopRequest = nil
        guard canStopSubagent else { return nil }
        guard let agents = stoppableAgents else {
            subagentStop = SubagentStop(request: request, outcome: .listUnavailable)
            return nil
        }
        guard agents.contains(where: { $0.agentID == request.agentID }) else {
            subagentStop = SubagentStop(request: request, outcome: .alreadyEnded)
            return nil
        }
        subagentStop = SubagentStop(request: request, outcome: nil)
        isStoppingSubagent = true
        return Task { await performSubagentStop(request) }
    }

    /// 收掉結果;停止中不收。
    public func dismissSubagentStop() {
        if subagentStop?.outcome != nil { subagentStop = nil }
    }

    private func performSubagentStop(_ request: SubagentStopRequest) async {
        let delivery = delivery, paneID = paneID
        let result = await withinStopTimeout(Self.subagentStopTimeout) {
            await delivery.stopSubagent(paneID: paneID, agentID: request.agentID, session: request.session)
        } ?? .init(outcome: .unconfirmed)
        isStoppingSubagent = false
        // 途中換了對話就不寫。
        guard subagentStop == SubagentStop(request: request, outcome: nil) else { return }
        subagentStop?.outcome = result.outcome
        subagentStop?.leftCommands = result.leftCommands
        subagentStop?.isLeftOnAgent = result.isLeftOnAgent
        if showsBackgroundList { await readBackgroundAgents() }
    }

    /// 只剩背景子代理在跑,等使用者確認要不要停(畫面是確認對話框,#1577)。
    public private(set) var backgroundStopRequest: BackgroundStopRequest?

    /// 停止(F6.7、#1577):支援 `agent_stop` 的主機自己判斷並停止,舊主機由 app 送一個 Esc;結果顯示在停止列(#220)。
    public func stop() async {
        guard canStop else { return }
        await performStop(.turn)
    }

    /// 背景子代理停得了:主回合可能已經閒置,所以不看 `agentStatus`。
    private var canStopBackground: Bool { features.stop && !isStopping && !isStoppingSubagent && !isOffline }

    /// 「已停止,但背景子代理還在跑」之後,使用者要連它們一起停:先問。
    public func requestBackgroundStop() {
        guard canStopBackground, case .stoppedWithRemaining(let agents, let shells)? = stopPhase, agents > 0 else { return }
        backgroundStopRequest = BackgroundStopRequest(agents: agents, shells: shells)
    }

    public func cancelBackgroundStop() { backgroundStopRequest = nil }

    /// 確認停背景子代理:先同步取走確認再開 Task(對話框在按鈕動作之後就把確認收掉,#1002)。
    @discardableResult
    public func acceptBackgroundStop() -> Task<Void, Never>? {
        guard backgroundStopRequest != nil, canStopBackground else { return nil }
        backgroundStopRequest = nil
        setStopPhase(.stopping)
        return Task { await performStop(.background) }
    }

    /// 背景子代理沒停成,再試一次(使用者已經確認過要停)。
    public func retryBackgroundStop() async {
        guard canStopBackground, case .backgroundStillRunning? = stopPhase else { return }
        await performStop(.background)
    }

    private func performStop(_ target: AgentStopTarget) async {
        setStopPhase(.stopping)
        backgroundStopRequest = nil
        notice = nil
        switch await stopWithinTimeout(target) {
        case .stopped(let status)?:
            // 停主回合:不等下一次輪詢,工作中的介面立刻收起。停背景子代理回 stopped 只代表子代理停了,
            // 主對話可能又開始了,狀態只照主機與 herdr 回報(#1577)。
            if target == .turn {
                agentStatus = status
                updateWorkingSince()
            }
            setStopPhase(.stopped)
        case .stoppedWithRemaining(let agents, let shells)?:
            setStopPhase(.stoppedWithRemaining(agents: agents, shells: shells))
        case .backgroundOnly(let agents, let shells)?:
            setStopPhase(nil)
            backgroundStopRequest = BackgroundStopRequest(agents: agents, shells: shells)
        case .nothingRunning(let shells)?: setStopPhase(.nothingRunning(shells: shells))
        case .backgroundStillRunning(let agents)?: setStopPhase(.backgroundStillRunning(agents: agents))
        case .unreadable?: setStopPhase(.unreadable)
        case .requested?: setStopPhase(.requested)
        case .refused?: setStopPhase(.refused)
        case .conversationChanged?:
            setStopPhase(nil)
            notice = .superseded
        case .unconfirmed?: setStopPhase(.unconfirmed)
        case .stillWorking?: setStopPhase(.stillWorking)
        case .failed?: setStopPhase(.failed)
        case .needsAnswer?: setStopPhase(.needsAnswer)
        case nil:
            // 主機停(`agent_stop`)逾時:不知道主機做到哪;舊方式逾時就是還在工作。
            let asksHost = features.herdrPane ? await client.hostAdvertises(.agentStop) == true : true
            setStopPhase(asksHost ? .unconfirmed : .stillWorking)
        }
        if target == .background, showsBackgroundList { await readBackgroundAgents() }
    }

    /// 停止中超過 `stopTimeout` 回 `nil`(當成仍在工作，不讓轉圈停在原地)。
    private func stopWithinTimeout(_ target: AgentStopTarget) async -> StopOutcome? {
        let delivery = delivery, paneID = paneID, session = boundSessionID ?? knownSessionID, herdr = features.herdrPane
        return await withinStopTimeout(Self.stopTimeout) {
            await delivery.stop(paneID: paneID, target: target, session: session, allowsKeyFallback: herdr)
        }
    }

    /// 停止類請求共用的期限:超過回 `nil`。
    private func withinStopTimeout<Value: Sendable>(_ timeout: Duration, _ request: @escaping @Sendable () async -> Value) async -> Value? {
        let sleep = sleep
        return await withTaskGroup(of: Value?.self) { group in
            group.addTask { await request() }
            group.addTask {
                try? await sleep(timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// 強制結束(ctrl+c,F6.7)。呼叫端先請使用者確認;只對 working 的 agent。
    public func forceQuit() async {
        guard canForceQuit else { return }
        switch await delivery.forceQuit(paneID: paneID) {
        case .sent, .notWorking: setStopPhase(nil)
        case .needsAnswer: setStopPhase(.needsAnswer)
        case .failed: setStopPhase(.forceQuitFailed)
        }
    }

    public func dismissNotice() { notice = nil }

    // MARK: - 送出(內部)

    /// 送出目標:app 目前看到的 session 與輪詢得到的 Agent(讀不到新鮮快照時退回用)。
    private func destination(expectedSession: String?, idempotencyKey: String? = nil) -> SafeSend.Destination {
        SafeSend.Destination(paneID: paneID, expectedSession: expectedSession, fallback: currentAgent, idempotencyKey: idempotencyKey)
    }

    /// 什麼都沒送出的原因對應的畫面提示。
    private static func notice(for reason: SafeSend.NotSent) -> SendNotice? {
        switch reason {
        case .agentGone: .agentGone
        case .conversationChanged: .superseded
        case .needsAnswer: .needsAnswer
        case .rejected(let message): .rejected(message)
        case .sourceUnavailable: .sourceUnavailable
        case .actionRefused: .actionRefused
        case .readOnlyDevice: .readOnlyDevice
        }
    }

    /// 依送出結果更新回音、提示與唯讀狀態。附件與草稿由 `SafeSend.Result.sentNothing` 決定,不看提示。
    /// `previousFailure`:重試時什麼都沒送出,回音維持原本的失敗原因。
    private func apply(_ result: SafeSend.Result, toEcho id: String, text: String, isRetry: Bool, previousFailure: EchoFailure? = nil) {
        switch result {
        case .delivered:
            setEcho(id, state: .sent)
            onPromptDelivered?()
        case .submittedCommand:
            setEcho(id, state: .sent)
        case .noResponse:
            setEcho(id, state: .failed(.noResponse))
            notice = .noResponse
        case .unconfirmed(let reason):
            setEcho(id, state: .failed(.unconfirmed(reason)))
            notice = .unconfirmed(reason)
        case .notSent(let reason):
            // 群組聊天沒有 Pane 可言:主機說對話已變更,指的是群組變更了。
            let isGroupRefusal = features.postsToGroup && (reason == .actionRefused || reason == .conversationChanged)
            notice = isGroupRefusal ? .groupRefused : Self.notice(for: reason)
            if reason == .readOnlyDevice { readOnlyState.observe(.sendRejected) }
            if isRetry {
                // 主機回覆的拒絕會記在這個識別碼上,下次重試換新的。
                switch reason {
                case .needsAnswer, .rejected, .sourceUnavailable, .actionRefused, .readOnlyDevice:
                    if let index = echoes.firstIndex(where: { $0.id == id }) { echoes[index].idempotencyKey = nil }
                case .agentGone: break
                case .conversationChanged:
                    // 識別碼與失敗狀態保留;提供使用者一鍵「改送到目前的對話」(不自動)。
                    if let index = echoes.firstIndex(where: { $0.id == id }) { echoes[index].offersRedirect = true }
                }
                setEcho(id, state: .failed(previousFailure ?? .noResponse))
            } else {
                removeEcho(id)
                putBackInDraft(text)
            }
        }
    }

    /// 沒送出的文字放回輸入框:接在目前的草稿前面,使用者這段時間打的字不蓋掉(放回輸入框的一律走這裡)。
    private func putBackInDraft(_ text: String) {
        draft = draft.isEmpty ? text : text + "\n" + draft
    }

    private func setEcho(_ id: String, state: PromptEcho.State) {
        guard let index = echoes.firstIndex(where: { $0.id == id }) else { return }
        echoes[index].state = state
        rebuildEntries()
    }

    private func removeEcho(_ id: String) {
        echoes.removeAll { $0.id == id }
        rebuildEntries()
    }

    private var userMessageIDs: Set<String> {
        Set(items.compactMap { item -> String? in
            switch item {
            case .user(let bubble): bubble.id
            case .shell(let run): run.id
            default: nil
            }
        })
    }

    /// 回音有變(送出、改狀態、移除)時同步給時間軸,由它確認回音並算出列。
    private func rebuildEntries() {
        let update = timeline.setEchoes(echoes)
        refreshEntries()
        if !update.changes.isEmpty { notifyLists(update) }
    }

    /// 取回時間軸確認後的回音與列;確認了任何一則就清掉送出警告(R-P11:輪詢成功本身不清)。
    private func refreshEntries() {
        if timeline.pendingEchoes.count < echoes.count {
            echoes = timeline.pendingEchoes
            notice = nil
        }
        if rows != timeline.rows { rows = timeline.rows }
        let merged = timeline.rows.map(\.entry)
        if !merged.map(\.id).elementsEqual(entries.map(\.id)) { entriesRevision &+= 1 }
        entries = merged
        updateAwaySummary()
        noteUnknownPermission()
    }

    private func noteUnknownPermission() {
        if let permission = approvalCard?.request.permission {
            unknownInterpretations.note(permission, agent: agentKind, to: diagnosticEvents)
        }
    }

    // MARK: - Slash 點選與面板(#45)

    /// 點選 slash 指令：一律只填入 `/名稱 `,由使用者自己按送出(#83,刻意偏離行為規格 F9.3 的直接送出)。
    /// 只換掉游標前的 `/字詞`,前後文字保留，游標停在插入文字之後(#230);沒有觸發時整段換掉。
    public func pick(slash command: SlashCommand) {
        let trigger = slash.trigger ?? SlashMenuModel.Trigger(range: 0..<draft.utf16.count, query: "", placement: .leading)
        let filled = trigger.filling(command.name, prefix: command.prefix, in: draft)
        reportedCaret = (filled.draft, filled.caret)
        draft = filled.draft
        pickedHint = command.argumentHint.map { (draft, $0) }
        pickedSlashNames.insert(command.prefix + command.name)
        lastSlashInsertion = SlashInsertion(name: command.name, sequence: (lastSlashInsertion?.sequence ?? 0) + 1)
    }

    /// 訊息中間要上色的指令名稱(#469):這個聊天的 slash 清單(非內建)加上從選單選用過的名稱。輸入框與使用者泡泡共用。
    public var inlineSlashNames: Set<String> { slash.inlineNames.union(pickedSlashNames) }

    private var pickedSlashNames: Set<String> = []

    /// 最近一次選定插入的指令(VoiceOver 念出插入了哪個指令)。
    public private(set) var lastSlashInsertion: SlashInsertion?

    /// 點選後游標後淡淡顯示的參數提示;使用者開始打參數(草稿改變)就消失。
    public var slashArgumentHint: String? {
        guard let pickedHint, pickedHint.draft == draft else { return nil }
        return pickedHint.hint
    }

    @ObservationIgnored private var pickedHint: (draft: String, hint: String)?

    // MARK: - 建議提示詞(#121、#123)

    /// 輸入列上方要顯示的 Claude Code 建議提示詞;沒有建議、或輸入框已有文字時為 `nil`
    /// (不蓋掉使用者打的字，#121 故事 4)。
    public var suggestion: String? {
        guard draft.isEmpty else { return nil }
        guard let source = currentAgent?.source else { return detectedSuggestion }
        // 其他對話來源:主機推送的那一句,只有能送、連得上、不在工作或等回覆時給看(#1728)。
        guard source.capabilities.contains(.send), !isOffline, !hasAwaitingRequest,
              agentStatus?.isBusy != true, !isSourceUnavailable else { return nil }
        return hostSuggestion
    }

    /// 輸入框上方這時要顯示的一樣(需要你 > 工作中(停止列) > 建議卡,#240)。
    public var topAccessory: ComposerTopAccessory? {
        ComposerTopAccessory.choose(
            needsYou: hasAwaitingRequest, isWorking: showsWorkingIndicator, showsStopBar: showsStopBar, suggestion: suggestion)
    }

    /// 接受建議：只把文字填入輸入框，**不送任何 herdr 請求**(同 slash 選定,#83)。
    /// 沒有顯示中的建議(例如輸入框已有字)時什麼都不做並回傳 `false`(硬體鍵盤的 Tab 照常交給系統)。
    @discardableResult
    public func acceptSuggestion() -> Bool {
        guard let suggestion else { return false }
        draft = suggestion
        return true
    }

    /// 主機服務沒有聊天通道能力、讀不了對話紀錄時的說明(決策 B,#752):畫面顯示需要更新主機服務,不退回舊讀法。讀得到就拿掉。
    public private(set) var transcriptUpdateRequiredMessage: String?

    // MARK: - 模型膠囊(#350)

    /// Agent 控制(#561、ADR-0037):模型、effort、權限模式的目前值、可選項與停用原因,標題列、膠囊與面板都讀這一份。
    /// 值與可選項來自主機服務的 `agent.controls`(來源優先序只在主機);這裡只合成顯示與停用原因。
    public var controls: AgentControls {
        AgentControls(
            reported: reportedControls, needsHostUpdate: controlsNeedHostUpdate, switchNeedsHostUpdate: controlSwitchNeedsHostUpdate,
            modelSwitchUnsupported: modelSwitchUnsupported, ultracodeUnadvertised: controlsLackUltracode,
            switchesWhileWorking: controlSource.switchesWhileWorking || controlsSwitchWhileWorking,
            link: AgentControls.Link(
                isReadOnly: isReadOnly, isOffline: isOffline, hasAgent: currentAgent != nil, hasPrompt: hasAwaitingRequest,
                agentStatus: agentStatus ?? .unknown))
    }

    /// 主機最近一次回報的控制狀態;還沒讀到、讀失敗(沿用上次)或主機服務太舊是 `nil`。
    public private(set) var reportedControls: ReportedAgentControls?
    /// 主機服務沒宣告 `agent_controls`:控制項顯示「需要更新主機服務」,不退回解析畫面或對話紀錄。
    public private(set) var controlsNeedHostUpdate = false
    /// 主機服務沒宣告 `agent_controls_switch`:看得到值,切換停用並提示更新主機服務(不退回送鍵,#1407)。
    public private(set) var controlSwitchNeedsHostUpdate = false
    /// 主機明確沒宣告 `agent_controls_ultracode`:不顯示 Ultracode(不知道時不擋、不提示)。
    public private(set) var controlsLackUltracode = false
    /// 主機宣告 `agent_controls_switch_working`(還不知道時不算):工作中不停用模型、effort、Ultracode(#1577)。
    public private(set) var controlsSwitchWhileWorking = false
    /// 主機回過 `agent_unsupported`:這個 Agent 沒有在 app 內切換模型的功能。
    public private(set) var modelSwitchUnsupported = false
    @ObservationIgnored private var controlsReadAt: Date?
    @ObservationIgnored private var controlsReadStatus: AgentStatus?
    @ObservationIgnored private var controlsStale = true
    /// 套用過幾次切換結果。讀 `agent.controls` 開始時記下它;讀完時若已變大,代表這份讀取是在切換結果之前發出的(較舊),
    /// 不能蓋回切換後的值(依請求順序判斷,不用計時器)。
    @ObservationIgnored private var controlsSwitchEpoch = 0

    /// 控制狀態至少隔這麼久才重讀(狀態變了、切換後、對話紀錄的 metadata 變了會提早)。
    private static let controlsInterval: TimeInterval = 10

    /// 輪詢迴圈每輪呼叫:第一次、Agent 狀態變了、切換之後或隔了一段時間才讀(指令預算:平常的輪詢不多讀)。
    private func refreshControlsIfDue() async {
        guard !isOffline else { return }
        let now = clock.now()
        let due = controlsStale || controlsReadStatus != agentStatus
            || controlsReadAt.map { now.timeIntervalSince($0) >= Self.controlsInterval } ?? true
        guard due else { return }
        await refreshControls()
    }

    /// 向主機讀一次這個 Pane 的控制狀態。主機服務太舊(沒宣告 `agent_controls`)時記下、顯示更新提示;
    /// 其他失敗(連線、Pane 不見)沿用上次的值。
    public func refreshControls() async {
        guard features.modelAndPermission else {
            controlSwitcher.clearPending()
            return
        }
        controlsStale = false
        controlsReadAt = clock.now()
        controlsReadStatus = agentStatus
        let epoch = controlsSwitchEpoch
        do {
            let result = try await client.agentControls(paneID: paneID, source: controlSource)
            guard !Task.isCancelled else { return }
            // 讀取途中套用了切換結果:這份是切換之前發出的較舊讀取,丟掉,下一輪再讀(主機的下一份才比切換結果新)。
            guard epoch == controlsSwitchEpoch else {
                controlsStale = true
                return
            }
            if controlsNeedHostUpdate { controlsNeedHostUpdate = false }
            if result != reportedControls { reportedControls = result }
            controlSwitcher.reconcile(result, status: controlsReadStatus)
            unknownInterpretations.note(result, agent: agentKind, to: diagnosticEvents)
            readModelCatalogIfNeeded()
            // 只有主機明確沒宣告(false)才提示更新;還不知道(nil:連不上、還沒握手)不提示,維持原狀。
            if !controlSource.usesHerdrSwitchFlags {
                // 讀得到代表能力在:清掉先前切換回過的「需要更新」。
                if controlSwitchNeedsHostUpdate { controlSwitchNeedsHostUpdate = false }
            } else {
                if let advertises = await client.hostAdvertises(.agentControlsSwitch), controlSwitchNeedsHostUpdate == advertises {
                    controlSwitchNeedsHostUpdate = !advertises
                }
                if let advertises = await client.hostAdvertises(.agentControlsSwitchWorking), controlsSwitchWhileWorking != advertises {
                    controlsSwitchWhileWorking = advertises
                }
            }
            if let advertises = await client.hostAdvertises(.agentControlsUltracode), controlsLackUltracode == advertises {
                controlsLackUltracode = !advertises
            }
        } catch HostServiceError.hostServiceUpdateRequired {
            guard !Task.isCancelled else { return }
            guard controlSource == .herdrPane else {
                hideSourceControls()
                return
            }
            if !controlsNeedHostUpdate { controlsNeedHostUpdate = true }
            if reportedControls != nil { reportedControls = nil }
        } catch {
            // 沿用上次的值;下一輪再試。其他來源下一次輪詢就再讀(連上後才知道支不支援,不能等間隔)。
            if controlSource == .conversationSource { controlsStale = true }
        }
    }

    private var controlSource: AgentControlSource { features.herdrPane ? .herdrPane : .conversationSource }

    /// 主機沒宣告其他來源的控制(目前沒有版本支援時也是):整組控制項不顯示、不提示更新。
    private func hideSourceControls() {
        if reportedControls != nil { reportedControls = nil }
        controlsNeedHostUpdate = false
        controlSwitchNeedsHostUpdate = false
        controlSwitcher.clearPending()
        controlSwitcher.clearFailure()
    }

    /// 切換程序(#561 第二步):權限模式輪替、模型與 effort sheet;狀態與流程都在它裡面。
    let controlSwitcher = AgentControlSwitcher()

    /// 輸入框模型膠囊顯示的目前模型(取自對話紀錄最新的模型 id);還沒讀到是 `nil`。
    public var modelName: String? { controls.modelName }

    /// 面板「模型」列的值:「Opus 5.5 · 中」;沒有 effort 時只有模型名,還沒讀到是 `nil`。
    public var modelSummary: String? { controls.modelSummary }

    /// 目前的 effort 顯示名稱(「中」);還沒讀到是 `nil`。
    public var effortDisplayName: String? { controls.effortDisplayName }

    public static func effortName(of level: String) -> String? { AgentControls.effortName(of: level) }

    /// 模型膠囊要顯示:Claude(可切換),或 Codex 有讀到目前模型(只顯示、說明不能在 app 內切換,#384)。
    public var showsModelCapsule: Bool { features.modelAndPermission && controls.showsModelCapsule }

    /// 能開模型選擇:沒有停用原因(唯讀、離線、等你回覆、工作中、主機服務太舊、這個 Agent 不能切)、沒有送出中。
    /// 可選的模型來自模型目錄(`modelChoices`);切換由主機執行(#1407)。
    public var canChooseModel: Bool { controls.canChooseModel(isSending: isSending, hasTarget: hasTarget) && !modelChoices.isEmpty }

    public typealias ModelChoiceLock = AgentControls.ModelChoiceLock

    /// 模型選擇為什麼停用(#384);可選時是 `nil`。規則只在 `AgentControls`。
    public var modelChoiceLock: ModelChoiceLock? { controls.modelChoiceLock }

    /// 模型切換進行中(膠囊顯示「切換中」)。
    public var isSwitchingModel: Bool { controlSwitcher.isSwitchingModel }
    /// effort 切換進行中。
    public var isSwitchingEffort: Bool { controlSwitcher.isSwitchingEffort }
    /// Ultracode 切換進行中。
    public var isSwitchingUltracode: Bool { controlSwitcher.isSwitchingUltracode }
    /// 進行中的模型切換要切到的目錄項目名稱(sheet 的勾選列先顯示目標)。
    public var switchingModelName: String? { controlSwitcher.switchingTarget(of: .model) }
    /// 進行中的模型切換要勾選的項目 id。
    public var switchingModelID: String? {
        switchingModelName.flatMap { controlSource.entryID(ofSwitchValue: $0, catalog: modelCatalog.catalog) }
    }
    /// 進行中的 effort 切換要切到的層級。
    public var switchingEffortLevel: String? { controlSwitcher.switchingTarget(of: .effort) }

    // MARK: - 模型目錄(#385)

    /// 模型清單的描述、effort 與徽章來源:一開始是內建對照表(沒有目錄時 sheet 仍可用),聊天開始後依序問主機快取、公開目錄,
    /// 讀到就換上(讀不到維持原本的,不報錯)。主機回報的目前模型不在目錄裡時再讀一次。
    public private(set) var modelCatalog = ResolvedModelCatalog(catalog: .builtIn, source: .builtIn)

    @ObservationIgnored private var catalogTask: Task<Void, Never>?
    /// 真的讀到過目錄(主機快取或公開目錄)。
    @ObservationIgnored private var catalogWasRead = false
    /// 讀到的目錄裡沒有的模型 id:不再為它重讀(控制狀態每隔一段時間就回來一次)。
    @ObservationIgnored private var catalogMissesRead: Set<String> = []
    /// 最近一次讀不到目錄(退到內建)的時間。
    @ObservationIgnored private var catalogFailedAt: Date?

    /// 讀不到目錄後,至少隔這麼久才再試(離線時不每次輪詢都打公開網址)。
    private static let catalogRetryInterval: TimeInterval = 60

    /// 目錄讀取進行中(測試用它等讀完,不靠時間)。
    package var isReadingModelCatalog: Bool { catalogTask != nil }

    /// 控制狀態每次更新後呼叫(輪詢迴圈與切換結果),不靠畫面記得呼叫。
    private func readModelCatalogIfNeeded() {
        guard controlSource.readsModelCatalog, let provider = modelCatalogProvider, agentOffersModelChoice, catalogTask == nil else { return }
        if let catalogFailedAt, clock.now().timeIntervalSince(catalogFailedAt) < Self.catalogRetryInterval { return }
        let missing = currentModelEntry == nil ? controls.modelID : nil
        guard !catalogWasRead || missing.map({ !catalogMissesRead.contains($0) }) == true else { return }
        let requested = controls.modelID
        catalogTask = Task { [weak self] in
            let resolved = await provider.catalog()
            guard let self else { return }
            catalogTask = nil
            // 退到內建 = 主機與公開目錄都讀不到:不算讀過、不蓋掉已讀到的,之後的控制更新再試。
            guard resolved.source != .builtIn else {
                catalogFailedAt = clock.now()
                return
            }
            catalogFailedAt = nil
            catalogWasRead = true
            if let requested, resolved.catalog.entry(id: requested) == nil { catalogMissesRead.insert(requested) }
            if resolved != modelCatalog { modelCatalog = resolved }
            // 讀取期間目前模型可能換了:對新的 id 重新判斷。
            readModelCatalogIfNeeded()
        }
    }

    /// 這個聊天的 Agent 能在 app 內挑模型(Agent 設定檔);還不知道是哪種 Agent 時是 `false`。
    private var agentOffersModelChoice: Bool {
        agentKind.map { AgentCatalog.profile(forHerdrName: $0).offersModelCatalog } ?? false
    }

    /// 已知這個聊天的 Agent 沒有在 app 內換模型的功能(畫面據此說明;還不知道種類時不說)。
    public var agentLacksModelChoice: Bool { modelFootnote == .agentLacksModelChoice }

    /// 模型清單下方要說明什麼;停用原因優先。
    public var modelFootnote: ModelFootnote? {
        controlSource.modelFootnote(
            lock: modelChoiceLock, agentKnown: agentKind != nil, agentOffersModelChoice: agentOffersModelChoice,
            hasCurrentModel: modelName != nil, hasChoices: !modelChoices.isEmpty)
    }

    /// 目前模型在目錄裡的項目(依對話紀錄的模型 id);推理強度子頁的徽章取自它。
    public var currentModelEntry: ModelCatalogEntry? {
        controls.modelID.flatMap { id in
            modelChoices.first { $0.id == id } ?? (controlSource.readsModelCatalog ? modelCatalog.catalog.entry(id: id) : nil)
        }
    }

    /// 目前模型的某個 effort 層級在目錄裡的選項(名稱與徽章);目錄沒有就是 `nil`。
    public func effortOption(_ level: String) -> EffortOption? {
        currentModelEntry?.effort(level)
    }

    // MARK: - 模型與 effort 切換(由主機執行,#1407)

    /// sheet 可選的模型:模型目錄(主機快取、公開目錄、內建對照表依序退回)。只有能挑模型的 Agent 有清單——
    /// 不拿 Claude 的清單給 Codex、Antigravity 選。
    /// 其他來源只列來源回報的(沒回報就是空的,不能切模型)。
    public var modelChoices: [ModelCatalogEntry] {
        controlSource.modelChoices(
            catalog: modelCatalog.catalog, agentOffersModelChoice: agentOffersModelChoice, reported: reportedControls?.modelOptions)
    }

    /// 目前模型不在目錄裡時(目錄比主機舊),sheet 另外列出它並標為目前;它不能拿來切換。
    public var unlistedModel: ModelCatalogEntry? {
        guard controlSource.listsUnknownCurrentModel(choices: modelChoices, agentOffersModelChoice: agentOffersModelChoice),
              currentModelEntry == nil,
              let id = controls.modelID else { return nil }
        return ModelCatalogEntry(id: id, name: controls.modelName ?? id)
    }

    /// 點選一個模型:請主機切換(只用在這個 session),依主機回報的結果顯示;成功或失敗都由 `controlSwitchFailure` 與 `controls` 反映。
    public func chooseModel(_ entry: ModelCatalogEntry) async {
        await controlSwitcher.switchModel(named: controlSource.switchValue(of: entry))
    }

    /// effort 子頁列出的層級:只有主機依模型給的選項(`agent.controls` 的 `effort_options`);主機沒給就沒有選項。
    public var effortChoices: [String] { controls.effortOptions }

    /// 目前選到的層級:切換進行中是目標,否則是主機回報的目前 effort。
    public var currentEffortChoice: String? { (controlSwitcher.switchingTarget(of: .effort) ?? controls.effortLevel)?.lowercased() }

    /// 點一個層級(以名稱):請主機切換(只用在這個 session)。
    public func chooseEffort(named level: String) async { await controlSwitcher.switchEffort(level) }

    /// 開或關 Ultracode:請主機切換(只用在這個 session),依主機回報的結果顯示(purrdr.ios#1448)。
    public func setUltracode(_ isOn: Bool) async { await controlSwitcher.switchUltracode(on: isOn) }

    /// Ultracode 目前的開關:切換進行中是目標值,否則是主機回報;不顯示或讀不出是 `nil`。
    public var ultracodeIsOn: Bool? {
        if let target = controlSwitcher.switchingTarget(of: .ultracode) { return target == "on" }
        switch controls.ultracode {
        case .on: return true
        case .off: return false
        case .unknown, nil: return nil
        }
    }

    /// 主機回「下一輪開始生效」、還沒回報新值的目標(給人看的名稱);沒有是 `nil`。
    public func nextTurnTarget(of control: AgentControlKind) -> String? {
        guard let target = controlSwitcher.pendingNextTurn[control]?.target else { return nil }
        switch control {
        case .model: return modelChoices.first { $0.id == target }?.name ?? target
        case .effort: return AgentControls.effortName(of: target) ?? target
        case .permissionMode: return AgentPermissionMode(transcriptValue: target)?.displayName ?? target
        case .ultracode: return target
        }
    }

    /// 模型 sheet 的推理強度列;`nil` 是不列。
    public var effortRow: EffortRow? {
        controlSource.effortRow(
            showsModelList: canChooseModel || isSwitchingModel, hasEffort: controls.effortLevel != nil,
            canSwitch: controls.canChooseModel(isSending: isSending, hasTarget: hasTarget) && !effortChoices.isEmpty,
            isSwitchingModel: isSwitchingModel)
    }

    // MARK: - 權限模式(#306、#383)

    /// 目前的權限模式(主機回報;Agent 沒有或讀不出是 `nil`)。
    public var permissionMode: AgentPermissionMode? { controls.permissionMode }

    /// 面板上的模式選項(依輪替順序);目前是 `dontAsk` 時多一列只顯示的它。
    /// 有自己輪替的 Agent(Antigravity)固定是它輪替裡的幾種。
    public var permissionModeOptions: [AgentPermissionMode] { controls.permissionModeOptions }

    /// Codex 的核准政策原文(例:`on-request`);只顯示,不能在手機切換。其他 Agent 是 `nil`。
    public var approvalPolicy: String? { controls.approvalPolicy }

    /// 正在切到這個模式(膠囊顯示進行中)。
    public var switchingPermissionMode: AgentPermissionMode? { controlSwitcher.switchingPermissionMode }
    public var isSwitchingPermissionMode: Bool { controlSwitcher.isSwitchingPermissionMode }

    /// 主機回報這個 Agent 有權限模式(`unsupported` 就沒有)。
    public var supportsPermissionMode: Bool { features.modelAndPermission && controls.supportsPermissionMode }

    /// 膠囊可以操作:讀到目前模式、沒在切換、沒有停用原因;唯讀裝置不行(畫面說明)。
    public var canSwitchPermissionMode: Bool { controls.canSwitchPermissionMode(isSwitching: controlSwitcher.isSwitching) }

    public typealias PermissionModeLock = AgentControls.PermissionModeLock

    /// 面板的權限選項為什麼停用(#380);可切換時是 `nil`。
    public var permissionModeLock: PermissionModeLock? { controls.permissionModeLock }

    /// 最近一次切換(權限模式、模型或 effort)沒成功的原因(#306、#1407);成功、再試或換 Agent 時清掉。
    /// 原因來自主機回報的 outcome 與 reason,膠囊與 sheet 各有白話說明與「再試一次」。
    public var controlSwitchFailure: ControlSwitchFailure? { controlSwitcher.failure }

    /// 對上次失敗的目標再切一次。
    public func retryControlSwitch() async { await controlSwitcher.retry() }

    public func clearControlSwitchFailure() { controlSwitcher.clearFailure() }

    /// 請主機切到目標權限模式(主機送 Shift+Tab 並讀畫面確認;app 不送按鍵)。
    public func setPermissionMode(_ target: AgentPermissionMode) async { await controlSwitcher.switchPermissionMode(target) }

    /// 從 Pane 畫面認出的建議(輸入框有字時保留，清空後再顯示)。
    private var detectedSuggestion: String?
    /// 其他對話來源:主機隨對話推送的建議(`ConversationPage.suggestion`);herdr 聊天不用它。
    private var hostSuggestion: String?
    /// 主機推送或清掉建議就加一。
    @ObservationIgnored private var hostSuggestionRevision = 0
    /// 這段完成期間還能讀幾次畫面找建議。Claude Code 回完之後才另外產生建議，第一次讀常常還沒有，
    /// 所以沒讀到時之後的輪詢再讀，讀到就停;次數有上限(指令預算 R-F01)。離開完成、送出、離線時重來。
    @ObservationIgnored private var suggestionReadsLeft = ConversationModel.suggestionReadLimit
    /// 每次清掉建議就加一:在途的讀取回來時若已不同，結果作廢(期間送出過，舊建議不適用)。
    @ObservationIgnored private var suggestionEpoch = 0

    /// 同一段完成期間最多讀幾次畫面找建議。
    static let suggestionReadLimit = 3

    /// 一次向主機問到的建議(可能沒有)與讀取開始時的 epoch。
    private struct SuggestionRead {
        var suggestion: String?
        var epoch: Int
    }

    /// 這一輪可能要主機判讀的項目:工作中到了讀取時間要即時預覽;等下一步且還有次數要建議。
    private func screenStateWants(for agent: Agent) -> [ScreenStateItem] {
        var wants: [ScreenStateItem] = []
        if agentStatus == .working, workingScreenDue { wants.append(.livePreview) }
        if awaitsNextPrompt(agent), suggestionReadsLeft > 0 { wants.append(.suggestion) }
        agentsPaneRequested = agentsPaneReadDue(for: agent)
        if agentsPaneRequested { wants.append(.agentsPane) }
        return wants
    }

    /// Claude Code 在等下一步(完成或閒置——閒置是 herdr 把完成標成看過，#121 故事 5;沒有提示)。
    private func awaitsNextPrompt(_ agent: Agent) -> Bool {
        AgentCatalog.profile(forHerdrName: agent.kind).screen.readsPromptSuggestions && (agentStatus == .done || agentStatus == .idle) && !hasAwaitingRequest
    }

    /// 向主機問這個 Pane 畫面上的項目(`pane.screen_state`;判讀與去重都在主機;由 `PaneScreenRound` 一輪合成一次呼叫)。
    /// 主機明確沒宣告 `pane_screen_state`(三態的 false)不問、不退回讀畫面文字(ADR-0037);連上與否未知(nil)照常問,失敗回 `nil`。
    /// 看不懂(`unknown`)的項目記診斷類別事件。
    private func readScreenState(_ want: [ScreenStateItem]) async -> ReportedScreenState? {
        if await client.hostAdvertises(.paneScreenState) == false { return nil }
        // 背景 agents 窗格與狀態列要另一個能力;主機明確沒宣告就不送這兩項(不退回讀畫面文字)。
        var want = want
        if await client.hostAdvertises(.paneScreenAgentsStatus) == false { want.removeAll { $0.needsAgentsStatusCapability } }
        guard !want.isEmpty else { return nil }
        guard let state = try? await client.paneScreenState(paneID: paneID, want: want) else { return nil }
        unknownInterpretations.note(state, agent: agentKind, to: diagnosticEvents)
        return state
    }

    /// 在等下一步、這段期間還能讀時,向主機問建議提示詞(#121)。Claude 回完之後才另外產生建議,第一次問常常還沒有,
    /// 所以沒有時之後的輪詢再問,有了就停;次數有上限(指令預算 R-F01)。讀取期間建議被清掉(送出)時結果作廢。
    private func readSuggestion(_ agent: Agent) async -> SuggestionRead? {
        guard awaitsNextPrompt(agent), suggestionReadsLeft > 0 else { return nil }
        let epoch = suggestionEpoch
        suggestionReadsLeft -= 1
        guard let state = await screens.screenState(for: .suggestion) else { return nil }
        guard epoch == suggestionEpoch else { return nil }
        return SuggestionRead(suggestion: state.suggestion?.text, epoch: epoch)
    }

    /// 不在等下一步就拿掉;這次有讀到就換上(讀到建議後這段期間不再讀)。
    private func applySuggestion(_ read: SuggestionRead?, agent: Agent) {
        guard awaitsNextPrompt(agent) else {
            clearSuggestion()
            return
        }
        guard let read, read.epoch == suggestionEpoch else { return }
        detectedSuggestion = read.suggestion
        if read.suggestion != nil { suggestionReadsLeft = 0 }
    }

    /// 連主機推送的那一句一起清掉。只清畫面判讀的用 `clearSuggestion`:主機的那一句沒改就不會重送。
    private func clearSuggestions() {
        clearSuggestion()
        hostSuggestion = nil
        hostSuggestionRevision &+= 1
    }

    private func clearSuggestion() {
        detectedSuggestion = nil
        suggestionReadsLeft = Self.suggestionReadLimit
        suggestionEpoch += 1
    }

    // MARK: - 標題列(#44)

    /// 標題列(#270):workspace 名稱、狀態與主機名。
    public var header: ConversationHeader {
        ConversationHeader(
            agent: currentAgent, title: title, status: agentStatus, isOffline: isOffline, hostName: hostName(), progress: displayProgress, tabName: tabName)
    }

    /// 重新載入(F5.7):清掉這個聊天的快取、游標與歷史(含停止追蹤的 workflow),重新定位並讀視窗。
    public func reload() async {
        await feed.removeCache()
        unbind(keepingDisplay: true)
        banner = nil
        await poll()
        // 清掉快取、重新定位後還是讀不到:給使用者看得到的回饋,不是一樣的「重試中」(#1201)。
        if banner == .readFailed { banner = .refreshFailed }
    }

    // MARK: - 工作中指示(F5.11)

    /// 對話底部的工作中指示：agent 在工作或送出中，且沒有問題在等、連得上。
    public var showsWorkingIndicator: Bool {
        (agentStatus == .working || isSending) && !hasAwaitingRequest && !isOffline
    }

    /// 指示出現的時間(經過時間從這裡起算)。
    public private(set) var workingSince: Date?
    /// 主機判讀的即時預覽(只在 working 時);沒有、看不懂,或已寫進對話紀錄的最後一則回覆(去重在主機)時為 `nil`(#208)。
    public var livePreview: String? { screenPreview }

    /// 最近一次主機回報的即時預覽文字。
    private var screenPreview: String?

    /// working 時向主機問即時預覽;還沒到讀取時間沿用上次的(#204)。
    private func refreshLivePreview() async {
        if agentStatus == .working, !hasAwaitingRequest {
            if workingScreenDue, let state = await screens.screenState(for: .livePreview) {
                screenPreview = state.livePreview?.text
            }
        } else {
            screenPreview = nil
        }
        updateWorkingSince()
    }

    private func updateWorkingSince() {
        if !showsWorkingIndicator {
            workingSince = nil
            screenPreview = nil
        } else if workingSince == nil {
            workingSince = clock.now()
        }
    }

    // MARK: - 內部

    /// 解除目前的對話綁定。`keepingDisplay` 時畫面上的訊息留到新內容讀回來(#329),`isRefreshing` 標示讀取中。
    private func unbind(keepingDisplay: Bool = false) {
        clearSuggestions()
        workflowModels = [:]
        hasReadHistory = false
        feed.unbind(keepingDisplay: keepingDisplay)
        isRefreshing = keepingDisplay
    }

    /// 清掉顯示中的訊息(沒有新內容可換上時，例如新 session 還沒有對話紀錄)。
    private func clearDisplay() {
        isRefreshing = false
        feed.clear()
    }

    /// 把時間軸的變更交給畫面:沒有變更就不動 `items`(不觸發重繪)。
    private func applyTimeline(_ update: ConversationTimeline.Update) {
        guard !update.changes.isEmpty else { return }
        items = timeline.items
        refreshEntries()
        noteFirstReadableIfNeeded()
        notifyLists(update)
        for change in update.changes {
            switch change {
            case .inserted(let row, _), .updated(let row, _), .prepended(let row, _):
                if case .workflow(let card)? = row.item { workflowModels[card.id]?.update(card: card) }
            case .removed: break
            }
        }
    }

    /// 追蹤事件觸發的快取寫入最短間隔(秒);離開聊天時一定補寫(#510)。
    package static let cacheSaveInterval: TimeInterval = TranscriptFeed.cacheSaveInterval
    /// 有已套用但還沒寫進快取的內容。
    package var cacheIsDirty: Bool { feed.cacheIsDirty }

    /// 寫入快取(交給來源)。
    package func saveCache() async { await feed.saveCache() }

    /// 把節流期間累積、還沒寫入的內容寫進快取(離開聊天、進背景時呼叫)。
    package func flushCache() async { await feed.flushCache() }

    /// 要存的內容(來源在主執行緒組出)。
    package func cacheSnapshot() -> CachedConversation? { feed.cacheSnapshot() }
}

/// 停止列的停止進度與結果(#220)。
public enum StopPhase: Sendable, Equatable {
    case stopping
    /// 已停止(2 秒後自動收起)。
    case stopped
    /// 3 秒內沒停下，或停止中超過 10 秒。
    case stillWorking
    /// 送不出 Esc。
    case failed
    /// 送出後讀不到狀態，不知道停了沒。
    case unconfirmed
    /// agent 在等你回答：停止或強制結束都沒送(F6.7)。
    case needsAnswer
    /// 送不出強制結束的 Ctrl-C。
    case forceQuitFailed
    /// 要停的停了,但還有背景子代理或背景指令在跑(主機回報,#1577)。
    case stoppedWithRemaining(agents: Int, shells: Int)
    /// 沒有可停的;`shells` 是停不掉、還在跑的背景指令個數。
    case nothingRunning(shells: Int)
    /// 背景子代理沒停成。
    case backgroundStillRunning(agents: Int)
    /// 主機讀不出電腦上的畫面,什麼都沒停。
    case unreadable
    /// 主機收下了停止要求,等 Agent 停下(其他來源的對話)。
    case requested
    /// 主機或對話來源沒有做:什麼都沒停。
    case refused
}

/// 背景子 Agent 清單的讀取(`agent.background`,#1722)。
public enum BackgroundAgentsReading: Sendable, Equatable {
    case loading
    case loaded(BackgroundAgentList)
    /// 讀不到清單:不可當成沒有。
    case unreadable
}

/// 等使用者確認要停的那一個背景子 Agent(#1722)。
public struct SubagentStopRequest: Sendable, Equatable {
    public var agentID: String
    public var name: String
    /// 使用者看到清單時的 session。
    public var session: String?
}

/// 一次「只停一個」的進度;`outcome` 為 `nil` 是停止中。
public struct SubagentStop: Sendable, Equatable {
    public var request: SubagentStopRequest
    public var outcome: SubagentStopOutcome?
    public var leftCommands: LeftCommands? = nil
    public var isLeftOnAgent = false
}

/// 清單看得到、但現在不能停的原因。
public enum SubagentStopLock: Sendable, Equatable {
    case readOnly, offline, needsAnswer, stoppingAll
}

/// 只剩背景子代理在跑:停之前先問使用者(#1577)。`shells` 是停不掉的背景指令。
public struct BackgroundStopRequest: Sendable, Equatable {
    public var agents: Int
    public var shells: Int

    public init(agents: Int, shells: Int) {
        self.agents = agents
        self.shells = shells
    }
}

/// 送出的文字會貼到的群組。
public struct GroupPost: Sendable, Equatable {
    /// 主機沒回報名稱時是 `nil`。
    public var name: String?

    public init(name: String?) { self.name = name }
}

/// 對話來源的聊天為什麼不能從手機送訊息。`source` 是可以送的那個工具的名稱。
public enum SendLock: Sendable, Equatable {
    case group(name: String, source: String)
    case chat(source: String)
}

/// 送出與中斷的提示(對話畫面上的非干擾式標示)。
public enum SendNotice: Sendable, Equatable {
    /// agent 正在等一個問題：先回答它再送(什麼都沒送出)。
    case needsAnswer
    /// 這個 pane 已經沒有 agent。
    case agentGone
    /// pane 被回收成另一個聊天(session 換了)。
    case superseded
    /// 連不上主機。
    case offline
    /// herdr 拒絕(原文)。
    case rejected(String)
    /// 對話來源現在不能用,什麼都沒送出。
    case sourceUnavailable
    /// 對話來源拒絕了這則訊息(什麼都沒送出)。
    case actionRefused
    /// 群組沒有收下這則訊息(什麼都沒貼上)。
    case groupRefused
    /// agent 沒接住(停滯)。
    case noResponse
    /// 不知道有沒有送到。
    case unconfirmed(UnconfirmedReason)
    /// 一則最多 10 個附件(F7、#352)。
    case attachmentLimit
    /// 離線時附件不能排隊(#382):連上後才能加入。
    case attachOffline
    /// 讀不出圖片。
    case imageUnreadable
    /// 原始圖片超過單張上限(`ImageUploadLimit.maximumSize`)。
    case imageTooLarge
    /// 圖片上傳失敗：整則沒送出，草稿與圖片保留。
    case uploadFailed
    /// 檔案超過上傳上限(#286):附上檔案大小與上限(bytes)。
    case fileTooLarge(size: Int, limit: Int)
    /// 讀不到挑選的檔案。
    case fileUnreadable
    /// 檔案上傳到主機失敗，路徑沒有插入。
    case fileUploadFailed
    /// 影片壓到最小仍超過上傳上限(#474),或太長壓不進去。
    case videoTooLong
    /// 讀不到挑選的影片。
    case videoUnreadable
    /// HTTPS 主機的主機服務太舊、還不能上傳圖片或檔案(#288):提示更新主機服務。
    case hostServiceUpdateRequired(installedVersion: String?)
    /// 送不出 slash 面板的按鍵(#45)。
    /// 切換模型沒有完成(#384):按鍵沒送到主機,對話維持原本的模型。
    case modelSwitchFailed
    /// 這支裝置配對成唯讀，什麼都沒送出。
    case readOnlyDevice
    /// 核准等待中的輸入列文字像是含有密碼或金鑰:當拒絕理由的路徑擋下、什麼都沒送出(#976)。
    case denyReasonHasSecret
    /// 拒絕理由沒有送出(連線問題等,重試有機會成功);文字留在輸入框(#976)。
    case denyReasonNotSent
    /// 理由可能已送出、沒收到回覆。
    case denyReasonUnconfirmed
    /// 同上,但這段聊天在其他對話來源:請使用者到那個工具看。
    case denyReasonUnconfirmedAtSource(String)
    /// 送出時核准已經結束(別處先答了、逾時):理由沒有送出,文字留在輸入框,可改成一般訊息送(#976)。
    case denyReasonEnded
    /// 這個核准只能到終端機回答,拒絕理由沒有送出(#976)。
    case denyReasonTerminalOnly
    /// 畫面已變(`pane_changed`):這張核准過期、主機會送新的請求;理由放回輸入框。
    case denyReasonScreenChanged
    /// 請求已換成新的版本:理由沒有送出,放回輸入框。
    case denyReasonRequestChanged
    /// 主機或來源明確拒收,附白話說明;理由放回輸入框。
    case denyReasonRejected(String)
    /// 連線中斷後正在自動重送(#1064):以同一個送出識別碼重送,Agent 只會收到一次。
    case resending
    /// 拒絕已送出,但主機說理由沒送到 Agent(#1063):理由原文放回輸入框,可當一般訊息再送。
    case denyReasonNotDelivered
    /// 理由超過字數上限(端上預檢或主機拒收):請求仍在等,文字留在輸入框,請使用者縮短。
    case denyReasonTooLong
}

// MARK: - 觀察範圍的測試入口(#593)

extension ConversationModel {
    /// 沒有畫面讀的內部欄位(標 `@ObservationIgnored` 的那組),逐欄位列出(#593):測試對每個欄位各自建一次追蹤,
    /// 只讀它、只寫它,證明該欄位的寫入不會通知觀察者;哪個欄位被誤拿掉標記,失敗訊息就點名它。新增沒有畫面讀的欄位時加一個 case。
    package enum ObservationIgnoredField: String, CaseIterable, Sendable {
        case olderMessages, segments, waitingSince, lastPolledStatus, lastPresenceSeq, awayLatch, backgroundedAt
        case generation, dialect, entriesRevision, onTranscriptWork
    }

    package func readForTesting(_ field: ObservationIgnoredField) {
        switch field {
        case .olderMessages: _ = feed.olderMessages
        case .segments: _ = feed.segments
        case .waitingSince: _ = waitingSince
        case .lastPolledStatus: _ = lastPolledStatus
        case .lastPresenceSeq: _ = presenceSequence
        case .awayLatch: _ = awayLatch
        case .backgroundedAt: _ = backgroundedAt
        case .generation: _ = feed.generation
        case .dialect: _ = feed.dialect
        case .entriesRevision: _ = entriesRevision
        case .onTranscriptWork: _ = onTranscriptWork
        }
    }

    /// 寫入那個欄位(換成不同的值,確保沒標 ignored 時一定會通知)。
    package func writeForTesting(_ field: ObservationIgnoredField, message: TranscriptMessage, now: Date) {
        switch field {
        case .olderMessages, .segments, .generation, .dialect: feed.touchForTesting(field, message: message)
        case .waitingSince: waitingSince = now
        case .lastPolledStatus: lastPolledStatus = .working
        case .lastPresenceSeq: _ = presenceSequence.next(nowMilliseconds: 0)
        case .awayLatch: awayLatch = (now, now)
        case .backgroundedAt: backgroundedAt = now
        case .entriesRevision: entriesRevision &+= 1
        case .onTranscriptWork: onTranscriptWork = {}
        }
    }
}

// MARK: - 切換程序要的「手」(#1407)

extension ConversationModel: AgentControlSwitchingHost {
    package func switchControl(_ control: AgentControlKind, to value: String) async throws -> AgentControlSwitchResult {
        do {
            return try await client.switchAgentControl(
                paneID: paneID, control: control, value: value, expecting: SendExpectation(session: boundSessionID ?? knownSessionID),
                source: controlSource)
        } catch HostServiceError.hostServiceUpdateRequired(.agentSourceControls, _) {
            // 其他來源的能力消失:收起控制項,不當成失敗也不提示更新。
            hideSourceControls()
            throw CancellationError()
        }
    }

    /// 主機回報切換後重讀的狀態:直接當作目前的控制狀態(`switched` 一律已由主機確認),不再另外記「剛切到哪個」。
    package func applySwitched(controls result: ReportedAgentControls) {
        controlsSwitchEpoch += 1
        controlsReadAt = clock.now()
        controlsReadStatus = agentStatus
        if result != reportedControls { reportedControls = result }
        controlSwitcher.reconcile(result, status: agentStatus)
        unknownInterpretations.note(result, agent: agentKind, to: diagnosticEvents)
        readModelCatalogIfNeeded()
    }

    package var controlSessionKey: String? { currentAgent?.sessionID ?? currentAgent?.conversationReference }

    package func noteModelSwitchUnsupported() { modelSwitchUnsupported = true }

    package func noteSwitchNeedsHostUpdate() { controlSwitchNeedsHostUpdate = true }

    package func setNotice(_ notice: SendNotice?) { self.notice = notice }

    package func play(_ feedback: HapticFeedback) { haptics.play(feedback) }
}

private enum AnswerSendOutcome: Sendable {
    case sent
    case failed(any Error)
    case timedOut
}

/// 一個聊天列表對聊天的掛載(#1502):收時間軸變更、宣告「離開中」。
/// 離開中是這個掛載自己的租約:`setLeaving(false)`、`detach()` 或掛載被釋放都會歸還,不靠別的列表記得解除。
@MainActor
package final class ChatListAttachment {
    private weak var model: ConversationModel?
    /// 時間軸每次產生變更時呼叫(聊天列表據此餵捲動決策者,#487);沒有變更不呼叫。
    package var onTimelineUpdate: (@MainActor (ConversationTimeline.Update) -> Void)?

    fileprivate init(model: ConversationModel) { self.model = model }

    /// 列表開始離開(`viewWillDisappear`)或回來(`viewWillAppear`):離開中這個列表追蹤到的新內容先不套用。
    package func setLeaving(_ leaving: Bool) {
        model?.setLeaving(leaving, by: ObjectIdentifier(self))
    }

    /// 列表被拆掉:歸還離開中、不再收時間軸變更。之後再呼叫無作用。
    package func detach() {
        onTimelineUpdate = nil
        model?.release(ObjectIdentifier(self))
        model = nil
    }

    isolated deinit {
        model?.release(ObjectIdentifier(self))
    }
}

@MainActor
private struct WeakListAttachment {
    weak var attachment: ChatListAttachment?
    init(_ attachment: ChatListAttachment) { self.attachment = attachment }
}
