import Foundation
import PurrdrCore
import PurrdrSSH

/// Demo 主機(行為規格 F21):不連任何機器的主機通道。
///
/// 對真正 client 會送出的**精確指令字串**給出回應，所以每個畫面跑的都是正式程式路徑。
/// 沒有主機時它就是選取中主機——App Review 唯一連得到的東西——也是 UI 測試的資料來源。
/// 範例內容一律自己寫，不沿用 herdrchat 的文字(行為規格 D9)。
///
/// 目前內容：三個 Agent(「需要你」、工作中、已完成各一)、兩個 Claude Code agent 的對話紀錄(`DemoTranscripts`;
/// 送出 prompt 後接上使用者那一行與固定回覆，「需要你」的 agent 回 `agent_blocked`)、接受按鍵(中斷)、
/// 接受事件訂閱(不送事件)與在場回報、回顯的 shell、記憶體裡的家目錄(主機檔案讀寫;Claude 方案用量裝上後回範例用量)。
/// 完整的情境在 Demo 模式那張票補齊。
public actor DemoHost: HostChannel {
    /// Demo 主機的情境(UI 測試以啟動旗標切換)。
    public enum Scenario: Sendable, Equatable {
        case standard
        /// 主機沒有 herdr(#1580):按「幫我安裝」後安裝、啟動、就緒。
        case herdrMissing
        /// 同上,但第一次安裝失敗(下載不到),再試一次成功。
        case herdrSetupFails
        /// herdr 太舊(#1733):主機可以代為更新,或由 Homebrew 安裝、只能在主機上自己更新。
        case herdrOutdated
        case herdrOutdatedByPackageManager
        /// Tailscale SSH check mode:第一個指令先要求重新驗證(經 `tailscaleCheck` 回報)。
        case tailscaleCheck(completesAfter: Duration?)
        /// 對話畫面定位對話紀錄的指令不回應(直到關閉):停在對話載入中(#114)。列表預覽、subagent 照常回應。
        /// 讀取有期限(`HostCommandDeadline.standard`,20 秒):期限到了 client 關閉指令、畫面離開載入中，
        /// 所以只在進入對話後的這段時間內停在載入中。
        case transcriptPending
        /// 送出後大量輸出(#130):ledger 一開始就是長對話(150 輪文字訊息);每次對它送出 prompt,回覆之後
        /// agent 立刻再一次寫出超過 64 KiB。
        case largeOutputOnPrompt
        /// 工具步驟(#489):ledger 一開始是長對話;第一次定位對話紀錄後 `after`,agent 一次接上 20 個工具步驟。
        case toolBurst(after: Duration)
        /// 檔案情境(#224、#225、#228、#229):ledger 的對話換成寫檔、讀圖、提到主機路徑的那一段，卡片集中在畫面底部。
        case agentFiles
        /// 工具輸出被截斷的情境(#901):ledger 的對話有一則被摘錄截斷的長輸出(全文由主機服務的 `conversation.tool_output` 分頁回傳)。
        case longToolOutput
        /// 已送出圖片的情境(#428):ledger 的對話只有使用者送出的兩張圖(手機上沒有副本)——
        /// 一張還在主機的上傳資料夾(經主機取檔讀回縮圖)、一張已被主機清掉。
        case sentImages
        /// 聊天中斷網(#219):第一次定位對話紀錄(對話載入完成，#371)後 `after`,開著的請求與訂閱以連線中斷結束，之後每個指令都連不上。
        /// 之後的連線立刻失敗(飛航模式)。
        case goesOffline(after: Duration)
        /// 跨聊天「需要你」(#530):第一次定位對話紀錄(開啟某個聊天)後 `after`,`w3:p1`(notes)從工作中變成需要你。
        /// `w2:p1`(weather-app)一開始就需要你,所以不觸發橫幅(給「打開聊天時已經需要你的不跳橫幅」)。
        case needsYouLater(after: Duration)
        /// 「需要你」橫幅與對話狀態橫幅並存(#546):同 `needsYouLater`,而且 notes 變成需要你的同時,ledger 的對話紀錄變成讀不到(權限),
        /// 聊天頂部出現狀態橫幅(`conversation.banner`)。給「兩條橫幅上下排列、不互相蓋住」。
        case needsYouWithStatusBanner(after: Duration)
        /// Antigravity 情境(#446):列表多一個 Antigravity Agent「garden」(w4:p1),畫面狀態列是 accept-edits · Gemini 4 Neon · medium。
        case antigravity
        /// 停止(#1577):ledger「工作中」但只剩背景子代理在跑(另有一個背景指令);第一次停子代理沒停成,第二次停好。
        case backgroundAgents
        /// `/branch`(#1577):對 ledger 送出第一則訊息時換成分支的 session(分支沿用原訊息),並送 `pane.agent_detected`。
        case branch
        /// 新裝置核准(#904):一支叫「示範 iPad」的新裝置在等核准(`DemoDeviceApproval`)。
        case deviceApproval
        /// 新裝置核准(#1117):同時有兩支新裝置在等(「示範 iPad」「示範 iPhone」),給「拒絕一支、第二支按稍後」併在同一次啟動的 UI 測試。
        case deviceApprovalMany
        case deviceApprovalLater(after: Duration)
        /// Codex 手機核准與提問(#1048):`w3:p1`(notes,Codex)有一張 Bash 核准卡,答了之後接著一張提問卡。
        case codexRequests
    }

    /// check mode 情境的驗證網址(不存在的示範網址)。
    public static let tailscaleCheckURL = URL(string: "https://login.tailscale.com/a/demo")!

    /// Demo 不建立 workspace、worktree、tab、split(行為規格 F3.1)。
    public static let unsupportedMessage = "The demo host can’t create workspaces or worktrees. Add your own host to try this."

    let scenario: Scenario

    /// 預覽頁範例的品牌色(composition root 注入;`nil` 是不上色)。
    private let previewColors: DemoPreviewColors?

    /// 送出 prompt 後各 session 接上的對話紀錄行(只在記憶體)。
    var appended: [String: [TranscriptMessage]] = [:]
    var prompts = 0

    /// 這次 Demo 有沒有送過訊息給其他來源的那段對話(建議的下一句只在送出前有,#1728)。
    var hasPromptedOrca: Bool { appended[DemoTranscripts.orca.sessionID] != nil }
    /// Orca 的示範對話(#1605)收到訊息後在工作,停止後回到閒置。
    private(set) var isOrcaWorking = false
    /// 來源示範聊天選了、下一輪才生效的模型。
    private var nextSourceModel: String?
    /// 從手機新增的專案、Bot 與群組(#1712)。
    var creations = DemoCreations()
    /// 大量輸出情境：寫出的時間(第一次定位 ledger 後才定)與是否已寫出。
    private var largeOutputAt: ContinuousClock.Instant?
    private var largeOutputWritten = false

    /// 這次啟動中對 workspace 做過的改動(重新命名、關閉)。只在記憶體裡，重開 app 就回到原樣。
    private var state = DemoSnapshot.State()

    /// 背景子代理情境:停全部試過幾次、已經停掉的子代理、第二個子代理單獨停過幾次。
    private var backgroundStopAttempts = 0
    private var stoppedSubagents: Set<String> = []
    private var singleStopAttempts = 0
    /// 送出「ask subagents」的聊天(背景子代理情境固定是 ledger)。
    private var promptedSubagentPane: String?
    private var subagentPane: String? { scenario == .backgroundAgents ? DemoTranscripts.ledger.paneID : promptedSubagentPane }
    private static let subagents: [(id: String, task: String, elapsed: Int)] = [
        ("demo-subagent-export", "Review the export tests", 128), ("demo-subagent-quoting", "Check CSV quoting", 74),
    ]
    private var runningSubagents: [(id: String, task: String, elapsed: Int)] {
        Self.subagents.filter { !stoppedSubagents.contains($0.id) }
    }
    private var backgroundAgentsStopped: Bool { runningSubagents.isEmpty }
    /// `/branch` 情境:ledger 已經換成分支的 session。
    private var branched = false
    private static let branchSessionID = "d3m0d3m0-0000-4000-8000-0000000000b1"

    /// 「需要你」情境的進度。
    private var answers = DemoAnswers()

    /// 手機核准與提問(`agent_requests`):各條連線共用。
    nonisolated let agentRequests: DemoAgentRequests

    /// 檔案瀏覽的資料夾(上傳只在記憶體)。
    private var folders = DemoFolders()

    private let tailscaleCheck: TailscaleCheckObserver?
    /// 其他來源(Orca)與它的狀態(#1601、#1603);`nil` 是沒設定。正式 Demo 一律是可用,UI 測試要開旗標,既有案例的列數才不變。
    nonisolated let agentSource: HostServiceProtocol.AgentSourceState?
    /// Orca 裝了但還沒連接到主機服務(只出現在 ADE 清單,#1716)。
    nonisolated let hasUnpairedOrca: Bool

    /// Demo 主機的上傳資料夾(暫存目錄底下,Unix 後接 uid)。
    static let uploadFolder = "/var/folders/zz/demo/T/" + UploadedImages.folder + "-501"

    /// 這個情境的 Claude Code 對話紀錄。
    private var transcripts: [DemoTranscripts.Session] {
        switch scenario {
        case .agentFiles: [DemoTranscripts.agentFiles, DemoTranscripts.weather]
        case .sentImages: [DemoTranscripts.sentImages, DemoTranscripts.weather]
        case .longToolOutput: [DemoTranscripts.longToolOutput, DemoTranscripts.weather]
        case .antigravity: DemoTranscripts.sessions + [DemoAntigravity.session]
        default: DemoTranscripts.sessions
        }
    }

    /// 「送出後工作中」到期判斷用的現在時間(測試注入手動時鐘)。
    private let now: @Sendable () -> ContinuousClock.Instant

    /// 停止中到停下來的等待(測試注入，不靠真時間)。
    let sleep: Sleep

    public init(
        scenario: Scenario = .standard, tailscaleCheck: TailscaleCheckObserver? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping Sleep = Sleeping.task,
        previewColors: DemoPreviewColors? = nil, agentSource: HostServiceProtocol.AgentSourceState? = nil, hasUnpairedOrca: Bool = false
    ) {
        self.agentSource = agentSource
        self.hasUnpairedOrca = hasUnpairedOrca
        self.scenario = scenario
        self.previewColors = previewColors
        self.agentRequests = DemoAgentRequests(includesCodex: scenario == .codexRequests)
        self.tailscaleCheck = tailscaleCheck
        self.now = now
        self.sleep = sleep
        let initial = Self.initialState(scenario)
        state = initial.state
        appended = initial.appended
        protocolState.activatedAgents = Self.initiallyActivated
        protocolState.deviceApprovalPending = Self.initialDeviceApprovals(scenario)
        protocolState.herdr = DemoHerdr(scenario: scenario)
    }

    /// 這個情境一開始的記憶體狀態。
    private static func initialState(_ scenario: Scenario) -> (state: DemoSnapshot.State, appended: [String: [TranscriptMessage]]) {
        var state = DemoSnapshot.State()
        var appended: [String: [TranscriptMessage]] = [:]
        state.includesAntigravity = scenario == .antigravity
        var startsWithLongChat = scenario == .largeOutputOnPrompt
        if case .toolBurst = scenario { startsWithLongChat = true }
        if startsWithLongChat {
            appended[DemoTranscripts.ledger.sessionID] = DemoTranscripts.longChat(at: Date(timeIntervalSince1970: 1_794_819_660))
        }
        return (state, appended)
    }

    /// 結束 Demo 模式時(#741):送出的訊息、對 workspace 的改動、答過的問題、上傳與同意都清掉,下次開啟是全新的範例。
    public func resetSession() {
        let initial = Self.initialState(scenario)
        appended = initial.appended
        state = initial.state
        prompts = 0
        isOrcaWorking = false
        nextSourceModel = nil
        creations = DemoCreations()
        largeOutputAt = nil
        largeOutputWritten = false
        answers = DemoAnswers()
        folders = DemoFolders()
        needsYouLaterScheduled = false
        needsYouLaterFired = false
        isOffline = false
        offlineScheduled = false
        checkCancelledByUser = false
        protocolState = ProtocolState()
        protocolState.activatedAgents = Self.initiallyActivated
        protocolState.deviceApprovalPending = Self.initialDeviceApprovals(scenario)
        protocolState.herdr = DemoHerdr(scenario: scenario)
    }

    /// 一開始這支裝置在主機上啟用的 Agent(#1487):與 app 預設啟用的 Claude Code、Codex 一致,所以聊天不會一開始就出現設定卡。
    private static let initiallyActivated: Set<String> = ["claude", "codex"]

    private static func initialDeviceApprovals(_ scenario: Scenario) -> [HostServiceProtocol.DeviceApprovalRequest] {
        switch scenario {
        case .deviceApproval: [DemoDeviceApproval.request]
        case .deviceApprovalMany: [DemoDeviceApproval.request, DemoDeviceApproval.secondRequest]
        default: []
        }
    }

    public func execute(_ command: String) async throws -> any ExecSession {
        try await passTailscaleCheck()
        try await failIfOffline()
        if command == HerdrCommand.bridge() {
            let bridge = DemoBridgeSession { [weak self] line in
                guard let self else { return (Data(), false) }
                return await self.respond(to: line)
            }
            if case .goesOffline = scenario { openBridges.append(bridge) }
            bridges.removeAll { $0.session == nil }
            bridges.append(WeakBridge(session: bridge))
            return bridge
        }
        if let control = DemoPaneControl(command: command) {
            return openPane(control)
        }
        // 連線測試(新增主機)探測的作業系統與 herdr 版本:Demo 主機是 macOS 上的 herdr 0.9.5。
        if command == HerdrCommand.operatingSystem {
            return DemoFinishedSession(events: [.stdout(Data("Darwin\n".utf8)), .exit(code: 0)])
        }
        if command == HerdrCommand.version(HerdrInstallation()) {
            return DemoFinishedSession(events: [.stdout(Data("herdr 0.9.5\n".utf8)), .exit(code: 0)])
        }
        // 加入主機的檢查(#778):Demo 主機已裝好主機服務,版本就是它的主機服務傳輸那一版。
        if command == HostServiceCommand.version {
            let output = "installed: \(DemoHostServiceSession.hostServiceVersion)\n"
            return DemoFinishedSession(events: [.stdout(Data(output.utf8)), .exit(code: 0)])
        }
        // 移除主機服務(#885):Demo 主機沒有真的安裝,還原視為成功。
        if command == HostServiceCommand.uninstall {
            return DemoFinishedSession(events: [.exit(code: 0)])
        }
        let program = command.split(separator: " ").first.map(String.init) ?? command
        return DemoFinishedSession(events: [
            .stderr(Data("sh: \(program): command not found\n".utf8)),
            .exit(code: 127),
        ])
    }

    /// 主機服務傳輸(#775)的記憶體狀態:Antigravity 用量包裝與已開始的上傳數。
    struct ProtocolState {
        var antigravityUsageInstalled = false
        var codexLauncherInstalled = false
        /// 這支裝置啟用的 Agent(`agent_activation.*`,purrdr.host#378;預設 Claude Code 與 Codex 已啟用,見 `initiallyActivated`)。
        var activatedAgents: Set<String> = []
        var herdr = DemoHerdr(scenario: .standard)
        var youShouldKnow = DemoYouShouldKnowStore()
        /// 還在等核准的新裝置(`device_approvals.subscribe`;只有 `deviceApproval` 情境一開始有一筆)。
        var deviceApprovalPending: [HostServiceProtocol.DeviceApprovalRequest] = []
        /// 驗證碼輸入錯的次數(滿 `DemoDeviceApproval.maximumMismatches` 次主機把請求作廢)。
        var deviceApprovalMismatches = 0
        var deviceApprovalSubscriptions = 0
        var uploads = 0
        /// 單獨讀 CSV 匯出差異的次數(變更頁送出評論前的重新確認)。
        var csvDiffReads = 0
        /// 推播外掛是否已安裝(主頁開通知的 UI 測試,#246)。
        var pushPluginInstalled = false
        /// 已配對的裝置 id → 靜音清單。
        var pushPairings: [String: [String]] = [:]
        /// 開了「通知帶內容」的裝置(#961;`push.install` 的 `include_preview`、`push.update_muted`)。
        var pushPreviews: Set<String> = []
        /// 關掉「指令完成」推播的裝置(purrdr.host#246;預設開)。
        var pushShellDoneOff: Set<String> = []
    }

    private(set) var protocolState = ProtocolState()

    func updateProtocolState(_ change: (inout ProtocolState) -> Void) {
        change(&protocolState)
    }

    func countDeviceApprovalSubscription() -> Int {
        protocolState.deviceApprovalSubscriptions += 1
        return protocolState.deviceApprovalSubscriptions
    }

    /// 主機服務傳輸(#775)連線前的檢查:Tailscale check 驗證、斷網情境。
    func ensureReachable() async throws {
        try await passTailscaleCheck()
        try await failIfOffline()
    }

    /// 主機服務傳輸(#775)讀對話紀錄:帶上送出 prompt 後接上的行，並套用情境(`sessionID` 有值表示正在定位那個 session;
    /// `opening` 是正在打開聊天(`conversation.open`)的對話紀錄路徑)。
    func transcriptSessions(locating sessionID: String? = nil, opening path: String? = nil) async throws -> [DemoTranscripts.Session] {
        try await ensureReachable()
        if sessionID != nil {
            scheduleOfflineIfDue()
            scheduleNeedsYouLaterIfDue()
            if scenario == .transcriptPending { try await Task.sleep(for: .seconds(60 * 60)) }
        }
        // 工具步驟從打開 ledger 的聊天起計時:列表預覽一啟動就會定位 ledger,不能從定位算起。
        writeLargeOutputIfDue(startsTimer: path == DemoTranscripts.ledger.path)
        if needsYouLaterFired, case .needsYouWithStatusBanner = scenario { throw TranscriptReadError.unreadable }
        var sessions = transcripts
        if branched {
            let ledger = DemoTranscripts.ledger
            sessions.append(DemoTranscripts.Session(
                sessionID: Self.branchSessionID, cwd: ledger.cwd, paneID: ledger.paneID, messages: ledger.messages, metadata: ledger.metadata))
        }
        if agentSource == .available {
            sessions += [DemoTranscripts.orca, DemoTranscripts.groupMember] + creations.chats.map { DemoCreations.session($0.number) }
        }
        return sessions.map { $0.appending(appended[$0.sessionID] ?? []) }
    }

    public func openPTY(_ request: PTYRequest) async throws -> any PTYSession {
        try await passTailscaleCheck()
        return DemoEchoShell()
    }

    // MARK: - Tailscale check mode 情境

    private var checkPassed = false
    private var checkWait: Task<Void, any Error>?
    /// 使用者取消過驗證(#831):`allowTailscaleCheckRetry()` 之前不再要求驗證,直接回「已取消」。
    private var checkCancelledByUser = false

    /// check mode 情境：還沒驗證過就回報驗證網址並等待(`completesAfter` 後視為驗證完成;`nil` = 等到取消)。
    /// 同時的指令一起等同一次驗證;取消後直到使用者重試(`allowTailscaleCheckRetry()`)才重新要求驗證。
    private func passTailscaleCheck() async throws {
        guard case .tailscaleCheck(let completesAfter) = scenario, !checkPassed else { return }
        guard !checkCancelledByUser else { throw SSHConnectionError.tailscaleCheckCancelled }
        let wait: Task<Void, any Error>
        if let checkWait {
            wait = checkWait
        } else {
            let cancel: @Sendable () async -> Void = { [weak self] in await self?.cancelTailscaleCheck() }
            wait = Task { [tailscaleCheck] in
                let request = UUID()
                tailscaleCheck?(.waiting(TailscaleCheckPrompt(id: request, endpoint: nil, url: Self.tailscaleCheckURL, cancel: cancel)))
                defer { tailscaleCheck?(.ended(request)) }
                try await Task.sleep(for: completesAfter ?? .seconds(60 * 60))
            }
            checkWait = wait
        }
        do {
            try await wait.value
            checkPassed = true
        } catch {
            checkWait = nil
            throw SSHConnectionError.tailscaleCheckCancelled
        }
    }

    private func cancelTailscaleCheck() {
        guard let checkWait else { return }
        checkCancelledByUser = true
        checkWait.cancel()
    }

    public func allowTailscaleCheckRetry() async {
        checkCancelledByUser = false
    }

    // MARK: - 停止(#220)

    /// 收到 Esc／ctrl+c 到停下來的時間：停止中看得到。
    static let stopDelay: Duration = .seconds(1)
    /// 所有 bridge(只對開著的訂閱送事件)。
    private var bridges: [WeakBridge] = []

    private struct WeakBridge {
        weak var session: DemoBridgeSession?
    }

    private func scheduleStop(paneID: String) {
        let stopSleep = self.sleep
        Task { [weak self] in
            guard (try? await stopSleep(Self.stopDelay)) != nil else { return }
            await self?.finishStop(paneID: paneID)
        }
    }

    /// 這個 pane 的「需要你」請求答掉了:放行(狀態回到完成、`agent.prompt` 不再被拒絕)。
    func finishRequest(paneID: String) async {
        let before = currentStatuses()
        answers.finishRequest(paneID: paneID)
        await notifyStatusChanges(from: before)
    }

    /// 答掉的提問寫進示範對話(真的 Agent 會記下提問工具的呼叫與結果);沒有示範對話的 Pane 不寫。
    func recordQuestion(_ result: QuestionResult, requestID: String, paneID: String) {
        guard let session = DemoTranscripts.sessions.first(where: { $0.paneID == paneID }) else { return }
        appended[session.sessionID, default: []] += DemoTranscripts.answeredQuestion(result, id: requestID, at: Date())
    }

    /// 停下來，並像 herdr 一樣對訂閱送狀態事件(畫面靠事件更新快照)。
    private func finishStop(paneID: String) async {
        let before = currentStatuses()
        answers.finishStop(paneID: paneID)
        await notifyStatusChanges(from: before)
    }

    /// 各 pane 目前的狀態(沒列出的照快照預設)。
    private func currentStatuses() -> [String: String] {
        var statuses = answers.statuses
        if needsYouLaterFired { statuses[Self.needsYouLaterPane] = "blocked" }
        if let pane = subagentPane, !backgroundAgentsStopped { statuses[pane] = "working" }
        return statuses
    }

    // MARK: - 跨聊天「需要你」情境

    static let needsYouLaterPane = "w3:p1"

    /// 兩個「需要你」情境共用的延遲。
    private var needsYouLaterDelay: Duration? {
        switch scenario {
        case .needsYouLater(let delay), .needsYouWithStatusBanner(let delay): delay
        default: nil
        }
    }
    private var needsYouLaterScheduled = false
    private var needsYouLaterFired = false

    /// 第一次定位對話紀錄(打開了某個聊天)時排定:`delay` 之後 notes 變成需要你,並像 herdr 一樣對訂閱送狀態事件。
    private func scheduleNeedsYouLaterIfDue() {
        guard let delay = needsYouLaterDelay, !needsYouLaterScheduled else { return }
        needsYouLaterScheduled = true
        let sleep = self.sleep
        Task { [weak self] in
            guard (try? await sleep(delay)) != nil else { return }
            await self?.fireNeedsYouLater()
        }
    }

    private func fireNeedsYouLater() async {
        let before = currentStatuses()
        needsYouLaterFired = true
        await notifyStatusChanges(from: before)
    }

    /// 狀態和 `before` 不同的 pane,像 herdr 一樣對訂閱送狀態事件。
    private func notifyStatusChanges(from before: [String: String]) async {
        let after = currentStatuses()
        let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
        for paneID in changed {
            let workspace = paneID.split(separator: ":").first.map(String.init) ?? ""
            let status = after[paneID] ?? "done"
            let event = #"{"event":"pane.agent_status_changed","data":{"agent_status":"\#(status)","pane_id":"\#(paneID)","workspace_id":"\#(workspace)"}}"#
            for bridge in bridges {
                await bridge.session?.emit(Data((event + "\n").utf8))
            }
        }
    }

    /// Pane 換了 session:像 herdr 一樣對訂閱送 `pane.agent_detected`。
    private func notifyAgentDetected(paneID: String) async {
        let workspace = paneID.split(separator: ":").first.map(String.init) ?? ""
        let event = #"{"event":"pane.agent_detected","data":{"pane_id":"\#(paneID)","workspace_id":"\#(workspace)"}}"#
        for bridge in bridges {
            await bridge.session?.emit(Data((event + "\n").utf8))
        }
    }

    // MARK: - 主機停止(#1577)

    /// `agent.stop`:只有 Claude Code 由主機停(其他回 `unsupported`,app 照舊送 Esc)。
    func agentStopResult(_ request: HostServiceProtocol.AgentStop) async -> HostServiceProtocol.AgentStopResult {
        func result(_ outcome: HostServiceProtocol.AgentStopOutcome, agents: Int = 0, shells: Int = 0) -> HostServiceProtocol.AgentStopResult {
            .init(requestId: request.requestId, target: request.target, outcome: outcome, backgroundAgents: agents, backgroundShells: shells)
        }
        // 其他來源的對話:只回「收下了」,停沒停看之後的狀態。
        if request.paneId == DemoTranscripts.orca.paneID, agentSource == .available {
            isOrcaWorking = false
            await notifyAgentSourcesChanged()
            return result(.accepted)
        }
        if await stopCreated(paneID: request.paneId) { return result(.accepted) }
        if request.target == .agent { return await stopSubagent(request) }
        let ledger = DemoTranscripts.ledger.paneID, weather = DemoTranscripts.weather.paneID
        guard request.paneId == ledger || request.paneId == weather else { return result(.unsupported) }
        if currentStatuses()[request.paneId] == "blocked" { return result(.blocked) }
        guard request.paneId == subagentPane else { return result(.nothingRunning) }
        if backgroundAgentsStopped { return result(.nothingRunning, shells: 1) }
        let running = runningSubagents.count
        guard request.target == .background else { return result(.backgroundOnly, agents: running, shells: 1) }
        backgroundStopAttempts += 1
        guard backgroundStopAttempts > 1 else { return result(.notStopped, agents: running, shells: 1) }
        let before = currentStatuses()
        stoppedSubagents.formUnion(Self.subagents.map(\.id))
        await notifyStatusChanges(from: before)
        return result(.stopped, shells: 1)
    }

    // MARK: - 只停一個背景子代理(#1722)

    /// `agent.background`:herdr 的 Pane 都能只停一個;有背景子代理的只有那一個聊天。
    func agentBackgroundResult(_ request: HostServiceProtocol.AgentBackground) -> HostServiceProtocol.AgentBackgroundResult {
        let agents = request.paneId == subagentPane ? runningSubagents : []
        return .init(
            requestId: request.requestId, canStopOne: true,
            agents: agents.map { .init(agentId: $0.id, name: $0.task, kind: "general-purpose") })
    }

    /// 第一個一次就停;第二個第一次沒確認停下,再停一次才停。
    private func stopSubagent(_ request: HostServiceProtocol.AgentStop) async -> HostServiceProtocol.AgentStopResult {
        func result(_ outcome: HostServiceProtocol.AgentStopOutcome) -> HostServiceProtocol.AgentStopResult {
            .init(requestId: request.requestId, target: .agent, outcome: outcome, backgroundAgents: runningSubagents.count)
        }
        guard request.paneId == subagentPane, let id = request.agentId else { return result(.unsupported) }
        if currentStatuses()[request.paneId] == "blocked" { return result(.blocked) }
        guard runningSubagents.contains(where: { $0.id == id }) else { return result(.gone) }
        if id == Self.subagents.last?.id {
            singleStopAttempts += 1
            if singleStopAttempts == 1 { return result(.notStopped) }
        }
        let before = currentStatuses()
        stoppedSubagents.insert(id)
        await notifyStatusChanges(from: before)
        return result(.stopped)
    }

    // MARK: - 其他來源的對話(#1605)

    /// 對 Orca 的對話送訊息:接上使用者訊息與固定回覆,之後一直在工作,直到停止。來源不能用時回 `false`。
    func promptOrca(_ text: String) async -> Bool {
        guard agentSource == .available else { return false }
        if let model = nextSourceModel {
            answers.switchControl("model", to: model, paneID: DemoTranscripts.orca.paneID)
            nextSourceModel = nil
        }
        prompts += 1
        appended[DemoTranscripts.orca.sessionID, default: []] += DemoTranscripts.orcaReply(to: text, number: prompts, at: Date())
        // 「ask approval」停在等回答,不進入工作中。
        let waits = await agentRequests.openSourceApproval(text: text, paneID: DemoTranscripts.orca.paneID)
        isOrcaWorking = !waits
        await notifyAgentSourcesChanged()
        return true
    }

    /// 在群組發言(#1698):接上訊息與固定回覆。來源不能用時回 `false`。
    func postToGroup(_ text: String) async -> Bool {
        guard agentSource == .available else { return false }
        prompts += 1
        appended[DemoTranscripts.groupMember.sessionID, default: []] += DemoTranscripts.groupReply(to: text, number: prompts, at: Date())
        await notifyAgentSourcesChanged()
        return true
    }

    /// 其他來源的對話有變動:像主機服務一樣送 `agent_sources.changed`,app 重讀清單。
    func notifyAgentSourcesChanged() async {
        let event = #"{"event":"agent_sources.changed","data":{}}"#
        for bridge in bridges {
            await bridge.session?.emit(Data((event + "\n").utf8))
        }
    }

    // MARK: - 斷網情境

    private var isOffline = false
    private var offlineScheduled = false
    /// 斷網的倒數是否已開始(測試用)。
    package var offlineCountdownStarted: Bool { offlineScheduled }
    /// 斷網時要以連線中斷結束的請求與訂閱。
    private var openBridges: [DemoBridgeSession] = []

    /// 斷網情境：第一次定位對話紀錄(對話載入完成)時排定斷網。
    private func scheduleOfflineIfDue() {
        guard case .goesOffline(let delay) = scenario, !offlineScheduled else { return }
        offlineScheduled = true
        Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            await self?.goOffline()
        }
    }

    private func goOffline() async {
        isOffline = true
        let bridges = openBridges
        openBridges = []
        for bridge in bridges { await bridge.fail(SSHConnectionError.connectionLost) }
    }

    private func failIfOffline() async throws {
        guard isOffline else { return }
        throw SSHConnectionError.timedOut
    }

    /// 檔案頁與資料夾瀏覽看到的資料夾內容(含上傳的檔案);不存在是 `nil`。
    func directoryItems(at path: String) -> [DemoFolders.Item]? { folders.items(at: path) }

    /// 主機檔案管理(`files.*`)讀寫 Demo 的資料夾樹。
    func withFolders<Result>(_ body: (inout DemoFolders) -> Result) -> Result { body(&folders) }

    /// 上傳到資料夾(`folder.upload.*`):記下檔案(內容不保存);資料夾不存在是 `nil`,同名自動改名。
    func recordFolderUpload(folder: String, name: String, size: Int) -> FolderUploadOutcome? {
        folders.recordUpload(folder: folder, name: name, size: size)
    }

    /// `agent.prompt` 的回應：閒置的 Claude Code agent 收下後，對話紀錄接上新的行;不是 `agent.prompt` 回 `nil`。
    private func promptResponse(to requestLine: Data) -> (line: Data, keepsOpen: Bool)? {
        let request = (try? JSONSerialization.jsonObject(with: requestLine)) as? [String: Any]
        guard request?["method"] as? String == "agent.prompt" else { return nil }
        guard let params = request?["params"] as? [String: Any],
              let target = params["target"] as? String, let text = params["text"] as? String else {
            return DemoSnapshot.error(id: request?["id"] as? String ?? "", code: "invalid_request", message: "invalid params")
        }
        let id = request?["id"] as? String ?? ""
        if let rejection = answers.promptRejection(for: target) {
            // 在等回答的 agent:herdr 在送出任何輸入前就拒絕。
            return DemoSnapshot.error(id: id, code: rejection.code, message: rejection.message)
        }
        switch target {
        case "w1:p1", "w2:p1", "w3:p1":
            answers.receivedPrompt(text, paneID: target)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "ask subagents", target != "w3:p1" {
                let before = currentStatuses()
                promptedSubagentPane = target
                stoppedSubagents = []
                Task { [weak self] in await self?.notifyStatusChanges(from: before) }
            }
            if let session = DemoTranscripts.sessions.first(where: { $0.paneID == target }) {
                prompts += 1
                let reply = DemoTranscripts.reply(to: text, number: prompts, at: Date(), previewColors: previewColors)
                var sessionID = session.sessionID
                if scenario == .branch, sessionID == DemoTranscripts.ledger.sessionID {
                    // 分支沿用原本的訊息,新的訊息只寫進分支。
                    if !branched {
                        branched = true
                        appended[Self.branchSessionID] = appended[sessionID] ?? []
                        state.sessions[session.paneID] = Self.branchSessionID
                        Task { [weak self] in await self?.notifyAgentDetected(paneID: session.paneID) }
                    }
                    sessionID = Self.branchSessionID
                }
                appended[sessionID, default: []] += reply
                if scenario == .largeOutputOnPrompt, session.sessionID == DemoTranscripts.ledger.sessionID {
                    appended[session.sessionID, default: []] += DemoTranscripts.largeOutput(run: prompts, at: Date().addingTimeInterval(3))
                }
            }
            return DemoSnapshot.prompted(id: id, paneID: target)
        case DemoAntigravity.paneID where scenario == .antigravity:
            prompts += 1
            let sessionID = DemoAntigravity.conversationID
            let existing = DemoAntigravity.session.messages.count + (appended[sessionID]?.count ?? 0)
            appended[sessionID, default: []] += DemoAntigravity.reply(to: text, startingAt: existing, at: Date())
            return DemoSnapshot.prompted(id: id, paneID: target)
        default:
            return DemoSnapshot.error(id: id, code: "agent_not_found", message: "agent not found: \(target)")
        }
    }

    /// 工具步驟情境：第一次打開 ledger 的聊天時定下寫出的時間;時間到了，下一次讀對話紀錄之前接上工具步驟。
    /// `startsTimer`:這次讀取是在打開 ledger 的聊天(第一次才排定時間)。
    private func writeLargeOutputIfDue(startsTimer: Bool) {
        guard !largeOutputWritten, let delay = burstDelay else { return }
        let ledger = DemoTranscripts.ledger
        if largeOutputAt == nil, startsTimer {
            largeOutputAt = now() + delay
            return
        }
        guard let due = largeOutputAt, now() >= due else { return }
        largeOutputWritten = true
        appended[ledger.sessionID, default: []] += DemoTranscripts.toolBurst(at: Date())
    }

    /// 定位 ledger 後到接上工具步驟的等待:只有工具步驟情境才有。
    private var burstDelay: Duration? {
        if case .toolBurst(let delay) = scenario { delay } else { nil }
    }

    private func openPane(_ control: DemoPaneControl) -> any ExecSession {
        guard DemoPaneControl.knownTargets.contains(control.target) else {
            return DemoFinishedSession(events: [
                .stdout(DemoPaneSession.closedLine("terminal session control failed: terminal target \(control.target) not found", code: "not_found")),
                .exit(code: 0),
            ])
        }
        // Claude Code 的 Pane 底部有 CLI 自己畫的狀態列(#1378):主機判讀時回報列數,畫面列數記在這裡。
        // 畫面夠高(手機的終端機)才畫:很矮的畫面(測試用的小尺寸)沒有地方放。
        let claudePane = Self.claudePaneKey(control.target)
        let hasBottomArea = claudePane != nil && control.rows >= Self.minimumRowsForBottomArea
        if let claudePane { claudePaneRows[claudePane] = hasBottomArea ? control.rows : nil }
        return DemoPaneSession(columns: control.columns, rows: control.rows, statusRows: hasBottomArea ? Self.demoBottomRows : [])
    }

    static let minimumRowsForBottomArea = 30
    /// Demo 的 Claude Code Pane 有兩個識別(herdr 的 Pane 與終端機目標),對應到同一個鍵(單一來源)。
    private static let claudePaneIDs: Set<String> = ["w1:p1", "term_demo01"]
    private static func claudePaneKey(_ id: String) -> String? { claudePaneIDs.contains(id) ? "w1:p1" : nil }
    /// 各 Claude Code Pane 目前的終端機列數(最近一次開啟),`pane.screen_state` 的 `screen_rows`。
    private var claudePaneRows: [String: Int] = [:]
    static let demoStatusBarLines = ["Opus 4.7 · ledger · main", "5h 28% · 7d 12% · ctx 41% · $1.84", "⏵⏵ accept edits on (shift+tab to cycle)"]
    /// 輸入框下面 CLI 畫到畫面底的所有列:狀態列、空行與背景 agents 窗格(同真實 Claude Code 畫面的形狀,共 11 列;每列不超過 44 字,窄畫面也不折行,列數才準)。
    static let demoBottomRows = demoStatusBarLines + ["", "  ⏺ main", "  ◯ general-purpose  Import UI tests", "  ◯ general-purpose  Full test suite",
        "  ◯ general-purpose  Export button test", "  ◯ general-purpose  ImportScreenUITests", "  ◯ general-purpose  Duplicate identifier", "  ↓ 4 more"]

    private func respond(to requestLine: Data) -> (line: Data, keepsOpen: Bool) {
        let before = currentStatuses()
        defer {
            // 回答、prompt 或工作時間到改了狀態：送事件(聊天畫面靠事件更新快照)。
            if currentStatuses() != before {
                Task { [weak self] in await self?.notifyStatusChanges(from: before) }
            }
        }
        if let response = promptResponse(to: requestLine) ?? paneResponse(to: requestLine) { return response }
        state.statuses = currentStatuses()
        return DemoSnapshot.response(to: requestLine, state: &state)
    }

    /// `agent.controls`:Demo 直接給結構化的控制狀態(模型、effort、權限模式與可選項),不經任何畫面文字(ADR-0037)。
    /// 模型、effort、權限模式跟著 Demo 自己記的目前值(`agent.controls.switch` 後會變);Codex 沒有權限模式,沒有對話紀錄時模型與 effort 是 unknown。
    func agentControlsResult(requestID: String, paneID: String) -> HostServiceProtocol.AgentControlsResult {
        if paneID == DemoAntigravity.paneID, scenario == .antigravity {
            let mode = answers.permissionModes[paneID] ?? DemoAntigravity.initialMode
            return Self.controls(
                requestID, agent: "agy", model: .known("Gemini 4 Neon", display: "Gemini 4 Neon", source: "status_line"),
                effort: .known("medium", source: "status_line"), mode: .known(mode.rawValue, source: "status_line"),
                modeOptions: ["normal", "acceptEdits", "plan", "auto"])
        }
        if paneID == DemoTranscripts.orca.paneID { return sourceControlsResult(requestID) }
        if paneID == "w3:p1" || paneID == "term_demo03" {
            return Self.controls(requestID, agent: "codex", model: .unknown, effort: .unknown, mode: .unsupported, modeOptions: [], effortOptions: [])
        }
        let mode = answers.permissionModes[paneID] ?? .normal
        // 切換送來的是目錄名稱;回報時照主機的格式給模型 id 與顯示名稱。
        let switched = answers.switchedModels[paneID].map { ($0, ModelCatalog.builtIn.entry(named: $0)?.id ?? $0) }
        return Self.controls(
            requestID, agent: "claude",
            model: .known(switched?.1 ?? "claude-opus-5-5", display: switched?.0 ?? "Opus 5.5", source: "transcript"),
            effort: .known(answers.switchedEfforts[paneID] ?? "medium", source: "transcript"),
            mode: .known(mode.rawValue, source: "screen"), modeOptions: ["normal", "acceptEdits", "plan"],
            ultracode: .known(answers.switchedUltracode[paneID] ?? "off", source: "screen"))
    }

    /// 其他來源示範聊天的控制項(#1712):模型清單由來源給,`value` 是來源自己的代號。
    private func sourceControlsResult(_ requestID: String) -> HostServiceProtocol.AgentControlsResult {
        let paneID = DemoTranscripts.orca.paneID
        let model = Self.sourceModels.first { $0.value == answers.switchedModels[paneID] } ?? Self.sourceModels[0]
        var result = Self.controls(
            requestID, agent: "claude", model: .known(model.value, display: model.display, source: "source"),
            effort: .known(answers.switchedEfforts[paneID] ?? "medium", source: "source"),
            mode: .known((answers.permissionModes[paneID] ?? .normal).rawValue, source: "source"),
            modeOptions: ["normal", "acceptEdits", "plan"], effortOptions: ["low", "medium", "high"])
        result.modelOptions = Self.sourceModels
        return result
    }

    private static let sourceModels: [HostServiceProtocol.AgentModelOption] = [
        .init(value: "claude-opus-5-5", display: "Opus 5.5"),
        .init(value: "claude-sonnet-5-6", display: "Sonnet 5.6"),
        .init(value: "claude-haiku-5-5", display: "Haiku 5.5"),
    ]

    /// `pane.screen_state`:Demo 直接給結構化的即時預覽與建議提示詞(ADR-0037),不經任何畫面文字。
    /// Claude Code 有建議、沒有預覽;Codex 有預覽、建議是 unsupported;Antigravity 兩項都沒有(建議 unsupported)。
    func paneScreenStateResult(requestID: String, paneID: String, want: [HostServiceProtocol.ScreenStateItem]) -> HostServiceProtocol.PaneScreenStateResult {
        let isAntigravity = paneID == DemoAntigravity.paneID && scenario == .antigravity
        let isCodex = paneID == "w3:p1" || paneID == "term_demo03"
        let agent = isAntigravity ? "agy" : isCodex ? "codex" : "claude"
        let isClaude = !isAntigravity && !isCodex
        var result = HostServiceProtocol.PaneScreenStateResult(requestId: requestID, agent: agent)
        if want.contains(.livePreview) {
            result.livePreview = answers.livePreview(for: paneID).map { .init(state: .text, text: $0) } ?? .init(state: .none)
        }
        if want.contains(.suggestion) {
            if isAntigravity || isCodex {
                result.suggestion = .init(state: .unsupported)
            } else {
                result.suggestion = answers.promptSuggestion(for: paneID).map { .init(state: .text, text: $0) } ?? .init(state: .none)
            }
        }
        // 背景 agents 窗格與狀態列只有 Claude Code 有;Demo 的 Claude Code 預設就有狀態列(App Review 看得到)。
        if want.contains(.agentsPane) {
            result.agentsPane = isClaude ? .init(state: .none) : .init(state: .unsupported)
            if paneID == subagentPane, !backgroundAgentsStopped {
                result.agentsPane = .init(
                    state: .found,
                    rows: runningSubagents.map {
                        .init(state: .running, kind: "general-purpose", task: $0.task, elapsedSeconds: $0.elapsed)
                    })
            }
        }
        if want.contains(.statusBar) {
            var bar = Self.demoStatusBar
            // 只有 Pane 終端機開著(知道畫面列數)才給底部列數,與真主機一致:判斷不出就沒有這兩欄。
            if let key = Self.claudePaneKey(paneID), let rows = claudePaneRows[key] {
                bar.bottomRows = Self.demoBottomRows.count
                bar.screenRows = rows
            }
            result.statusBar = !isClaude ? .init(state: .unsupported) : bar
        }
        return result
    }

    private static let demoStatusBar = HostServiceProtocol.StatusBarReading(
        state: .found,
        lines: demoStatusBarLines,
        summary: "5h 28% · 7d 12% · ctx 41%")

    /// `agent.controls.switch`:Demo 直接改自己記的目前值並回報結果(結構化,不經按鍵與畫面)。
    /// 只有 Claude 的 pane 能切模型與 effort;Antigravity 只能切權限模式;Codex 都不能(`unsupported`)。
    func agentControlsSwitchResult(_ request: HostServiceProtocol.AgentControlsSwitch) -> HostServiceProtocol.AgentControlsSwitchResult {
        func result(_ outcome: HostServiceProtocol.AgentSwitchOutcome, _ reason: HostServiceProtocol.AgentSwitchReason? = nil)
            -> HostServiceProtocol.AgentControlsSwitchResult {
            let state = agentControlsResult(requestID: request.requestId, paneID: request.paneId)
            return .init(
                requestId: request.requestId, control: request.control, requested: request.value, outcome: outcome, reason: reason,
                controls: .init(
                    agent: state.agent, agentVersion: state.agentVersion, model: state.model, effort: state.effort,
                    permissionMode: state.permissionMode, approvalPolicy: state.approvalPolicy,
                    permissionModeOptions: state.permissionModeOptions, effortOptions: state.effortOptions,
                    effortOptionsSource: state.effortOptionsSource, ultracode: state.ultracode, modelOptions: state.modelOptions))
        }
        let before = agentControlsResult(requestID: request.requestId, paneID: request.paneId)
        let offered: [String]
        switch request.control {
        case .permissionMode: offered = before.permissionModeOptions
        case .effort: offered = before.effortOptions
        case .ultracode: offered = before.ultracode?.state == "known" ? ["on", "off"] : []
        case .model, .unrecognized:
            offered = before.modelOptions?.map(\.value)
                ?? (before.model.state == "unsupported" || before.model.state == "unknown" ? [] : [request.value])
        }
        let isCodex = before.permissionMode.state == "unsupported"
        let hasControl = request.control == .permissionMode ? !isCodex : (before.agent.map(AgentID.init(herdrName:)) == .claude)
        guard hasControl, request.control != .unrecognized else { return result(.unsupported, .agentUnsupported) }
        guard offered.contains(request.value) else { return result(.unsupported, .valueNotOffered) }
        if answers.statuses[request.paneId] == "blocked" { return result(.busy, .waitingForAnswer) }
        // 來源聊天換模型從下一輪開始生效:先記著,送出訊息時才換。
        if request.control == .model, request.paneId == DemoTranscripts.orca.paneID {
            nextSourceModel = request.value
            return result(.nextTurn)
        }
        answers.switchControl(request.control.rawValue, to: request.value, paneID: request.paneId)
        return result(.switched)
    }

    /// Demo 的一項控制值(`agent.controls.result` 的 wire 形狀)。
    private enum DemoControl {
        case known(String, display: String? = nil, source: String)
        case unknown
        case unsupported

        var wire: HostServiceProtocol.AgentControlValue {
            switch self {
            case .known(let value, let display, let source): .init(state: "known", value: value, display: display, source: source)
            case .unknown: .init(state: "unknown")
            case .unsupported: .init(state: "unsupported")
            }
        }
    }

    private static func controls(
        _ requestID: String, agent: String, model: DemoControl, effort: DemoControl, mode: DemoControl, modeOptions: [String],
        effortOptions: [String] = ["low", "medium", "high", "xhigh", "max"], ultracode: DemoControl? = nil
    ) -> HostServiceProtocol.AgentControlsResult {
        // Ultracode 只有 Claude Code 有(Antigravity、Codex 回 unsupported)。
        .init(
            requestId: requestID, agent: agent, model: model.wire, effort: effort.wire, permissionMode: mode.wire,
            permissionModeOptions: modeOptions, effortOptions: effortOptions, effortOptionsSource: effortOptions.isEmpty ? nil : "default",
            ultracode: (ultracode ?? .unsupported).wire)
    }

    /// `pane.read`(各 pane 畫面上的提示)、`pane.send_keys` 與 `pane.send_text`(回答提示)。其他請求回 `nil`。
    private func paneResponse(to requestLine: Data) -> (line: Data, keepsOpen: Bool)? {
        let request = (try? JSONSerialization.jsonObject(with: requestLine)) as? [String: Any]
        let id = request?["id"] as? String ?? ""
        let params = request?["params"] as? [String: Any] ?? [:]
        let paneID = params["pane_id"] as? String ?? ""
        switch request?["method"] as? String {
        case "pane.read":
            let ansi = params["format"] as? String == "ansi"
            if paneID == DemoAntigravity.paneID, scenario == .antigravity {
                let mode = answers.permissionModes[paneID] ?? DemoAntigravity.initialMode
                return DemoSnapshot.paneRead(id: id, paneID: paneID, text: DemoAntigravity.screen(mode: mode), ansi: ansi)
            }
            return DemoSnapshot.paneRead(id: id, paneID: paneID, text: answers.screen(for: paneID, ansi: ansi), ansi: ansi)
        case "pane.send_keys":
            let wasStopping = answers.stopping.contains(paneID)
            answers.receivedKeys(params["keys"] as? [String] ?? [], paneID: paneID)
            if !wasStopping && answers.stopping.contains(paneID) { scheduleStop(paneID: paneID) }
            return DemoSnapshot.ok(id: id)
        case "pane.send_text":
            return DemoSnapshot.ok(id: id)
        default:
            return nil
        }
    }
}

// MARK: - Pane 終端機

/// 解析 `HerdrCommand.terminalSessionControl` 產生的指令。用解析出來的值重建一次並比對整個字串，
/// 確保 Demo 只回應 client 真正會送的精確指令。
struct DemoPaneControl {
    /// 終端機 Pane 認得的目標:ledger(完成)與 notes(工作中,#920 的終端機全螢幕測試要有工作中的聊天)。
    static let knownTargets: Set<String> = ["w1:p1", "term_demo01", "w3:p1", "term_demo03"]

    var target: String
    var columns: Int
    var rows: Int
    var takeover: Bool

    init?(command: String) {
        guard let range = command.range(of: " terminal session control '") else { return nil }
        let tail = command[range.upperBound...]
        guard let quoteEnd = tail.firstIndex(of: "'") else { return nil }
        let target = String(tail[..<quoteEnd])
        let options = tail[tail.index(after: quoteEnd)...].split(separator: " ")
        guard options.count >= 4, options[0] == "--cols", options[2] == "--rows",
              let columns = Int(options[1]), let rows = Int(options[3]) else { return nil }
        let takeover = options.count == 5 && options[4] == "--takeover"
        guard command == HerdrCommand.terminalSessionControl(target: target, columns: columns, rows: rows, takeover: takeover)
        else { return nil }
        self.target = target
        self.columns = columns
        self.rows = rows
        self.takeover = takeover
    }
}

/// Demo 的 Pane:一個會回顯的 shell,以 herdr `terminal session control` 的 NDJSON 格式輸出。
/// 認得 `ls`;其他指令回「command not found」。控制字元以 `^C`、`^[` 顯示，方便看出按鍵有送到遠端。
/// `terminal.scroll` 像一般 shell 一樣捲主機端 scrollback(開啟前已有一段 `python export.py` 的輸出)。
private actor DemoPaneSession: ExecSession {
    static let prompt = "demo@purrdr ledger % "

    nonisolated let output: AsyncThrowingStream<ExecOutput, any Error>
    private let continuation: AsyncThrowingStream<ExecOutput, any Error>.Continuation
    private var stdin = Data()
    private var seq: UInt64 = 0
    private var line = ""
    private var finished = false
    private var columns: Int
    private var rows: Int
    /// 畫面最底 CLI 自己畫的狀態列(Claude Code);不進 scrollback、輸入不蓋到它。空的就是一般 shell。
    private let statusRows: [String]
    /// 給 shell 輸出用的列數(扣掉最底的狀態列)。
    private var shellRows: Int { max(rows - statusRows.count, 1) }
    /// 主機端的畫面與 scrollback(最後一列是目前的 prompt 列)。
    private var lines: [String]
    /// 從底部往上捲了幾列(herdr 的 `offset_from_bottom`)。
    private var scrollOffset = 0

    /// 開啟前已經在 Pane 裡的輸出，讓終端機有東西可以捲回去看。
    static let earlierOutput = ["\(prompt)python export.py", "Reading ledger.csv"]
        + (1...60).map { "Exported row \($0) of 60" }
        + ["Wrote export/ledger-2026-11.csv"]

    init(columns: Int, rows: Int, statusRows: [String] = []) {
        (output, continuation) = AsyncThrowingStream<ExecOutput, any Error>.makeStream()
        self.columns = columns
        self.rows = rows
        self.statusRows = statusRows
        lines = Self.earlierOutput + [Self.prompt]
        seq = 1
        continuation.yield(.stdout(Self.frameLine(seq: 1, columns: columns, rows: rows, full: true,
                                                  text: Self.viewport(lines: lines, scrollOffset: 0, rows: rows, statusRows: statusRows))))
    }

    func write(_ data: Data) async throws {
        guard !finished else { return }
        stdin.append(data)
        while let newline = stdin.firstIndex(of: 0x0A) {
            let message = stdin[stdin.startIndex..<newline]
            stdin.removeSubrange(stdin.startIndex...newline)
            handle(message)
        }
    }

    func closeStdin() async { close(reason: "detached") }
    func close() async { close(reason: "detached") }

    private func handle(_ message: Data) {
        guard let json = (try? JSONSerialization.jsonObject(with: message)) as? [String: Any],
              let type = json["type"] as? String else { return }
        switch type {
        case "terminal.input":
            let bytes = (json["bytes"] as? String).flatMap { Data(base64Encoded: $0) }
                ?? Data((json["text"] as? String ?? "").utf8)
            let echo = render(bytes)
            guard !echo.isEmpty else { return }
            record(echo)
            if scrollOffset > 0 || (!statusRows.isEmpty && echo.contains("\n")) {
                // 跟 herdr 一樣：輸入把主機端 scrollback 捲回底部;有狀態列時換行會把它捲上去,整個畫面重畫。
                scrollOffset = 0
                emit(full: false, text: viewport())
            } else {
                emit(full: false, text: echo)
            }
        case "terminal.resize":
            columns = json["cols"] as? Int ?? columns
            rows = json["rows"] as? Int ?? rows
            scrollOffset = min(scrollOffset, maxScrollOffset)
            emit(full: true, text: viewport())
        case "terminal.scroll":
            // 一般 shell:捲主機端 scrollback `lines` 列;沒有變化時不送 frame。
            let distance = max(1, json["lines"] as? Int ?? 1)
            let target = json["direction"] as? String == "up"
                ? min(scrollOffset + distance, maxScrollOffset)
                : max(scrollOffset - distance, 0)
            guard target != scrollOffset else { return }
            scrollOffset = target
            emit(full: false, text: viewport())
        case "terminal.release":
            close(reason: "detached")
        default:
            break
        }
    }

    /// 像 shell 的行編輯器一樣處理輸入，回傳要畫在畫面上的文字。
    private func render(_ bytes: Data) -> String {
        var echo = ""
        for scalar in String(decoding: bytes, as: UTF8.self).unicodeScalars {
            switch scalar.value {
            case 0x0D:
                echo += "\r\n" + Self.run(line) + Self.prompt
                line = ""
            case 0x03:
                echo += "^C\r\n" + Self.prompt
                line = ""
            case 0x7F, 0x08:
                if !line.isEmpty {
                    line.removeLast()
                    echo += "\u{8} \u{8}"
                }
            case 0..<0x20:
                let caret = "^" + String(UnicodeScalar(UInt8(scalar.value) + 0x40))
                line += caret
                echo += caret
            default:
                line.unicodeScalars.append(scalar)
                echo.unicodeScalars.append(scalar)
            }
        }
        return echo
    }

    /// 把畫到畫面上的文字記進 `lines`(換行開新列，`\u{8} \u{8}` 刪一個字)。
    private func record(_ echo: String) {
        for (segmentIndex, segment) in echo.components(separatedBy: "\u{8} \u{8}").enumerated() {
            if segmentIndex > 0, !lines[lines.count - 1].isEmpty { lines[lines.count - 1].removeLast() }
            for (pieceIndex, piece) in segment.components(separatedBy: "\r\n").enumerated() {
                if pieceIndex > 0 { lines.append("") }
                lines[lines.count - 1] += piece
            }
        }
    }

    private var maxScrollOffset: Int { max(0, lines.count - shellRows) }

    /// 依捲動位置重畫整個 viewport;在底部時游標停在 prompt 結尾。
    private func viewport() -> String {
        Self.viewport(lines: lines, scrollOffset: scrollOffset, rows: rows, statusRows: statusRows)
    }

    private static func viewport(lines: [String], scrollOffset: Int, rows: Int, statusRows: [String]) -> String {
        let shellRows = max(rows - statusRows.count, 1)
        let end = lines.count - scrollOffset
        let start = max(0, end - shellRows)
        let shell = "\u{1B}[2J\u{1B}[H" + lines[start..<end].joined(separator: "\r\n")
        guard !statusRows.isEmpty else { return shell }
        // 狀態列畫在最底:先記游標(在 prompt 結尾),畫完還原,輸入照樣接在 prompt 後。
        let padding = String(repeating: "\r\n", count: max(shellRows - (end - start), 0))
        return shell + "\u{1B}7" + padding + "\r\n" + statusRows.joined(separator: "\r\n") + "\u{1B}8"
    }

    private static func run(_ command: String) -> String {
        switch command.trimmingCharacters(in: .whitespaces) {
        case "": ""
        case "ls": "README.md  export.py  ledger.csv\r\n"
        case let other: "zsh: command not found: \(other.split(separator: " ").first ?? "")\r\n"
        }
    }

    private func emit(full: Bool, text: String) {
        seq += 1
        continuation.yield(.stdout(Self.frameLine(seq: seq, columns: columns, rows: rows, full: full, text: text)))
    }

    private func close(reason: String) {
        guard !finished else { return }
        finished = true
        continuation.yield(.stdout(Self.closedLine(reason)))
        continuation.yield(.exit(code: 0))
        continuation.finish()
    }

    private static func frameLine(seq: UInt64, columns: Int, rows: Int, full: Bool, text: String) -> Data {
        let bytes = Data(text.utf8).base64EncodedString()
        return Data(#"{"bytes":"\#(bytes)","encoding":"ansi","full":\#(full),"height":\#(rows),"seq":\#(seq),"type":"terminal.frame","width":\#(columns)}"#.utf8) + [0x0A]
    }

    /// Demo 主機自己知道為什麼結束,直接帶結構化的 `code`(真主機由主機服務分類;Demo 傳輸原樣放進 `pane.terminal.closed`)。
    static func closedLine(_ reason: String, code: String = "detached") -> Data {
        Data(#"{"code":"\#(code)","reason":"\#(reason)","type":"terminal.closed"}"#.utf8) + [0x0A]
    }
}

// MARK: - 範例資料

enum DemoSnapshot {
    /// herdr 0.9.5(protocol 22)`session.snapshot` 的形狀，內容是自己寫的範例。
    static let json = #"""
    {"version":"0.9.5","protocol":22,"focused_workspace_id":"w1","focused_tab_id":"w1:t1","focused_pane_id":"w1:p1",\#
    "workspaces":[\#
    {"workspace_id":"w1","number":1,"label":"ledger","focused":true,"pane_count":1,"tab_count":1,"active_tab_id":"w1:t1","agent_status":"done"},\#
    {"workspace_id":"w2","number":2,"label":"weather-app","focused":false,"pane_count":1,"tab_count":1,"active_tab_id":"w2:t1","agent_status":"blocked"},\#
    {"workspace_id":"w3","number":3,"label":"notes","focused":false,"pane_count":2,"tab_count":1,"active_tab_id":"w3:t1","agent_status":"working"}],\#
    "tabs":[\#
    {"tab_id":"w1:t1","workspace_id":"w1","number":1,"label":"1","focused":true,"pane_count":1,"agent_status":"done"},\#
    {"tab_id":"w2:t1","workspace_id":"w2","number":1,"label":"1","focused":false,"pane_count":1,"agent_status":"blocked"},\#
    {"tab_id":"w3:t1","workspace_id":"w3","number":1,"label":"1","focused":false,"pane_count":2,"agent_status":"working"}],\#
    "panes":[\#
    {"pane_id":"w1:p1","terminal_id":"term_demo01","workspace_id":"w1","tab_id":"w1:t1","focused":true,\#
    "cwd":"/Users/demo/ledger","foreground_cwd":"/Users/demo/ledger","agent":"claude",\#
    "terminal_title":"✳ Tidy up the CSV export","terminal_title_stripped":"Tidy up the CSV export","agent_status":"done",\#
    "agent_session":{"source":"herdr:claude","agent":"claude","kind":"id","value":"d3m0d3m0-0000-4000-8000-000000000001"},\#
    "scroll":{"offset_from_bottom":0,"max_offset_from_bottom":0,"viewport_rows":32},"revision":1},\#
    {"pane_id":"w2:p1","terminal_id":"term_demo02","workspace_id":"w2","tab_id":"w2:t1","focused":false,\#
    "cwd":"/Users/demo/weather-app","foreground_cwd":"/Users/demo/weather-app","agent":"claude",\#
    "terminal_title":"✳ Cache the hourly forecast","terminal_title_stripped":"Cache the hourly forecast","agent_status":"blocked",\#
    "agent_session":{"source":"herdr:claude","agent":"claude","kind":"id","value":"d3m0d3m0-0000-4000-8000-000000000002"},\#
    "scroll":{"offset_from_bottom":0,"max_offset_from_bottom":0,"viewport_rows":32},"revision":1},\#
    {"pane_id":"w3:p1","terminal_id":"term_demo03","workspace_id":"w3","tab_id":"w3:t1","focused":false,\#
    "cwd":"/Users/demo/notes","foreground_cwd":"/Users/demo/notes","agent":"codex",\#
    "terminal_title":"Sync notes to Markdown | notes","terminal_title_stripped":"Sync notes to Markdown | notes","agent_status":"working",\#
    "scroll":{"offset_from_bottom":0,"max_offset_from_bottom":0,"viewport_rows":32},"revision":1},\#
    {"pane_id":"w3:p2","terminal_id":"term_demo04","workspace_id":"w3","tab_id":"w3:t1","focused":false,\#
    "cwd":"/Users/demo/notes","foreground_cwd":"/Users/demo/notes",\#
    "terminal_title":"npm run dev","terminal_title_stripped":"npm run dev","agent_status":"unknown",\#
    "scroll":{"offset_from_bottom":0,"max_offset_from_bottom":0,"viewport_rows":32},"revision":1}],\#
    "layouts":[\#
    {"workspace_id":"w1","tab_id":"w1:t1","zoomed":false,"area":{"x":0,"y":0,"width":160,"height":40},"focused_pane_id":"w1:p1",\#
    "panes":[{"pane_id":"w1:p1","focused":true,"rect":{"x":0,"y":0,"width":160,"height":40}}],"splits":[]},\#
    {"workspace_id":"w2","tab_id":"w2:t1","zoomed":false,"area":{"x":0,"y":0,"width":160,"height":40},"focused_pane_id":"w2:p1",\#
    "panes":[{"pane_id":"w2:p1","focused":true,"rect":{"x":0,"y":0,"width":160,"height":40}}],"splits":[]},\#
    {"workspace_id":"w3","tab_id":"w3:t1","zoomed":false,"area":{"x":0,"y":0,"width":160,"height":40},"focused_pane_id":"w3:p1",\#
    "panes":[{"pane_id":"w3:p1","focused":true,"rect":{"x":0,"y":0,"width":96,"height":40}},\#
    {"pane_id":"w3:p2","focused":false,"rect":{"x":96,"y":0,"width":64,"height":40}}],\#
    "splits":[{"id":"w3:s1","direction":"vertical","ratio":0.6,"rect":{"x":0,"y":0,"width":160,"height":40}}]}],\#
    "agents":[\#
    {"terminal_id":"term_demo01","agent":"claude",\#
    "terminal_title":"✳ Tidy up the CSV export","terminal_title_stripped":"Tidy up the CSV export","agent_status":"done",\#
    "agent_session":{"source":"herdr:claude","agent":"claude","kind":"id","value":"d3m0d3m0-0000-4000-8000-000000000001"},\#
    "workspace_id":"w1","tab_id":"w1:t1","pane_id":"w1:p1","focused":true,"state_change_seq":2,"completion_seq":2,\#
    "cwd":"/Users/demo/ledger","foreground_cwd":"/Users/demo/ledger","revision":1},\#
    {"terminal_id":"term_demo02","agent":"claude",\#
    "terminal_title":"✳ Cache the hourly forecast","terminal_title_stripped":"Cache the hourly forecast","agent_status":"blocked",\#
    "agent_session":{"source":"herdr:claude","agent":"claude","kind":"id","value":"d3m0d3m0-0000-4000-8000-000000000002"},\#
    "workspace_id":"w2","tab_id":"w2:t1","pane_id":"w2:p1","focused":false,"state_change_seq":4,\#
    "cwd":"/Users/demo/weather-app","foreground_cwd":"/Users/demo/weather-app","revision":1},\#
    {"terminal_id":"term_demo03","agent":"codex",\#
    "terminal_title":"Sync notes to Markdown | notes","terminal_title_stripped":"Sync notes to Markdown | notes","agent_status":"working",\#
    "workspace_id":"w3","tab_id":"w3:t1","pane_id":"w3:p1","focused":false,"state_change_seq":3,\#
    "cwd":"/Users/demo/notes","foreground_cwd":"/Users/demo/notes","revision":1}]}
    """#

    /// 這次啟動中對 workspace 做過的改動。
    struct State {
        var labels: [String: String] = [:]
        /// 改過的 Tab 名稱(tab id → 名稱,#456)。
        var tabLabels: [String: String] = [:]
        var closed: Set<String> = []
        /// 關掉的 Tab(#534)。workspace 的 Tab 全關掉時 workspace 也進 `closed`(與 herdr 相同)。
        var closedTabs: Set<String> = []
        /// 依「需要你」情境改過的 Agent 狀態(pane id → 狀態)。
        var statuses: [String: String] = [:]
        /// 換過 session 的 pane(pane id → session id,`/branch` 情境)。
        var sessions: [String: String] = [:]
        /// Antigravity 情境:快照多一個 w4(garden)。
        var includesAntigravity = false
        /// 在既有 Workspace 新增的 Tab(#537)。
        var createdTabs: [CreatedTab] = []

        /// `tab.create` 建出的 Tab:有一個 root pane,`agent.start` 之後才有 agent。
        struct CreatedTab {
            var workspaceID: String
            var tabID: String
            var paneID: String
            var number: Int
            var label: String
            var cwd: String
            /// `agent.start` 啟動的種類;還沒啟動為 `nil`。
            var agentKind: String?
        }
    }

    /// 依 socket API 的請求產生一行回應(`{id,result}` 或 `{id,error}`)。
    /// `keepsOpen` 為 `true` 時(`events.subscribe`)回應後串流保持開著，像真的訂閱一樣等事件。
    static func response(to requestLine: Data, state: inout State) -> (line: Data, keepsOpen: Bool) {
        let request = (try? JSONSerialization.jsonObject(with: requestLine)) as? [String: Any]
        let id = request?["id"] as? String ?? ""
        let method = request?["method"] as? String
        let params = request?["params"] as? [String: Any] ?? [:]
        switch method {
        case "session.snapshot":
            return (result(id: id, ["type": "session_snapshot", "snapshot": snapshot(applying: state)]), false)
        // 連線測試(新增主機)的探測:herdr 版本與 agent 整合。
        case "ping":
            return (result(id: id, ["type": "pong", "version": "0.9.5", "protocol": 22]), false)
        case "integration.list":
            let integrations: [[String: Any]] = [
                ["target": "claude", "label": "claude", "command": "claude", "available": true, "state": "current"],
                ["target": "codex", "label": "codex", "command": "codex", "available": true, "state": "current"],
            ]
            return (result(id: id, ["type": "integration_list", "integrations": integrations]), false)
        case "workspace.rename", "workspace.close":
            guard let workspaceID = params["workspace_id"] as? String, workspaceIDs.contains(workspaceID),
                  !state.closed.contains(workspaceID) else {
                let missing = params["workspace_id"] as? String ?? ""
                return (line(#"{"id":\#(quoted(id)),"error":{"code":"workspace_not_found","message":\#(quoted("workspace \(missing) not found"))}}"#), false)
            }
            if method == "workspace.close" {
                state.closed.insert(workspaceID)
                return (result(id: id, ["type": "ok"]), false)
            }
            state.labels[workspaceID] = params["label"] as? String ?? ""
            let workspace = (snapshot(applying: state)["workspaces"] as? [[String: Any]])?.first { $0["workspace_id"] as? String == workspaceID }
            return (result(id: id, ["type": "workspace_info", "workspace": workspace ?? [:]]), false)
        case "tab.rename":
            let tabs = snapshot(applying: state)["tabs"] as? [[String: Any]] ?? []
            let tabID = params["tab_id"] as? String ?? ""
            guard tabs.contains(where: { $0["tab_id"] as? String == tabID }) else {
                return (line(#"{"id":\#(quoted(id)),"error":{"code":"tab_not_found","message":\#(quoted("tab \(tabID) not found"))}}"#), false)
            }
            state.tabLabels[tabID] = params["label"] as? String ?? ""
            let tab = (snapshot(applying: state)["tabs"] as? [[String: Any]])?.first { $0["tab_id"] as? String == tabID }
            return (result(id: id, ["type": "tab_info", "tab": tab ?? [:]]), false)
        case "tab.close":
            let tabs = snapshot(applying: state)["tabs"] as? [[String: Any]] ?? []
            let tabID = params["tab_id"] as? String ?? ""
            guard let tab = tabs.first(where: { $0["tab_id"] as? String == tabID }) else {
                return (line(#"{"id":\#(quoted(id)),"error":{"code":"tab_not_found","message":\#(quoted("tab \(tabID) not found"))}}"#), false)
            }
            state.closedTabs.insert(tabID)
            let workspaceID = tab["workspace_id"] as? String ?? ""
            if !tabs.contains(where: { $0["workspace_id"] as? String == workspaceID && $0["tab_id"] as? String != tabID }) {
                state.closed.insert(workspaceID)
            }
            return (result(id: id, ["type": "ok"]), false)
        case "tab.create":
            // 在既有 Workspace 新增 Tab(#537);Workspace 不存在回 workspace_not_found(與 herdr 相同)。
            let workspaceID = params["workspace_id"] as? String ?? ""
            let workspaces = snapshot(applying: state)["workspaces"] as? [[String: Any]] ?? []
            guard workspaces.contains(where: { $0["workspace_id"] as? String == workspaceID }) else {
                return (line(#"{"id":\#(quoted(id)),"error":{"code":"workspace_not_found","message":\#(quoted("workspace \(workspaceID) not found"))}}"#), false)
            }
            let number = 2 + state.createdTabs.filter { $0.workspaceID == workspaceID }.count
            let panes = (snapshot(applying: state)["panes"] as? [[String: Any]] ?? []).filter { $0["workspace_id"] as? String == workspaceID }
            let cwd = panes.first?["cwd"] as? String ?? "/Users/demo"
            let tab = State.CreatedTab(
                workspaceID: workspaceID, tabID: "\(workspaceID):t\(number)", paneID: "\(workspaceID):p\(panes.count + 1)", number: number,
                label: (params["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(number)", cwd: cwd, agentKind: nil)
            state.createdTabs.append(tab)
            return (result(id: id, ["type": "tab_created", "tab": tabEntry(tab), "root_pane": paneEntry(tab)]), false)
        case "agent.start":
            // 只有 `tab.create` 建出的 pane 能啟動 agent;agent 還在啟動(launch_pending),所以第一則訊息不會送出。
            let paneID = params["pane_id"] as? String ?? ""
            guard let index = state.createdTabs.firstIndex(where: { $0.paneID == paneID }) else {
                return (line(#"{"id":\#(quoted(id)),"error":{"code":"demo_unsupported","message":\#(quoted(DemoHost.unsupportedMessage))}}"#), false)
            }
            let kind = params["kind"] as? String ?? "claude"
            state.createdTabs[index].agentKind = kind
            let agent: [String: Any] = ["pane_id": paneID, "workspace_id": state.createdTabs[index].workspaceID, "kind": kind, "status": "idle", "launch_pending": true]
            return (result(id: id, ["type": "agent_started", "agent": agent, "argv": [kind]]), false)
        case "agent.get":
            // `agent.start` 建出的 agent 停在啟動問題(blocked、launch_pending),所以第一則訊息留給輸入框。
            let target = params["target"] as? String ?? ""
            guard let tab = state.createdTabs.first(where: { $0.paneID == target && $0.agentKind != nil }) else {
                return (line(#"{"id":\#(quoted(id)),"error":{"code":"agent_not_found","message":"agent not found"}}"#), false)
            }
            let agent: [String: Any] = [
                "pane_id": target, "workspace_id": tab.workspaceID, "agent_status": "blocked", "launch_pending": true, "interactive_ready": false,
            ]
            return (result(id: id, ["type": "agent_info", "agent": agent]), false)
        case "workspace.create", "worktree.create", "pane.split":
            return (line(#"{"id":\#(quoted(id)),"error":{"code":"demo_unsupported","message":\#(quoted(DemoHost.unsupportedMessage))}}"#), false)
        case "pane.report_metadata":
            return (line(#"{"id":\#(quoted(id)),"result":{"type":"ok"}}"#), false)
        case "events.subscribe":
            // Demo 的內容不會變，所以只接受訂閱、不送事件。
            return (line(#"{"id":\#(quoted(id)),"result":{"type":"subscription_started"}}"#), true)
        case let method?:
            return (line(#"{"id":\#(quoted(id)),"error":{"code":"unknown_method","message":"unknown method: \#(method)"}}"#), false)
        case nil:
            return (line(#"{"id":"","error":{"code":"invalid_request","message":"invalid request"}}"#), false)
        }
    }

    static func error(id: String, code: String, message: String) -> (line: Data, keepsOpen: Bool) {
        (line(#"{"id":\#(quoted(id)),"error":{"code":\#(quoted(code)),"message":\#(quoted(message))}}"#), false)
    }

    /// `agent.prompt` 成功(`agent_prompted`,形狀依 `herdr api schema --json`,只放 client 會看的欄位)。
    static func prompted(id: String, paneID: String) -> (line: Data, keepsOpen: Bool) {
        (line(#"{"id":\#(quoted(id)),"result":{"type":"agent_prompted","agent":{"pane_id":\#(quoted(paneID)),"agent_status":"working"}}}"#), false)
    }

    /// `pane.read` 的結果(形狀依錄製的 `pane.read.visible.ndjson`)。
    static func paneRead(id: String, paneID: String, text: String, ansi: Bool = false) -> (line: Data, keepsOpen: Bool) {
        let read: [String: Any] = [
            "pane_id": paneID, "workspace_id": String(paneID.prefix { $0 != ":" }), "source": "visible", "format": ansi ? "ansi" : "text",
            "text": text, "revision": 0, "truncated": false,
        ]
        return (result(id: id, ["type": "pane_read", "read": read]), false)
    }

    static func ok(id: String) -> (line: Data, keepsOpen: Bool) {
        (line(#"{"id":\#(quoted(id)),"result":{"type":"ok"}}"#), false)
    }

    private static let workspaceIDs: Set<String> = ["w1", "w2", "w3", "w4"]

    private static func tabEntry(_ tab: State.CreatedTab) -> [String: Any] {
        [
            "tab_id": tab.tabID, "workspace_id": tab.workspaceID, "number": tab.number, "label": tab.label, "focused": false,
            "pane_count": 1, "agent_status": tab.agentKind == nil ? "unknown" : "idle",
        ]
    }

    private static func paneEntry(_ tab: State.CreatedTab) -> [String: Any] {
        var pane: [String: Any] = [
            "pane_id": tab.paneID, "terminal_id": "term_demo_\(tab.paneID)", "workspace_id": tab.workspaceID, "tab_id": tab.tabID,
            "focused": false, "cwd": tab.cwd, "foreground_cwd": tab.cwd, "agent_status": tab.agentKind == nil ? "unknown" : "idle",
            "scroll": ["offset_from_bottom": 0, "max_offset_from_bottom": 0, "viewport_rows": 32], "revision": 1,
        ]
        if let kind = tab.agentKind { pane["agent"] = kind }
        return pane
    }

    /// 範例 snapshot 套上這次啟動中的改動：關掉的 workspace 連同 tab、pane、版面、Agent 一起拿掉;改過的名稱換掉。
    private static func snapshot(applying state: State) -> [String: Any] {
        guard var snapshot = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return [:] }
        if state.includesAntigravity {
            for (key, entries) in DemoAntigravity.snapshotEntries { snapshot[key] = (snapshot[key] as? [[String: Any]] ?? []) + entries }
        }
        for tab in state.createdTabs {
            snapshot["tabs"] = (snapshot["tabs"] as? [[String: Any]] ?? []) + [tabEntry(tab)]
            snapshot["panes"] = (snapshot["panes"] as? [[String: Any]] ?? []) + [paneEntry(tab)]
            snapshot["layouts"] = (snapshot["layouts"] as? [[String: Any]] ?? []) + [[
                "workspace_id": tab.workspaceID, "tab_id": tab.tabID, "zoomed": false, "area": ["x": 0, "y": 0, "width": 160, "height": 40],
                "focused_pane_id": tab.paneID,
                "panes": [["pane_id": tab.paneID, "focused": true, "rect": ["x": 0, "y": 0, "width": 160, "height": 40]]], "splits": [],
            ]]
            if let kind = tab.agentKind {
                snapshot["agents"] = (snapshot["agents"] as? [[String: Any]] ?? []) + [[
                    "terminal_id": "term_demo_\(tab.paneID)", "agent": kind, "agent_status": "idle", "workspace_id": tab.workspaceID,
                    "tab_id": tab.tabID, "pane_id": tab.paneID, "focused": false, "state_change_seq": 6, "cwd": tab.cwd,
                    "foreground_cwd": tab.cwd, "revision": 1,
                ]]
            }
        }
        for key in ["workspaces", "tabs", "panes", "layouts", "agents"] {
            snapshot[key] = (snapshot[key] as? [[String: Any]])?.filter { !state.closed.contains($0["workspace_id"] as? String ?? "") }
        }
        for key in ["tabs", "panes", "layouts", "agents"] {
            snapshot[key] = (snapshot[key] as? [[String: Any]])?.filter { !state.closedTabs.contains($0["tab_id"] as? String ?? "") }
        }
        for key in ["agents", "panes"] {
            snapshot[key] = (snapshot[key] as? [[String: Any]])?.map { item in
                var item = item
                if let pane = item["pane_id"] as? String, let status = state.statuses[pane] { item["agent_status"] = status }
                if let pane = item["pane_id"] as? String, let session = state.sessions[pane], var value = item["agent_session"] as? [String: Any] {
                    value["value"] = session
                    item["agent_session"] = value
                }
                return item
            }
        }
        snapshot["tabs"] = (snapshot["tabs"] as? [[String: Any]])?.map { tab in
            var tab = tab
            if let id = tab["tab_id"] as? String, let label = state.tabLabels[id] { tab["label"] = label }
            return tab
        }
        snapshot["workspaces"] = (snapshot["workspaces"] as? [[String: Any]])?.map { workspace in
            var workspace = workspace
            if let id = workspace["workspace_id"] as? String, let label = state.labels[id] { workspace["label"] = label }
            return workspace
        }
        return snapshot
    }

    private static func result(id: String, _ result: [String: Any]) -> Data {
        let data = (try? JSONSerialization.data(withJSONObject: ["id": id, "result": result], options: [.sortedKeys])) ?? Data()
        return data + [0x0A]
    }

    private static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text], options: [.fragmentsAllowed])) ?? Data("[\"\"]".utf8)
        return String(decoding: data.dropFirst().dropLast(), as: UTF8.self)
    }

    private static func line(_ text: String) -> Data { Data(text.utf8) + [0x0A] }
}

// MARK: - session

/// `herdr remote-api-bridge`:讀到一行請求才回應;stdin 一行都沒收到就 EOF 時什麼都不回(與真的 bridge 相同)。
private actor DemoBridgeSession: ExecSession {
    nonisolated let output: AsyncThrowingStream<ExecOutput, any Error>
    private let continuation: AsyncThrowingStream<ExecOutput, any Error>.Continuation
    private let respond: @Sendable (Data) async -> (line: Data, keepsOpen: Bool)
    private var stdin = Data()
    private var answered = false
    /// 回應後保持開著的訂閱(`events.subscribe`)。
    private var isSubscription = false
    private var isFinished = false

    init(respond: @escaping @Sendable (Data) async -> (line: Data, keepsOpen: Bool)) {
        (output, continuation) = AsyncThrowingStream<ExecOutput, any Error>.makeStream()
        self.respond = respond
    }

    func write(_ data: Data) async throws {
        guard !answered else { return }
        stdin.append(data)
        guard let newline = stdin.firstIndex(of: 0x0A) else { return }
        answered = true
        let response = await respond(Data(stdin[stdin.startIndex..<newline]))
        continuation.yield(.stdout(response.line))
        guard !response.keepsOpen else {
            isSubscription = true
            return
        }
        continuation.yield(.exit(code: 0))
        finish()
    }

    /// 對開著的訂閱送一行事件。
    func emit(_ line: Data) {
        guard isSubscription, !isFinished else { return }
        continuation.yield(.stdout(line))
    }

    private func finish() {
        isFinished = true
        continuation.finish()
    }

    func closeStdin() async {
        guard !answered else { return }
        answered = true
        continuation.yield(.exit(code: 0))
        finish()
    }

    func close() async { finish() }

    /// 連線中斷：還沒結束的串流以 `error` 結束。
    func fail(_ error: any Error) {
        isFinished = true
        continuation.finish(throwing: error)
    }
}

/// 一開始就結束的指令。
private struct DemoFinishedSession: ExecSession {
    let output: AsyncThrowingStream<ExecOutput, any Error>

    init(events: [ExecOutput]) {
        output = AsyncThrowingStream { continuation in
            events.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }

    func write(_ data: Data) async throws {}
    func closeStdin() async {}
    func close() async {}
}

/// 一直不回應、直到關閉才結束的指令。
private struct DemoPendingSession: ExecSession {
    let output: AsyncThrowingStream<ExecOutput, any Error>
    private let continuation: AsyncThrowingStream<ExecOutput, any Error>.Continuation

    init() {
        (output, continuation) = AsyncThrowingStream<ExecOutput, any Error>.makeStream()
    }

    func write(_ data: Data) async throws {}
    func closeStdin() async {}
    func close() async { continuation.finish() }
}

/// 回顯輸入的 shell。
private struct DemoEchoShell: PTYSession {
    let output: AsyncThrowingStream<Data, any Error>
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation

    init() {
        (output, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        continuation.yield(Data("demo@purrdr ~ % ".utf8))
    }

    func write(_ data: Data) async throws { continuation.yield(data) }
    func resize(columns: Int, rows: Int) async throws {}
    func close() async { continuation.finish() }
}
