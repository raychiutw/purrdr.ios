import Foundation
import PurrdrCore

/// HTTPS 的型別化主機操作(ADR-0015):直接對應主機服務協定訊息，不組成 herdr／SSH 腳本的位元組格式。
/// 錯誤是核心的 `HostServiceError`、`TranscriptReadError`。
extension HTTPSHostConnection {
    public func readSnapshot() async throws -> HostSnapshot {
        try await withDeadline(HostCommandDeadline.standard) {
            let welcome = try await self.hostServiceInfo()
            let session = try await self.liveSession()
            let reply: HostServiceProtocol.ServerMessage
            do {
                reply = try await self.send(on: session, { .agentsList(.init(requestId: $0)) }, herdrMethod: "session.snapshot")
            } catch HostServiceError.herdrUnavailable(let reason) {
                await self.noteHerdr(reason, from: session)
                throw HostServiceError.herdrUnavailable(reason)
            }
            guard case .agentsListResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
            // 有其他對話來源時 herdr 沒好不是錯誤:清單照回、附上 `herdr_state`(purrdr.host#ADR-0042)。
            // 要不要先準備 herdr 由呼叫端看 `HostSnapshot.blockingHerdrUnreadiness`(`HerdrClient.snapshot()`)。
            await self.noteHerdr(result.herdrState.flatMap(HerdrUnreadiness.init), from: session)
            await self.noteHerdrList(result.herdr, from: session)
            let version = await self.knownHerdrVersion ?? ""
            let shellActivityEnabled = HostServiceFeature.shellActivity.isAdvertised(in: welcome.features)
            return Self.snapshot(from: result, version: version, shellActivityEnabled: shellActivityEnabled)
        }
    }

    /// 標準期限內執行並記耗時(#713;名稱 `https.request <method>`,沒接出口時只執行)。
    private func timed<T: Sendable>(_ method: String, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await OperationTimer.measure("https.request \(method)", sink: timingSink.current) {
            try await withDeadline(HostCommandDeadline.standard, body)
        }
    }

    public func sendKeys(paneID: String, keys: [String], expecting: SendExpectation) async throws {
        let expectedSession = await checkedExpectation(expecting).session
        try await timed("pane.send_keys") {
            let reply = try await self.send(
                on: self.liveSession(),
                { .paneSendKeys(.init(requestId: $0, paneId: paneID, keys: keys, expectedSession: expectedSession)) },
                herdrMethod: "pane.send_keys")
            guard case .paneSendKeysResult = reply else { throw HostServiceError.unexpectedResponse }
        }
    }

    public func sendText(paneID: String, text: String, expecting: SendExpectation) async throws {
        let expectedSession = await checkedExpectation(expecting).session
        try await timed("pane.send_text") {
            let reply = try await self.send(
                on: self.liveSession(),
                { .paneSendText(.init(requestId: $0, paneId: paneID, text: text, expectedSession: expectedSession)) },
                herdrMethod: "pane.send_text")
            guard case .paneSendTextResult = reply else { throw HostServiceError.unexpectedResponse }
        }
    }

    public func readPaneScreen(paneID: String, lines: Int, format: PaneReadFormat) async throws -> String {
        try await requireHostService(.paneRead)
        let wireFormat: HostServiceProtocol.PaneReadFormat? = format == .ansi ? .ansi : nil
        return try await timed("pane.read") {
            let reply = try await self.send(
                on: self.liveSession(),
                { .paneRead(.init(requestId: $0, paneId: paneID, source: format == .unwrappedText ? .recentUnwrapped : .visible, format: wireFormat, lines: lines)) },
                herdrMethod: "pane.read")
            guard case .paneReadResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
            return result.text
        }
    }

    public func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile {
        guard location.isSafe else { throw TranscriptReadError.invalidReference }
        let result = try await withDeadline(HostCommandDeadline.standard) {
            try await self.locateResult(location.sessionReference, header: location.locator.readsHeader)
        }
        return try TranscriptReader.locatedFile(lines: [result.path, String(result.size)] + (result.header ?? []), for: location)
    }

    public func readTranscriptWindow(path: String, end: Int, lines: Int, maxBytes: Int) async throws -> TranscriptChunk {
        guard TranscriptReader.isValidPath(path), end >= 0, lines > 0 else { throw TranscriptReadError.invalidReference }
        let installed = maxBytes > 0 ? ((try? await hostServiceVersion()) ?? nil) : nil
        let limit: Int? = HostServiceRequirement.isSatisfied(by: installed) ? maxBytes : nil
        // 重新連線後路徑要重新定位才讀得到。
        let result = try await relocatingIfNeeded(path: path) {
            try await withDeadline(HostCommandDeadline.maximumRead) {
                let reply = try await self.send { .transcriptWindow(.init(requestId: $0, path: path, end: end, lines: lines, maxBytes: limit)) }
                guard case .transcriptWindowResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
                return result
            }
        }
        guard result.start <= result.end, result.end <= end else { throw TranscriptReadError.changed }
        // 回應範圍與每行原始長度加總不合 → 讀取中檔案變了，重試(與 SSH 腳本輸出的檢查相同)。
        guard result.records.reduce(0, { $0 + $1.length + 1 }) == result.end - result.start else { throw TranscriptReadError.changed }
        return TranscriptChunk(start: result.start, end: result.end, lines: result.records.map(\.text))
    }

    // MARK: - herdr 的結構與 Agent 操作(#595 第二批)

    /// herdr 版本(空字串是不知道)。還沒好、或版本不明且這次握手後還沒讀過清單時,讀一次 Agent 列表:沒好會丟出目前的原因,好了會帶回版本。
    public func herdrVersion() async throws -> String {
        try await withDeadline(HostCommandDeadline.standard) {
            _ = try await self.hostServiceInfo()
            let isReady = await self.herdrReadiness == nil
            let needsVersion = await self.needsHerdrVersionRead
            if !isReady || needsVersion { try await self.readHerdrVersionOnce() }
            return await self.knownHerdrVersion ?? ""
        }
    }

    public func listIntegrations() async throws -> [AgentIntegration] {
        throw HostServiceError.unsupported("integration.list")
    }

    public func reportPresence(paneID: String, model: String?, seq: UInt64) async throws {
        try await reportPanePresence(paneID: paneID, model: model, seq: seq)
    }

    public func agentLaunchState(target: String) async throws -> AgentLaunchState {
        throw HostServiceError.unsupported("agent.get")
    }

    public func waitForAgent(target: String, until: [AgentStatus], timeout: Duration) async throws -> Bool {
        throw HostServiceError.unsupported("agent.wait")
    }

    public func renameWorkspace(_ workspaceID: String, to label: String) async throws {
        let reply = try await performChange(.workspaceRename) { .workspaceRename(.init(requestId: $0, workspaceId: workspaceID, label: label)) }
        guard case .workspaceRenameResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func renameTab(_ tabID: String, to label: String) async throws {
        let reply = try await performChange(.tabRename) { .tabRename(.init(requestId: $0, tabId: tabID, label: label)) }
        guard case .tabRenameResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func closeTab(_ tabID: String) async throws {
        let reply = try await performChange(.tabClose) { .tabClose(.init(requestId: $0, tabId: tabID)) }
        guard case .tabCloseResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func closeWorkspace(_ workspaceID: String) async throws {
        let reply = try await performChange(.workspaceClose) { .workspaceClose(.init(requestId: $0, workspaceId: workspaceID)) }
        guard case .workspaceCloseResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func createWorktree(from workspaceID: String, branch: String) async throws -> CreatedWorkspace {
        let reply = try await performChange(.worktreeCreate) { .worktreeCreate(.init(requestId: $0, workspaceId: workspaceID, branch: branch)) }
        guard case .worktreeCreateResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return CreatedWorkspace(workspaceID: result.workspaceId, rootPaneID: result.rootPaneId)
    }

    public func createWorkspace(cwd: String, label: String?) async throws -> NewWorkspace {
        let reply = try await perform(.workspaceCreate, deadline: HerdrClient.createDeadline) {
            .workspaceCreate(.init(requestId: $0, cwd: cwd, label: label))
        }
        guard case .workspaceCreateResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        // 主機服務的結果沒有 tab id:呼叫端略過為新 tab 命名。
        return NewWorkspace(workspace: CreatedWorkspace(workspaceID: result.workspaceId, rootPaneID: result.rootPaneId), rootTabID: nil)
    }

    public func createTab(in workspaceID: String, label: String?) async throws -> CreatedTab {
        let reply = try await perform(.tabCreate, deadline: HerdrClient.createDeadline) {
            .tabCreate(.init(requestId: $0, workspaceId: workspaceID, label: label))
        }
        guard case .tabCreateResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return CreatedTab(workspaceID: workspaceID, tabID: result.tabId, rootPaneID: result.rootPaneId)
    }

    public func startAgent(_ request: AgentStartRequest) async throws -> Bool {
        let fields = try HerdrMethod.startFields(kind: request.kind, arguments: request.arguments, method: HerdrMethod.agentStart.rawValue)
        // 0.19.0 以前的主機服務不認得 `args`:送出前說明要更新,不讓它回看不懂的錯誤。
        if !fields.args.isEmpty { try await requireHostService(.agentStartArguments) }
        let timeoutMs = Self.milliseconds(request.timeout)
        if request.model != nil || request.effort != nil { try await requireAdvertised(.agentLaunchOptions) }
        let reply = try await perform(.agentStart, deadline: HerdrClient.startDeadline(timeout: request.timeout)) {
            .agentStart(.init(
                requestId: $0, paneId: request.paneID, name: request.name, kind: request.kind, permissionMode: fields.mode,
                args: fields.args.isEmpty ? nil : fields.args, resumeSession: request.resumeSession, model: request.model, effort: request.effort, timeoutMs: timeoutMs,
                idempotencyKey: request.idempotencyKey))
        }
        guard case .agentStartResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return !result.launchPending
    }

    public func listSessions(cwd: String, agent: String) async throws -> [ResumableSession] {
        guard let kind = HostServiceProtocol.ResumableAgentKind(rawValue: agent) else {
            throw HostServiceError.unsupported(HerdrMethod.sessionsList.rawValue)
        }
        let reply = try await perform(.sessionsList) { .sessionsList(.init(requestId: $0, cwd: cwd, agentKind: kind)) }
        guard case .sessionsListResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.sessions.map { entry in
            ResumableSession(
                id: entry.id, modified: try? Date(entry.modified, strategy: .iso8601),
                summary: entry.summary.flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    public func listAllSessions() async throws -> HostSessionListing {
        try await requireAdvertised(.sessionsListAll)
        let reply = try await exchange(feature: "sessions.list") { .sessionsList(.init(requestId: $0)) }
        guard case .sessionsListResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        let sessions = result.sessions.map { entry in
            ResumableSession(
                id: entry.id, modified: try? Date(entry.modified, strategy: .iso8601), summary: entry.summary.flatMap { $0.isEmpty ? nil : $0 },
                agentKind: entry.agentKind?.rawValue, cwd: entry.cwd)
        }
        return HostSessionListing(sessions: sessions, runningUnknown: result.runningUnknown == true)
    }

    public func launchOptions(kind: String) async throws -> AgentLaunchOptions {
        try await requireAdvertised(.agentLaunchOptions)
        let reply = try await exchange(feature: "agent.launch_options") { .agentLaunchOptions(.init(requestId: $0, kind: kind)) }
        guard case .agentLaunchOptionsResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        // 不認得的 support 值一律當不支援,不猜。
        guard result.support == "supported" else { return .unsupported(kind: kind) }
        return AgentLaunchOptions(
            kind: result.kind,
            models: result.models.map { model in
                .init(
                    value: model.value, display: model.display, defaultEffort: model.defaultEffort,
                    efforts: model.effortOptions.map { .init(value: $0.value, display: $0.display, badge: $0.badge) })
            },
            defaultModel: result.defaultModel, resumeAllowsModel: result.resume.model, resumeAllowsEffort: result.resume.effort,
            effortMayBeIgnored: result.effortMayBeIgnored)
    }

    /// 主機沒宣告 `feature`(`welcome.features`)就丟需要更新主機服務,不送出。
    func requireAdvertised(_ feature: HostServiceFeature) async throws {
        let welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
        guard feature.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(feature, installedVersion: welcome.hostServiceVersion)
        }
    }

    public func sendPrompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply {
        let expectedSession = await checkedExpectation(expecting).session
        let promptWait = wait.map { HostServiceProtocol.PromptWait(until: [.working, .blocked], timeoutMs: Self.milliseconds($0)) }
        // 送出識別碼(#892):主機先回 `request.accepted`(已送達)再回結果;重送同一個識別碼不會再交給 Agent。
        let submission = expecting.submission
        let reply = try await perform(.agentPrompt, deadline: HerdrClient.promptDeadline(wait: wait), onAccepted: submission?.onAccepted) {
            .agentPrompt(.init(
                requestId: $0, paneId: target, text: text, wait: promptWait, expectedSession: expectedSession,
                idempotencyKey: submission?.idempotencyKey))
        }
        guard case .agentPromptResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        // 主機說可能寫進去了但無法證明(其他來源的對話):與「寫出後沒回覆」同一種結果,呼叫端不自動重送。
        switch result.outcome {
        case .unproven, .unrecognized: throw HostRequestOutcomeUnknown(cause: HostActionUnproven())
        case .confirmed, .accepted, nil: break
        }
        return PromptReply(
            writtenOnly: result.delivery == "written_to_pty", submitConfirmed: result.submitConfirmed, enterSent: result.enterSent)
    }

    /// 送出一個 herdr method 對應的主機服務訊息:先檢查版本門檻(送出前),再在期限內握手並送出。
    private func perform(
        _ method: HerdrMethod, deadline: Duration = HostCommandDeadline.standard, onAccepted: (@Sendable () -> Void)? = nil,
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        if let feature = method.requiredFeature { try await requireHostService(feature) }
        // 新增聊天／續接與關閉會用到的請求記下耗時(#689;與 SSH 的 `timedMethods` 同一組,名稱 `https.request <method>`)。
        let sink = Self.timedMethods.contains(method.rawValue) ? timingSink.current : nil
        return try await OperationTimer.measure("https.request \(method.rawValue)", sink: sink) {
            try await withDeadline(deadline) {
                _ = try await self.hostServiceInfo()
                return try await self.send(on: self.liveSession(), make, herdrMethod: method.rawValue, onAccepted: onAccepted)
            }
        }
    }

    /// 改名、關閉、建立 worktree(#1735):和 `perform` 一樣,另外分出「確定沒有寫出」(`HostRequestNotSent`)
    /// 與「寫出後沒收到回覆」(`HostRequestOutcomeUnknown`,含主機重啟前沒做完的 `request_interrupted`);主機明確的拒絕照原因丟。
    /// 不自動重送。
    private func performChange(
        _ method: HerdrMethod, _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        do {
            if let feature = method.requiredFeature { try await requireHostService(feature) }
        } catch HostServiceError.hostServiceUpdateRequired(let feature, let installed) {
            // 版本不足本身就說明了沒有送出與下一步,照原本的錯誤丟。
            throw HostServiceError.hostServiceUpdateRequired(feature, installedVersion: installed)
        } catch let error where !(error is CancellationError) {
            throw HostRequestNotSent(cause: error)
        }
        let sink = Self.timedMethods.contains(method.rawValue) ? timingSink.current : nil
        return try await OperationTimer.measure("https.request \(method.rawValue)", sink: sink) {
            let reply: HostServiceProtocol.ServerMessage
            do {
                reply = try await sendConfirmingOutcomeKeepingErrors(deadline: HostCommandDeadline.standard, make)
            } catch let error where !(error is HostRequestOutcomeUnknown || error is CancellationError) {
                throw HostRequestNotSent(cause: error)
            }
            guard case .errorMessage(let message) = reply else { return reply }
            let failure = Self.error(for: message, herdrMethod: method.rawValue)
            if message.code == .requestInterrupted { throw HostRequestOutcomeUnknown(cause: failure) }
            throw failure
        }
    }

    /// 記耗時的請求:只記關鍵操作;快照輪詢這類頻繁的讀取不記。
    static let timedMethods: Set<String> = ["workspace.create", "tab.create", "agent.start", "agent.get", "agent.prompt", "pane.send_keys", "pane.send_text", "pane.read", "tab.close", "workspace.close"]

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    // MARK: - 對話紀錄的追蹤讀取、預覽、subagent、workflow、委派(#595 第二批 C)

    public func readTranscriptTail(path: String, from cursor: Int, limit: Int, catchUp: Bool) async throws -> TranscriptTailRead {
        guard TranscriptReader.isValidPath(path), cursor >= 0, limit > 0 else { throw TranscriptReadError.invalidReference }
        // 主機服務(#173 起)落後超過上限時從游標分段送出，與 SSH 的分段接著讀相同;行從推送累積的緩衝回答，不必依上限放寬期限。
        let answer: TailAnswer
        do {
            // 重新連線後路徑要重新定位才讀得到。
            answer = try await relocatingIfNeeded(path: path) {
                try await withDeadline(HostCommandDeadline.standard) { try await self.tail(path: path, from: cursor, limit: limit) }
            }
        } catch TranscriptReadError.replaced(let size) {
            // 主機服務回報檔案被換掉：與 SSH 的「變小」同樣是真正的斷層。
            return TranscriptTailRead(tail: .shrank(size: size), size: size)
        }
        return try TranscriptReader.interpretTail(size: answer.size, cursor: cursor, limit: limit, catchUp: catchUp) {
            (answer.records.map(\.text), answer.records.reduce(0) { $0 + $1.length + 1 })
        }
    }

    public func readTranscriptPreviews(_ requests: [PreviewRequest]) async throws -> [String: TranscriptPreviewBody] {
        try await previewBodies(requests)
    }

    public func locateSubagent(sessionFolder: String, callID: String) async throws -> String {
        let path = try await subagentPath(sessionFolder: sessionFolder, callID: callID)
        // 路徑不合規格視同找不到(與 SSH 腳本輸出經 `TranscriptReader` 檢查後的結果相同)。
        guard TranscriptReader.isValidPath(path) else { throw TranscriptReadError.absent }
        return path
    }

    public func readWorkflow(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> WorkflowRead {
        try await workflow(sessionFolder: sessionFolder, runID: runID, knownChecksum: knownChecksum)
    }

    public func readDelegationLines(path: String, callID: String, agentID: String, knownChecksum: String?) async throws -> DelegationRead {
        try await delegation(path: path, callID: callID, agentID: agentID, knownChecksum: knownChecksum)
    }

    // MARK: - 輔助

    /// 主機會比對時才帶比對欄位(與 `HerdrClient` 相同)。
    private func checkedExpectation(_ expectation: SendExpectation) async -> SendExpectation {
        guard !expectation.isEmpty else { return .none }
        // 帶送出識別碼的請求每次重送內容都要相同(主機服務比對整則訊息),不依當下連不連得上決定帶不帶;
        // 認得識別碼的主機服務(最低需求以上)都會比對。
        if expectation.submission != nil { return expectation }
        guard await checksSendExpectations() else { return .none }
        return expectation
    }

    /// 不認得的種類當一般聊天。
    private static func botKind(_ kind: HostServiceProtocol.AgentChatKind?) -> BotChatKind? {
        switch kind {
        case .bot: .bot
        case .botGroup: .botGroup
        case .unrecognized, nil: nil
        }
    }

    /// - Parameter shellActivityEnabled: `welcome.features` 有 `shell_activity`(#1011);沒宣告時忽略 `panes[].shell_activity`。
    static func snapshot(from result: HostServiceProtocol.AgentsListResult, version: String, shellActivityEnabled: Bool = false) -> HostSnapshot {
        func nonEmpty(_ value: String?) -> String? { value.flatMap { $0.isEmpty ? nil : $0 } }
        let labels = Dictionary(result.workspaces.map { ($0.workspaceId, $0.label) }, uniquingKeysWith: { first, _ in first })
        // 主機服務沒回編號:以陣列順序(同 herdr)當編號,列表才排得出順序。
        var tabNumbers: [String: Int] = [:]
        var snapshot = HostSnapshot(
            version: version,
            workspaces: result.workspaces.enumerated().map { index, workspace in
                Workspace(id: workspace.workspaceId, number: index + 1, label: nonEmpty(workspace.label))
            },
            agents: result.agents.map { agent in
                Agent(
                    paneID: agent.paneId, workspaceID: nonEmpty(agent.workspaceId), kind: agent.agent ?? "",
                    status: AgentStatus(rawValue: agent.status.rawValue) ?? .unknown,
                    terminalTitle: nonEmpty(agent.title), titleIsDefault: agent.titleIsDefault, userTitle: nonEmpty(agent.sessionTitle), workspaceLabel: nonEmpty(labels[agent.workspaceId]), cwd: nonEmpty(agent.cwd),
                    session: agent.session.map { AgentSessionReference(kind: $0.kind, value: $0.value) }, tabID: nonEmpty(agent.tabId),
                    conversationReference: nonEmpty(agent.conversation),
                    source: agent.source.map { id in
                        ConversationSource(
                            id: id,
                            name: nonEmpty(agent.sourceName) ?? id,
                            capabilities: Set((agent.capabilities ?? []).compactMap { ConversationCapability(rawValue: $0.rawValue) }),
                            groupName: nonEmpty(agent.groupName))
                    },
                    botKind: botKind(agent.chatKind))
            },
            // 0.17.0 起一律帶 tabs、panes、layouts;更舊的主機服務沒有,tabs、panes 留空、layouts 為 nil(與 SSH 的「沒回報」相同)。
            tabs: (result.tabs ?? []).map { tab in
                tabNumbers[tab.workspaceId, default: 0] += 1
                return Tab(id: tab.tabId, workspaceID: tab.workspaceId, number: tabNumbers[tab.workspaceId] ?? 0, label: nonEmpty(tab.label))
            },
            panes: (result.panes ?? []).map { pane in
                Pane(
                    id: pane.paneId, workspaceID: pane.workspaceId, tabID: pane.tabId, agentKind: nonEmpty(pane.agent),
                    cwd: nonEmpty(pane.cwd), terminalTitle: nonEmpty(pane.terminalTitleStripped) ?? nonEmpty(pane.terminalTitle),
                    shellActivity: shellActivityEnabled ? Self.shellActivity(pane.shellActivity) : nil)
            },
            layouts: result.layouts.map { layouts in
                layouts.map { layout in
                    TabLayout(
                        workspaceID: layout.workspaceId, tabID: layout.tabId, zoomed: layout.zoomed, focusedPaneID: nonEmpty(layout.focusedPaneId),
                        panes: layout.panes.map {
                            TabLayout.PaneRect(
                                paneID: $0.paneId, rect: GridRect(x: $0.rect.x, y: $0.rect.y, width: $0.rect.width, height: $0.rect.height))
                        })
                }
            })
        snapshot.herdrUnreadiness = result.herdrState.flatMap(HerdrUnreadiness.init)
        snapshot.agentSources = (result.agentSources ?? []).map { source in
            let state: AgentSourceStatus.State = switch source.state {
            case .available: .available
            case .notRunning: .notRunning
            case .reconnectRequired: .reconnectRequired
            case .unsupportedVersion: .unsupportedVersion
            case .unrecognized: .unknown
            }
            return AgentSourceStatus(id: source.id, name: source.name, state: state)
        }
        return snapshot
    }
}

extension HTTPSHostConnection {
    /// 主機服務的 shell 活動轉成領域值;省略與不認得的值是 `nil`(畫面不顯示)。
    static func shellActivity(_ wire: HostServiceProtocol.ShellActivity?) -> ShellActivity? {
        switch wire {
        case .idle: .idle
        case .working: .working
        case .unrecognized, nil: nil
        }
    }
}
