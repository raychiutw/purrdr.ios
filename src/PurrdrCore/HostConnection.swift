import Foundation

/// 主機連線：上層功能(Agent 列表、對話閱讀、送 prompt、Pane 終端機)對一台主機能做的領域操作(型別化,ADR-0015)。
///
/// 每種連線方式一個實作(HTTPS 與 SSH 主機:`HTTPSHostConnection`;SSH 主機多包一層通道生命週期 `ChannelBoundHostConnection`),上層只看這個介面，不知道背後是哪種連線方式。
/// 兩種連線方式都直接對應主機服務協定訊息(#783:SSH 不再說 herdr 的 NDJSON 或跑主機腳本)。
/// 登入 Shell 不在這裡：它只有 SSH 提供，直接用主機通道(ADR-0010)。
public protocol HostConnection: Sendable {
    /// 追蹤對話紀錄尾端：從 `cursor` 起有新增的完整行就送 `.appended`;接不上時送 `.replaced` 並結束。
    /// 多久看一次由連線方式決定(推送的直接轉;內部輪詢的照 `pace`)。呼叫端停止讀取或 `stopFollowingTranscript(path:)` 時結束。
    func followTranscript(path: String, from cursor: Int, pace: TranscriptFollowPace) async -> AsyncThrowingStream<TranscriptFollowEvent, any Error>

    /// 不再追蹤 `path` 的尾端(對話關閉或換了 session)。主機推送尾端的連線方式(HTTPS)據此請主機停止追蹤;
    /// 每次都向主機讀的連線方式不用做事(預設實作)。之後再讀這個路徑會重新開始追蹤。
    func stopFollowingTranscript(path: String) async

    /// Pane 終端機：以 controller 身分接上 `target`(pane id 或 terminal id)。
    /// `userOpened` 是使用者自己打開終端機畫面(自動重接不帶)。
    func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool, userOpened: Bool) async throws -> PaneTerminalConnection

    /// 關掉底層連線。下一個操作會重新連線。
    func disconnect() async

    /// 接上撥號事件(自動備援的訊號來源,#1496、spec #1494);要在第一次撥號之前接上,`nil` 取消。
    /// **沒有預設實作**:每個連線型別都得明確決定怎麼報(真的撥號的接上、包裝的轉給底下那個、不撥號的明確不報),
    /// 不會因為替身忘了接線讓備援無聲失效。
    nonisolated func attachDialEvents(_ sink: (@Sendable (DialEvent) -> Void)?)

    /// 這支裝置是否配對成唯讀(寫入類操作會被拒絕)。
    func isReadOnlyDevice() async throws -> Bool

    /// 主機上 Purrdr 主機服務的版本(畫面據此提示更新，#198);沒有主機服務的連線方式(SSH)是 `nil`。
    func hostServiceVersion() async throws -> String?

    /// 主機服務的主機 ID(`welcome.host_id`,#780):app 用它認出同一台主機;舊版主機沒有就是 `nil`。
    func hostServiceID() async throws -> String?

    /// 主機會不會在送出前比對 `SendExpectation`(#304)。`false` 時 herdr 請求不帶比對欄位(SSH 主機、舊版主機服務)。
    func checksSendExpectations() async -> Bool

    /// 主機認不認得送出識別碼(`idempotency_key`,#892):認得時斷線後可以用同一個識別碼自動重送,Agent 只收到一次。
    /// 不認得的連線(測試用的 herdr wire 替身)照舊「連線層失敗不重送」。
    func supportsIdempotentSend() async -> Bool

    /// 主機有沒有宣告這項能力(`welcome.features`);連不上或沒有主機服務的連線是 `nil`(不知道,畫面不據此提示)。
    func hostAdvertises(_ feature: HostServiceFeature) async -> Bool?

    // MARK: - 型別化操作(ADR-0015)

    /// 讀主機目前的全量狀態。SSH 以 herdr 的 `session.snapshot` 實作，HTTPS 直接對應 `agents.list`。
    func readSnapshot() async throws -> HostSnapshot

    /// 送 herdr 鍵名(`enter`、`esc`、`ctrl+c`…)到 pane。`expecting` 只在主機會比對時才送出(HTTPS 0.7.0 起)；不符丟 `HostServiceError.paneChanged`。
    func sendKeys(paneID: String, keys: [String], expecting: SendExpectation) async throws

    /// 把文字原樣打進 pane(不含 Enter)。`expecting` 同 `sendKeys`。
    func sendText(paneID: String, text: String, expecting: SendExpectation) async throws

    /// 讀 pane 目前看得到的畫面。
    func readPaneScreen(paneID: String, lines: Int, format: PaneReadFormat) async throws -> String

    /// 定位對話紀錄並取得大小；已做位置安全、路徑與 header 檢查(失敗丟 `TranscriptReadError`)。
    func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile

    /// 讀以 `end` 為終點的最後 `lines` 行；`maxBytes` 大於 0 時範圍不超過該 byte 數。
    func readTranscriptWindow(path: String, end: Int, lines: Int, maxBytes: Int) async throws -> TranscriptChunk

    /// 開啟聊天:定位對話紀錄並讀最後 `lines` 行(`maxBytes` 大於 0 時範圍不超過該 byte 數),#656。
    /// 預設是「定位、再讀視窗」兩次往返;主機服務一次往返。
    func openTranscript(_ location: TranscriptLocation, lines: Int, maxBytes: Int) async throws -> TranscriptOpening

    // MARK: - 型別化操作:herdr 的結構與 Agent 操作(ADR-0015、#595 第二批)

    /// 主機上 herdr 的版本(健康檢查,herdr 的 `ping`)。
    func herdrVersion() async throws -> String

    /// 主機上 herdr 的 agent 整合(`integration.list`)。HTTPS 沒有這個操作,丟 `HostServiceError.unsupported`。
    func listIntegrations() async throws -> [AgentIntegration]

    /// 在場回報(`pane.report_metadata`):讓桌機 herdr 側欄顯示「手機正在看這個 Agent」。HTTPS 沒有,丟 `unsupported`。
    func reportPresence(paneID: String, model: String?, seq: UInt64) async throws

    /// 這個 Pane 的 Agent 控制狀態(`agent.controls`,ADR-0037):模型、effort、權限模式的目前值與可選項,判讀都在主機。
    /// 主機服務沒宣告 `agent_controls` 丟 `HostServiceError.hostServiceUpdateRequired`,不退回解析畫面。
    func agentControls(paneID: String, source: AgentControlSource) async throws -> ReportedAgentControls

    /// 這個 Pane 畫面上由主機判讀的項目(`pane.screen_state`,ADR-0037):即時預覽與建議提示詞。去重與判讀都在主機;
    /// 主機服務沒宣告 `pane_screen_state` 丟 `HostServiceError.hostServiceUpdateRequired`,不退回讀畫面文字。
    func paneScreenState(paneID: String, want: [ScreenStateItem]) async throws -> ReportedScreenState
    /// 由主機切換一項控制(`agent.controls.switch`,purrdr.ios#1407):主機送按鍵、讀畫面確認,回報結果;app 不送 `/model`、`/effort`、Shift+Tab。
    /// 主機服務沒宣告 `agent_controls_switch` 丟 `HostServiceError.hostServiceUpdateRequired`;唯讀裝置丟 `readOnlyDevice`。
    func switchAgentControl(
        paneID: String, control: AgentControlKind, value: String, expecting: SendExpectation, source: AgentControlSource
    ) async throws -> AgentControlSwitchResult

    /// 由主機判斷並停止(`agent.stop`,purrdr.ios#1577):主回合,或使用者確認後的背景子代理。
    /// 主機服務沒宣告 `agent_stop` 丟 `HostServiceError.hostServiceUpdateRequired`(呼叫端改用送 Esc 的舊方式)。
    func stopAgent(paneID: String, target: AgentStopTarget, expecting: SendExpectation) async throws -> AgentStopReport

    /// 一段對話還在跑的背景 Agent(`agent.background`,purrdr.ios#1722)。主機服務沒宣告 `agent_stop_one` 丟
    /// `HostServiceError.hostServiceUpdateRequired`;讀不到對話紀錄丟錯,不回空清單。
    func backgroundAgents(paneID: String) async throws -> BackgroundAgentList

    /// 重新命名 workspace。herdr 可能正規化 label,成功後應重讀 snapshot。
    func renameWorkspace(_ workspaceID: String, to label: String) async throws

    /// 重新命名 tab(HTTPS 要主機服務 0.13.1 起)。
    func renameTab(_ tabID: String, to label: String) async throws

    /// 關閉 tab(HTTPS 要主機服務 0.15.0 起)。
    func closeTab(_ tabID: String) async throws

    /// 關閉 workspace(不帶 `close_group`)。
    func closeWorkspace(_ workspaceID: String) async throws

    /// 以 workspace 所在的 git repo 為底建立 worktree 與新分支,開成新的 workspace。
    func createWorktree(from workspaceID: String, branch: String) async throws -> CreatedWorkspace

    /// 在 `cwd` 建立 workspace(不搶桌機焦點;期限 60 秒)。`label` 為 `nil` 時由 herdr 命名。
    func createWorkspace(cwd: String, label: String?) async throws -> NewWorkspace

    /// 在既有 workspace 新增 tab(HTTPS 要主機服務 0.15.0 起;期限 60 秒)。
    func createTab(in workspaceID: String, label: String?) async throws -> CreatedTab

    /// 在 pane 的 shell 啟動 agent;回傳 agent 是否已就緒(見 `HerdrClient.startAgent`)。
    func startAgent(_ request: AgentStartRequest) async throws -> Bool

    /// 剛啟動的 agent 的就緒狀態(`agent.get`)。HTTPS 沒有這個操作,丟 `unsupported`。
    func agentLaunchState(target: String) async throws -> AgentLaunchState

    /// 資料夾過去的 agent session,新到舊(HTTPS 要主機服務 0.9.0 起的 `sessionResume`)。
    func listSessions(cwd: String, agent: String) async throws -> [ResumableSession]

    /// 整台主機最近、沒開著的 session(`sessions.list` 不帶 cwd;要主機宣告 `sessions_list_all`,否則丟 `hostServiceUpdateRequired`)。
    func listAllSessions() async throws -> HostSessionListing

    /// 新增聊天可選的模型與推理強度(`agent.launch_options`;要主機宣告 `agent_launch_options`,否則丟 `hostServiceUpdateRequired`)。
    func launchOptions(kind: String) async throws -> AgentLaunchOptions

    /// 送出 prompt(`agent.prompt`)。`wait` 有值時等 agent 進入 working 或 blocked。
    /// 錯誤與期限同 `HerdrClient.prompt`:除了 herdr 的錯誤 envelope,其他失敗都代表不知道有沒有送到,絕不可重送。
    func sendPrompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply

    /// 等 agent 進入 `until` 其中一個狀態;herdr 自己逾時回 `false`。HTTPS 沒有這個操作,丟 `unsupported`。
    func waitForAgent(target: String, until: [AgentStatus], timeout: Duration) async throws -> Bool

    /// 訂閱事件:主機接受後第一項是 `.subscriptionStarted`,之後是事件;在它之前就結束算失敗。
    /// 持續讀到主機那端結束、herdr 回錯誤(例如 `events_lost`)或呼叫端不再讀(此時關閉串流)。
    func subscribeToEvents(_ subscriptions: [EventSubscription]) async throws -> AsyncThrowingStream<HerdrEvent, any Error>

    // MARK: - 型別化操作:對話紀錄的追蹤讀取、預覽、subagent、workflow、委派(#595 第二批 C)

    /// 讀游標之後新增的完整行(`catchUp` 為真時從游標分段接著讀、落後多少都不回報落後太多);路徑與游標已驗證。
    /// 檔案被換掉回 `.shrank`;檔案不在或讀不了丟 `TranscriptReadError`。
    func readTranscriptTail(path: String, from cursor: Int, limit: Int, catchUp: Bool) async throws -> TranscriptTailRead

    /// 列表預覽:每個聊天對話紀錄的檔尾原始內容(key 對應 `PreviewRequest.key`);沒有檔案或讀不到的聊天可以不在結果裡。
    /// HTTPS 要主機服務 0.7.0 起(`HostServiceFeature.transcriptPreviewsAndDelegations`)。
    func readTranscriptPreviews(_ requests: [PreviewRequest]) async throws -> [String: TranscriptPreviewBody]

    /// 呼叫 `callID` 啟動的 subagent 的對話紀錄路徑(`toolUseId` 完全相等;還沒有丟 `.absent`,不只一個丟 `.changed`)。
    func locateSubagent(sessionFolder: String, callID: String) async throws -> String

    /// workflow 進度:run 檔只在結束時寫,所以有 run 檔讀 run 檔,否則讀 journal;checksum 與 `knownChecksum` 相同回 `.unchanged`。
    func readWorkflow(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> WorkflowRead

    /// 父對話紀錄中指名這個委派(呼叫 id 或 agent id)的行。
    func readDelegationLines(path: String, callID: String, agentID: String, knownChecksum: String?) async throws -> DelegationRead

    /// 開始快速偵測斷線(聊天畫面可見時;每次開始對應一次結束)。
    func beginQuickDisconnectDetection() async

    /// 結束一次 `beginQuickDisconnectDetection()`。
    func endQuickDisconnectDetection() async

    /// 使用者明確重試(#831):取消過 Tailscale 重新驗證的連線,下一個操作才再撥號、再叫出驗證。
    /// 取消後到這之前,其他功能的操作一律以 `SSHConnectionError.tailscaleCheckCancelled` 結束。
    func allowTailscaleCheckRetry() async
}

extension HostConnection {
    public func openTranscript(_ location: TranscriptLocation, lines: Int, maxBytes: Int) async throws -> TranscriptOpening {
        let file = try await locateTranscript(location)
        let chunk = try await readTranscriptWindow(path: file.path, end: file.size, lines: lines, maxBytes: maxBytes)
        return TranscriptOpening(file: file, chunk: chunk)
    }
}

extension HostConnection {
    public func beginQuickDisconnectDetection() async {}
    public func endQuickDisconnectDetection() async {}
    public func allowTailscaleCheckRetry() async {}
}

extension HostConnection {
    /// SSH 等沒有裝置權限的連線方式一律可寫入。
    public func isReadOnlyDevice() async throws -> Bool { false }

    public func hostServiceVersion() async throws -> String? { nil }

    public func hostServiceID() async throws -> String? { nil }

    /// herdr 不認得比對欄位：SSH 主機的對象由送出前重讀的 snapshot 確認。
    public func checksSendExpectations() async -> Bool { false }

    /// 沒有主機服務的連線不認得送出識別碼。
    public func supportsIdempotentSend() async -> Bool { false }

    public func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { nil }
}

/// 包住另一個主機連線、把每個操作轉給它的連線(測試與 UI 測試的替身用):只覆寫需要改的操作。
public protocol ForwardingHostConnection: HostConnection {
    var base: any HostConnection { get }
}

extension ForwardingHostConnection {
    public func followTranscript(path: String, from cursor: Int, pace: TranscriptFollowPace) async -> AsyncThrowingStream<TranscriptFollowEvent, any Error> {
        await base.followTranscript(path: path, from: cursor, pace: pace)
    }
    public func stopFollowingTranscript(path: String) async { await base.stopFollowingTranscript(path: path) }
    public func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool, userOpened: Bool) async throws -> PaneTerminalConnection {
        try await base.openPaneTerminal(target: target, columns: columns, rows: rows, takeover: takeover, userOpened: userOpened)
    }
    public func disconnect() async { await base.disconnect() }
    public nonisolated func attachDialEvents(_ sink: (@Sendable (DialEvent) -> Void)?) { base.attachDialEvents(sink) }
    public func isReadOnlyDevice() async throws -> Bool { try await base.isReadOnlyDevice() }
    public func hostServiceVersion() async throws -> String? { try await base.hostServiceVersion() }
    public func hostServiceID() async throws -> String? { try await base.hostServiceID() }
    public func checksSendExpectations() async -> Bool { await base.checksSendExpectations() }
    public func supportsIdempotentSend() async -> Bool { await base.supportsIdempotentSend() }
    public func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { await base.hostAdvertises(feature) }
    public func beginQuickDisconnectDetection() async { await base.beginQuickDisconnectDetection() }
    public func endQuickDisconnectDetection() async { await base.endQuickDisconnectDetection() }
    public func allowTailscaleCheckRetry() async { await base.allowTailscaleCheckRetry() }

    public func readSnapshot() async throws -> HostSnapshot { try await base.readSnapshot() }
    public func sendKeys(paneID: String, keys: [String], expecting: SendExpectation) async throws {
        try await base.sendKeys(paneID: paneID, keys: keys, expecting: expecting)
    }
    public func sendText(paneID: String, text: String, expecting: SendExpectation) async throws {
        try await base.sendText(paneID: paneID, text: text, expecting: expecting)
    }
    public func readPaneScreen(paneID: String, lines: Int, format: PaneReadFormat) async throws -> String {
        try await base.readPaneScreen(paneID: paneID, lines: lines, format: format)
    }
    public func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile { try await base.locateTranscript(location) }
    public func readTranscriptWindow(path: String, end: Int, lines: Int, maxBytes: Int) async throws -> TranscriptChunk {
        try await base.readTranscriptWindow(path: path, end: end, lines: lines, maxBytes: maxBytes)
    }
    public func openTranscript(_ location: TranscriptLocation, lines: Int, maxBytes: Int) async throws -> TranscriptOpening {
        try await base.openTranscript(location, lines: lines, maxBytes: maxBytes)
    }
    public func herdrVersion() async throws -> String { try await base.herdrVersion() }
    public func listIntegrations() async throws -> [AgentIntegration] { try await base.listIntegrations() }
    public func reportPresence(paneID: String, model: String?, seq: UInt64) async throws {
        try await base.reportPresence(paneID: paneID, model: model, seq: seq)
    }
    public func agentControls(paneID: String, source: AgentControlSource) async throws -> ReportedAgentControls {
        try await base.agentControls(paneID: paneID, source: source)
    }
    public func paneScreenState(paneID: String, want: [ScreenStateItem]) async throws -> ReportedScreenState {
        try await base.paneScreenState(paneID: paneID, want: want)
    }
    public func switchAgentControl(
        paneID: String, control: AgentControlKind, value: String, expecting: SendExpectation, source: AgentControlSource
    ) async throws -> AgentControlSwitchResult {
        try await base.switchAgentControl(paneID: paneID, control: control, value: value, expecting: expecting, source: source)
    }
    public func stopAgent(paneID: String, target: AgentStopTarget, expecting: SendExpectation) async throws -> AgentStopReport {
        try await base.stopAgent(paneID: paneID, target: target, expecting: expecting)
    }
    public func backgroundAgents(paneID: String) async throws -> BackgroundAgentList { try await base.backgroundAgents(paneID: paneID) }
    public func renameWorkspace(_ workspaceID: String, to label: String) async throws { try await base.renameWorkspace(workspaceID, to: label) }
    public func renameTab(_ tabID: String, to label: String) async throws { try await base.renameTab(tabID, to: label) }
    public func closeTab(_ tabID: String) async throws { try await base.closeTab(tabID) }
    public func closeWorkspace(_ workspaceID: String) async throws { try await base.closeWorkspace(workspaceID) }
    public func createWorktree(from workspaceID: String, branch: String) async throws -> CreatedWorkspace {
        try await base.createWorktree(from: workspaceID, branch: branch)
    }
    public func createWorkspace(cwd: String, label: String?) async throws -> NewWorkspace { try await base.createWorkspace(cwd: cwd, label: label) }
    public func createTab(in workspaceID: String, label: String?) async throws -> CreatedTab { try await base.createTab(in: workspaceID, label: label) }
    public func startAgent(_ request: AgentStartRequest) async throws -> Bool { try await base.startAgent(request) }
    public func agentLaunchState(target: String) async throws -> AgentLaunchState { try await base.agentLaunchState(target: target) }
    public func listSessions(cwd: String, agent: String) async throws -> [ResumableSession] { try await base.listSessions(cwd: cwd, agent: agent) }
    public func listAllSessions() async throws -> HostSessionListing { try await base.listAllSessions() }
    public func launchOptions(kind: String) async throws -> AgentLaunchOptions { try await base.launchOptions(kind: kind) }
    public func sendPrompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply {
        try await base.sendPrompt(target: target, text: text, wait: wait, expecting: expecting)
    }
    public func waitForAgent(target: String, until: [AgentStatus], timeout: Duration) async throws -> Bool {
        try await base.waitForAgent(target: target, until: until, timeout: timeout)
    }
    public func subscribeToEvents(_ subscriptions: [EventSubscription]) async throws -> AsyncThrowingStream<HerdrEvent, any Error> {
        try await base.subscribeToEvents(subscriptions)
    }
    public func readTranscriptTail(path: String, from cursor: Int, limit: Int, catchUp: Bool) async throws -> TranscriptTailRead {
        try await base.readTranscriptTail(path: path, from: cursor, limit: limit, catchUp: catchUp)
    }
    public func readTranscriptPreviews(_ requests: [PreviewRequest]) async throws -> [String: TranscriptPreviewBody] {
        try await base.readTranscriptPreviews(requests)
    }
    public func locateSubagent(sessionFolder: String, callID: String) async throws -> String {
        try await base.locateSubagent(sessionFolder: sessionFolder, callID: callID)
    }
    public func readWorkflow(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> WorkflowRead {
        try await base.readWorkflow(sessionFolder: sessionFolder, runID: runID, knownChecksum: knownChecksum)
    }
    public func readDelegationLines(path: String, callID: String, agentID: String, knownChecksum: String?) async throws -> DelegationRead {
        try await base.readDelegationLines(path: path, callID: callID, agentID: agentID, knownChecksum: knownChecksum)
    }
}

/// 建立 workspace 的結果:workspace 與 root pane,加上 root pane 所在的 tab(主機沒回報時為 `nil`,例如 HTTPS 主機服務)。
public struct NewWorkspace: Sendable, Equatable {
    public var workspace: CreatedWorkspace
    public var rootTabID: String?

    public init(workspace: CreatedWorkspace, rootTabID: String? = nil) {
        self.workspace = workspace
        self.rootTabID = rootTabID
    }
}

/// 啟動 agent 的請求(見 `HerdrClient.startAgent`)。
public struct AgentStartRequest: Sendable, Equatable {
    public var name: String
    public var kind: String
    public var paneID: String
    /// 交給 agent 的參數(CLI 的 `--` 之後)。
    public var arguments: [String]
    public var resumeSession: String?
    /// herdr 等 agent 就緒的時間;我方期限再加 60 秒(見 `HerdrClient.startDeadline(timeout:)`)。
    public var timeout: Duration
    /// 送出識別碼(#892):重送同一次啟動時沿用,主機服務不會再啟動一次。
    public var idempotencyKey: String?
    /// 啟動時指定的模型與推理強度(purrdr.host#413);`nil` = 沿用 Agent 自己的預設,不送欄位。
    public var model: String?
    public var effort: String?

    public init(
        name: String, kind: String, paneID: String, arguments: [String], resumeSession: String? = nil, timeout: Duration,
        idempotencyKey: String? = nil, model: String? = nil, effort: String? = nil
    ) {
        self.model = model
        self.effort = effort
        self.name = name
        self.kind = kind
        self.paneID = paneID
        self.arguments = arguments
        self.resumeSession = resumeSession
        self.timeout = timeout
        self.idempotencyKey = idempotencyKey
    }
}

extension HostConnection {
    public func stopFollowingTranscript(path: String) async {}
}
