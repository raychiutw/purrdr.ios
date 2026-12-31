import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

/// Demo 的主機服務傳輸 adapter(#775):對 app 說主機服務協定，不連網。
///
/// 背後仍是 `DemoHost` 的範例狀態(像真的主機服務背後是 herdr);協定沒涵蓋的操作回 `demo_unsupported`，不退回別條路。
public struct DemoHostServiceTransport: HostServiceTransport {
    private let host: DemoHost

    public init(host: DemoHost) {
        self.host = host
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        try await host.ensureReachable()
        return DemoHostServiceSession(host: host)
    }

    public func allowTailscaleCheckRetry() async {
        await host.allowTailscaleCheckRetry()
    }
}

/// 一條 Demo 主機服務連線:收協定訊息、回協定訊息。
actor DemoHostServiceSession: WebSocketSession {
    static let hostServiceVersion = "0.29.1"
    private static let homeDirectory = "/Users/demo"
    /// 追蹤對話紀錄的檢查間隔(主機服務是檔案變動就推送)。
    private static let followInterval: Duration = .milliseconds(150)

    private let host: DemoHost
    private nonisolated let inbox: AsyncStream<WebSocketMessage>
    private let outbox: AsyncStream<WebSocketMessage>.Continuation
    private var eventStreams: [String: EventStream] = [:]
    private var transcriptFollows: [String: Task<Void, Never>] = [:]
    private var terminals: [String: Terminal] = [:]
    /// 開著的來源終端機(串流識別碼 → 狀態):打的字原樣回到畫面。
    private var sourceTerminals: [String: SourceTerminal] = [:]
    private struct SourceTerminal {
        var columns: Int
        var rows: Int
        /// 下一個畫面的序號。
        var seq = 1
        /// 電腦收回控制:改回它自己的尺寸,之後不理手機的 resize;接管(重新開啟)才排回手機尺寸。
        var isReclaimed = false
    }
    private var uploads: [String: Upload] = [:]
    /// 示範沒有回覆的 Workspace／Tab id(見 `noReplyName`)。
    private var unanswered: Set<String> = []
    private var folderUploads: [String: FolderUploadState] = [:]
    /// 開著的 Agent 請求訂閱(串流識別碼 → 轉送它的工作與在 `DemoAgentRequests` 的訂閱)。
    private var requestStreams: [String: (forwarding: Task<Void, Never>, subscription: UUID)] = [:]
    private var laterApproval: Task<Void, Never>?
    private var isClosed = false

    /// 進行中的上傳(內容不保存，收滿才回路徑)。
    private struct Upload {
        var size: Int
        var fileExtension: String?
        var received: Int
    }

    /// 進行中的資料夾上傳(`folder.upload.*`):size 與 received 以傳輸 bytes 計。
    private struct FolderUploadState {
        var folder: String
        var name: String
        var size: Int
        var transferSize: Int
        var received: Int
    }

    /// 開著的事件訂閱:herdr 的訂閱通道與轉送它的工作。
    private struct EventStream {
        var bridge: any ExecSession
        var forwarding: Task<Void, Never>
    }

    /// 開著的 Pane 終端機(串流識別碼是開啟請求的識別碼):Demo 的 shell 與轉送它輸出的工作。
    private struct Terminal {
        var control: any ExecSession
        var forwarding: Task<Void, Never>
    }

    init(host: DemoHost) {
        self.host = host
        (inbox, outbox) = AsyncStream<WebSocketMessage>.makeStream()
    }

    func send(_ text: String) async throws {
        guard !isClosed else { throw HostServiceError.connectionLost }
        guard let message = try? JSONDecoder().decode(HostServiceProtocol.ClientMessage.self, from: Data(text.utf8)) else {
            return reply(.errorMessage(.init(code: .invalidMessage, message: "invalid message")))
        }
        await handle(message)
    }

    nonisolated func receive() async throws -> WebSocketMessage {
        var iterator = inbox.makeAsyncIterator()
        return await iterator.next() ?? .closed(code: nil)
    }

    func sendPing() async throws {}

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        laterApproval?.cancel()
        for stream in eventStreams.values {
            stream.forwarding.cancel()
            await stream.bridge.close()
        }
        for follow in transcriptFollows.values { follow.cancel() }
        for terminal in terminals.values {
            terminal.forwarding.cancel()
            await terminal.control.close()
        }
        for (_, stream) in requestStreams {
            stream.forwarding.cancel()
            await host.agentRequests.unsubscribe(stream.subscription)
        }
        requestStreams = [:]
        eventStreams = [:]
        transcriptFollows = [:]
        terminals = [:]
        outbox.yield(.closed(code: 1000))
        outbox.finish()
    }

    // MARK: - 訊息

    private func handle(_ message: HostServiceProtocol.ClientMessage) async {
        switch message {
        case .hello(let hello):
            reply(.welcome(Self.welcome(
                for: hello, scenario: host.scenario, herdr: await host.protocolState.herdr, includesAgentSources: host.agentSource != nil)))
        case .herdrSetup(let request):
            await host.updateProtocolState { $0.herdr.setUp() }
            let herdr = await host.protocolState.herdr
            reply(.herdrSetupResult(.init(
                requestId: request.requestId, phase: herdr.phase, herdrState: herdr.readiness, failure: herdr.failure, detail: herdr.detail)))
        case .herdrUpdateCheck(let request):
            let herdr = await host.protocolState.herdr
            let byPurrdr = herdr.outdated?.byPurrdr ?? true
            reply(.herdrUpdateCheckResult(.init(
                requestId: request.requestId, installedVersion: herdr.installedVersion, runningVersion: herdr.runningVersion,
                latestVersion: DemoHerdr.newVersion, updateAvailable: herdr.installedVersion != DemoHerdr.newVersion,
                method: byPurrdr ? .byPurrdr : .homebrew, command: byPurrdr ? nil : "brew upgrade herdr")))
        case .herdrUpdate(let request):
            await host.updateProtocolState { $0.herdr.startUpdate() }
            let phase = await host.protocolState.herdr.updatePhase
            reply(.herdrUpdateResult(.init(requestId: request.requestId, phase: phase, fromVersion: DemoHerdr.oldVersion)))
        case .herdrUpdateStatus(let request):
            await host.updateProtocolState { $0.herdr.advanceUpdate() }
            let herdr = await host.protocolState.herdr
            reply(.herdrUpdateStatusResult(.init(
                requestId: request.requestId, phase: herdr.updatePhase,
                fromVersion: herdr.updatePhase == .idle ? nil : DemoHerdr.oldVersion,
                toVersion: herdr.updatePhase == .done ? DemoHerdr.newVersion : nil)))
        case .herdrSetupStatus(let request):
            await host.updateProtocolState { $0.herdr.advance() }
            let herdr = await host.protocolState.herdr
            reply(.herdrSetupStatusResult(.init(
                requestId: request.requestId, phase: herdr.phase, herdrState: herdr.readiness, failure: herdr.failure, detail: herdr.detail)))
        case .adeStatus(let request):
            let readiness = await host.protocolState.herdr.readiness
            let state: HostServiceProtocol.AdeState = switch readiness {
            case .ready: .available
            case .notRunning: .notRunning
            case .notInstalled: .notInstalled
            case .unknown, .unrecognized: .unknown
            }
            var ades = [HostServiceProtocol.Ade(
                id: "herdr", name: "herdr", state: state,
                version: state == .available || state == .notRunning ? await host.protocolState.herdr.runningVersion : nil)]
            if let source = host.agentSource {
                ades.append(.init(
                    id: "orca", name: "Orca", state: .init(rawValue: source.rawValue) ?? .unknown, version: "1.4.324",
                    creates: source == .available ? [.project, .bot, .botGroup] : nil))
            } else {
                ades.append(.init(id: "orca", name: "Orca", state: host.hasUnpairedOrca ? .notPaired : .notInstalled))
            }
            reply(.adeStatusResult(.init(requestId: request.requestId, ades: ades)))
        case .agentSourceProjects(let request):
            await replyIfSourceAvailable(request.requestId) {
                .agentSourceProjectsResult(.init(requestId: request.requestId, projects: await host.creationProjects()))
            }
        case .agentSourceCreateOptions(let request):
            await replyIfSourceAvailable(request.requestId) { .agentSourceCreateOptionsResult(await host.creationOptions(request)) }
        case .agentSourceAddProject(let request):
            await replyIfSourceAvailable(request.requestId) { .agentSourceAddProjectResult(await host.addCreationProject(request)) }
        case .agentSourceCreate(let request):
            reply(.requestAccepted(.init(requestId: request.requestId, idempotencyKey: request.idempotencyKey, repeated: false)))
            await replyIfSourceAvailable(request.requestId) { .agentSourceCreateResult(await host.create(request)) }
        case .agentsList(let request):
            let readiness = await host.protocolState.herdr.readiness
            guard readiness == .ready else {
                // 只靠其他來源的主機(#1716):herdr 沒好仍回清單。
                if let state = host.agentSource {
                    var result = Self.agentsList(from: [:], requestID: request.requestId)
                    Self.appendOrca(to: &result, state: state, isWorking: false, isWaiting: false)
                    Self.appendCreated(to: &result, chats: await host.creations.chats, state: state)
                    result.herdrState = readiness
                    return reply(.agentsListResult(result))
                }
                return reply(.errorMessage(.init(
                    requestId: request.requestId, code: .herdrUnavailable, message: "demo herdr not ready", herdrState: readiness)))
            }
            let isOrcaWorking = await host.isOrcaWorking
            let isOrcaWaiting = await host.agentRequests.isWaiting(paneID: DemoTranscripts.orca.paneID)
            let created = await host.creations.chats
            await answer(request.requestId, method: "session.snapshot", params: [:]) { result in
                guard let snapshot = result["snapshot"] as? [String: Any] else { return nil }
                var result = Self.agentsList(from: snapshot, requestID: request.requestId)
                if let state = host.agentSource {
                    Self.appendOrca(to: &result, state: state, isWorking: isOrcaWorking, isWaiting: isOrcaWaiting)
                    Self.appendCreated(to: &result, chats: created, state: state)
                }
                return .agentsListResult(result)
            }
        case .paneSendKeys(let request):
            await answer(request.requestId, method: "pane.send_keys", params: ["pane_id": request.paneId, "keys": request.keys]) { _ in
                .paneSendKeysResult(.init(requestId: request.requestId))
            }
        case .paneSendText(let request):
            await answer(request.requestId, method: "pane.send_text", params: ["pane_id": request.paneId, "text": request.text]) { _ in
                .paneSendTextResult(.init(requestId: request.requestId))
            }
        case .agentPrompt(let request) where [DemoTranscripts.orca.paneID, DemoTranscripts.groupMember.paneID].contains(request.paneId):
            await serve(request.requestId) {
                await (request.paneId == DemoTranscripts.orca.paneID ? host.promptOrca(request.text) : host.postToGroup(request.text))
                    ? .agentPromptResult(.init(requestId: request.requestId, outcome: .accepted))
                    : .errorMessage(.init(requestId: request.requestId, code: .agentSourceUnavailable, message: "demo source not running"))
            }
        case .agentPrompt(let request) where request.paneId.hasPrefix(DemoCreations.paneIDPrefix):
            await serve(request.requestId) {
                await host.promptCreated(request.text, paneID: request.paneId)
                    ? .agentPromptResult(.init(requestId: request.requestId, outcome: .accepted))
                    : .errorMessage(.init(requestId: request.requestId, code: .agentSourceUnavailable, message: "demo source not running"))
            }
        case .agentPrompt(let request):
            await host.agentRequests.openScenario(text: request.text, paneID: request.paneId)
            await answer(request.requestId, method: "agent.prompt", params: ["target": request.paneId, "text": request.text]) { _ in
                .agentPromptResult(.init(requestId: request.requestId))
            }
        case .paneRead(let request):
            let format = request.format == .ansi ? "ansi" : "text"
            await answer(request.requestId, method: "pane.read", params: ["pane_id": request.paneId, "format": format]) { result in
                guard let text = (result["read"] as? [String: Any])?["text"] as? String else { return nil }
                return .paneReadResult(.init(requestId: request.requestId, text: text, screen: text, truncated: false))
            }
        case .eventsSubscribe(let request):
            await subscribe(request)
        case .eventsUnsubscribe(let request):
            await unsubscribe(request)
        case .transcriptLocate(let request):
            await locate(request)
        case .transcriptWindow(let request):
            rejectRawTranscript(request.requestId)
        case .transcriptFollow(let request):
            rejectRawTranscript(request.requestId)
        case .transcriptUnfollow(let request):
            transcriptFollows.removeValue(forKey: request.streamId)?.cancel()
            reply(.transcriptUnfollowResult(.init(requestId: request.requestId)))
        case .transcriptPreviews(let request):
            rejectRawTranscript(request.requestId)
        case .conversationOpen(let request):
            await conversationOpen(request)
        case .conversationOlder(let request):
            await conversationOlder(request)
        case .conversationToolOutput(let request):
            // 只有 `-demoLongToolOutput` 的那則輸出有全文;其他來源與主機一樣當作不符。
            if request.source == DemoToolOutput.source,
               let page = ToolOutputPage.slice(of: DemoToolOutput.full, offset: request.offset ?? 0, maxBytes: request.maxBytes ?? ToolOutputLimits.maximumPageBytes) {
                reply(.conversationToolOutputResult(.init(
                    requestId: request.requestId, text: page.text, offset: page.offset, nextOffset: page.nextOffset, totalBytes: page.totalBytes)))
            } else {
                await fail(request.requestId, TranscriptReadError.invalidReference)
            }
        case .conversationClose(let request):
            transcriptFollows.removeValue(forKey: request.streamId)?.cancel()
            reply(.conversationCloseResult(.init(requestId: request.requestId)))
        case .conversationPreviews(let request):
            await conversationPreviews(request)
        case .conversationSubagent(let request):
            await conversationSubagent(request)
        case .conversationAway(let request):
            await conversationAway(request)
        case .transcriptSubagent(let request):
            await subagent(request)
        case .transcriptWorkflowRun(let request):
            await workflow(request)
        case .transcriptDelegation(let request):
            rejectRawTranscript(request.requestId)
        case .paneTerminalOpen(let request)
        where request.target == DemoTranscripts.orcaTerminalPaneID || request.target.hasPrefix(DemoCreations.paneIDPrefix):
            openSourceTerminal(request)
        case .paneTerminalOpen(let request):
            await openTerminal(request)
        case .paneTerminalInput(let request) where sourceTerminals[request.streamId] != nil:
            let typed = String(decoding: Data(base64Encoded: request.bytes) ?? Data(), as: UTF8.self)
            // 按 Tab 模擬「電腦收回控制」,讓人看得到接管。
            if typed == "\t" {
                reclaimSourceTerminal(request.streamId)
            } else {
                sendSourceFrame(Data(typed.replacingOccurrences(of: "\r", with: "\r\n").utf8), streamID: request.streamId)
            }
        case .paneTerminalClose(let request) where sourceTerminals[request.streamId] != nil:
            sourceTerminals[request.streamId] = nil
        case .paneTerminalResize(let request) where sourceTerminals[request.streamId] != nil:
            guard sourceTerminals[request.streamId]?.isReclaimed == false else { break }
            sourceTerminals[request.streamId]?.columns = request.columns
            sourceTerminals[request.streamId]?.rows = request.rows
            redrawSourceTerminal(request.streamId)
        case .paneTerminalInput(let request):
            await writeToTerminal(request.streamId, ["type": "terminal.input", "bytes": request.bytes])
        case .paneTerminalResize(let request):
            await writeToTerminal(request.streamId, ["type": "terminal.resize", "cols": request.columns, "rows": request.rows])
        case .paneTerminalScroll(let request):
            await writeToTerminal(request.streamId, ["type": "terminal.scroll", "direction": request.direction.rawValue, "lines": request.lines])
        case .paneTerminalClose(let request):
            await closeTerminal(request.streamId)
        case .fileStat(let request):
            await fileStat(request)
        case .fileRead(let request):
            await fileRead(request)
        case .gitStatus(let request):
            gitStatus(request)
        case .gitDiff(let request):
            await gitDiff(request)
        case .usageClaude(let request) where request.paneId != nil:
            await serve(request.requestId) {
                // 其他來源那段對話的帳號;群組成員演「判斷不出帳號」:空的週期,沒有帳號與擷取時間。
                .usageClaudeResult(.init(
                    requestId: request.requestId, installed: true,
                    capturedAt: request.paneId == DemoTranscripts.groupMember.paneID ? nil : Self.timestamp(-60),
                    periods: request.paneId == DemoTranscripts.groupMember.paneID ? [] : [
                        .init(kind: .fiveHour, usedPercentage: 12, resetsAt: Self.timestamp(4 * 3600)),
                        .init(kind: .week, usedPercentage: 33, resetsAt: Self.timestamp(2 * 86400)),
                    ]))
            }
        case .usageCodex(let request) where request.paneId != nil:
            await serve(request.requestId) {
                .usageCodexResult(.init(
                    requestId: request.requestId, capturedAt: Self.timestamp(-60),
                    periods: [.init(kind: .month, usedPercentage: 18, resetsAt: Self.timestamp(19 * 86400))]))
            }
        case .usageClaude(let request):
            await serve(request.requestId) {
                .usageClaudeResult(.init(
                    requestId: request.requestId, installed: true, capturedAt: Self.timestamp(-60),
                    periods: [.init(kind: .fiveHour, usedPercentage: 38, resetsAt: Self.timestamp(2 * 3600 + 13 * 60)),
                              .init(kind: .week, usedPercentage: 61, resetsAt: Self.timestamp(3 * 86400))]))
            }
        case .usageCodex(let request):
            await serve(request.requestId) {
                .usageCodexResult(.init(
                    requestId: request.requestId, capturedAt: Self.timestamp(-60),
                    periods: [.init(kind: .fiveHour, usedPercentage: 24, resetsAt: Self.timestamp(3 * 3600 + 40 * 60)),
                              .init(kind: .week, usedPercentage: 47, resetsAt: Self.timestamp(5 * 86400))]))
            }
        case .usageAntigravity(let request):
            await serve(request.requestId) {
                let isInstalled = await host.protocolState.antigravityUsageInstalled
                return .usageAntigravityResult(.init(
                    requestId: request.requestId, wrapperActive: isInstalled, antigravityFound: true,
                    capturedAt: isInstalled ? Self.timestamp(-60) : nil, periods: isInstalled ? Self.antigravityPeriods : [],
                    model: isInstalled ? "Gemini 4 Neon (Medium)" : nil))
            }
        case .antigravityUsageStatus(let request):
            await serve(request.requestId) {
                let isInstalled = await host.protocolState.antigravityUsageInstalled
                return .antigravityUsageStatusResult(.init(
                    requestId: request.requestId, wrapperActive: isInstalled, antigravityFound: true, supported: true))
            }
        case .antigravityUsageInstall(let request):
            await serve(request.requestId) {
                await host.updateProtocolState { $0.antigravityUsageInstalled = true }
                return .antigravityUsageInstallResult(.init(
                    requestId: request.requestId, wrapperActive: true, antigravityFound: true, supported: true))
            }
        case .antigravityUsageRemove(let request):
            await serve(request.requestId) {
                await host.updateProtocolState { $0.antigravityUsageInstalled = false }
                return .antigravityUsageRemoveResult(.init(
                    requestId: request.requestId, wrapperActive: false, antigravityFound: true, supported: true))
            }
        case .agentControls(let request):
            await serve(request.requestId) {
                .agentControlsResult(await host.agentControlsResult(requestID: request.requestId, paneID: request.paneId))
            }
        case .paneScreenState(let request):
            await serve(request.requestId) {
                .paneScreenStateResult(await host.paneScreenStateResult(requestID: request.requestId, paneID: request.paneId, want: request.want))
            }
        case .agentControlsSwitch(let request):
            await serve(request.requestId) { .agentControlsSwitchResult(await host.agentControlsSwitchResult(request)) }
        case .agentBackground(let request):
            await serve(request.requestId) { .agentBackgroundResult(await host.agentBackgroundResult(request)) }
        case .agentStop(let request):
            await serve(request.requestId) { .agentStopResult(await host.agentStopResult(request)) }
        case .usageSessionContext(let request):
            await serve(request.requestId) {
                return .usageSessionContextResult(.init(requestId: request.requestId, sessions: []))
            }
        case .themeReferenceStatus(let request):
            await serve(request.requestId) {
                .themeReferenceStatusResult(.init(requestId: request.requestId, installed: false))
            }
        case .themeReferenceRemove(let request):
            await serve(request.requestId) {
                .themeReferenceRemoveResult(.init(requestId: request.requestId, installed: false))
            }
        case .codexLauncherStatus(let request):
            await serve(request.requestId) {
                let isInstalled = await host.protocolState.codexLauncherInstalled
                return .codexLauncherStatusResult(.init(requestId: request.requestId, installed: isInstalled, supported: true))
            }
        case .codexLauncherInstall(let request):
            await serve(request.requestId) {
                await host.updateProtocolState { $0.codexLauncherInstalled = true }
                return .codexLauncherInstallResult(.init(requestId: request.requestId, installed: true, supported: true))
            }
        case .codexLauncherRemove(let request):
            await serve(request.requestId) {
                await host.updateProtocolState { $0.codexLauncherInstalled = false }
                return .codexLauncherRemoveResult(.init(requestId: request.requestId, installed: false, supported: true))
            }
        case .agentActivationStatus(let request):
            await serve(request.requestId) {
                .agentActivationStatusResult(.init(requestId: request.requestId, agents: await Self.activations(host, restartFor: nil)))
            }
        case .agentActivationEnable(let request):
            await serve(request.requestId) {
                await host.updateProtocolState {
                    $0.activatedAgents.insert(request.agent)
                    // 啟用就是同意:Antigravity 的用量讀取也跟著啟用裝好(#1486,與真主機一致)。
                    if AgentID(herdrName: request.agent) == .agy { $0.antigravityUsageInstalled = true }
                }
                return .agentActivationEnableResult(.init(
                    requestId: request.requestId, agents: await Self.activations(host, restartFor: request.agent)))
            }
        case .agentActivationDisable(let request):
            await serve(request.requestId) {
                await host.updateProtocolState {
                    $0.activatedAgents.remove(request.agent)
                    if AgentID(herdrName: request.agent) == .agy { $0.antigravityUsageInstalled = false }
                }
                return .agentActivationDisableResult(.init(
                    requestId: request.requestId, agents: await Self.activations(host, restartFor: nil)))
            }
        case .deviceApprovalsSubscribe(let request):
            let pending = await host.protocolState.deviceApprovalPending
            reply(.deviceApprovalsSubscribeResult(.init(requestId: request.requestId, streamId: request.streamId, pending: pending)))
            if case .deviceApprovalLater(let delay) = host.scenario,
               await host.countDeviceApprovalSubscription() >= 2, pending.isEmpty {
                let sleep = host.sleep
                laterApproval = Task { [weak self] in
                    guard (try? await sleep(delay)) != nil, !Task.isCancelled, let self else { return }
                    await self.openLaterApproval(streamID: request.streamId)
                }
            }
        case .deviceApprovalAnswer(let request):
            await answerDeviceApproval(request)
        case .agentRequestsSubscribe(let request):
            await subscribeToRequests(request)
        case .agentRequestsUnsubscribe(let request):
            await unsubscribeFromRequests(request)
        case .permissionAnswer(let request):
            await answerPermission(request)
        case .questionAnswer(let request):
            await answerQuestion(request)
        case .directoryList(let request):
            await serve(request.requestId) { await listDirectory(request) }
        case .youShouldKnowRead(let request):
            await serve(request.requestId) { await readYouShouldKnow(request) }
        case .youShouldKnowKnewIt(let request):
            await serve(request.requestId) { await knewIt(request) }
        case .youShouldKnowDismiss(let request):
            await serve(request.requestId) {
                await changeYouShouldKnow(.dismiss, requestID: request.requestId, session: request.sessionId, kind: request.kind,
                    line: request.line, shownAt: request.shownAt, expectedVersion: request.expectedVersion)
            }
        case .youShouldKnowLearnMore(let request):
            await serve(request.requestId) {
                await changeYouShouldKnow(.learnMore, requestID: request.requestId, session: request.sessionId, kind: request.kind,
                    line: request.line, shownAt: request.shownAt, expectedVersion: request.expectedVersion)
            }
        case .youShouldKnowRestore(let request):
            await serve(request.requestId) {
                let restored = await host.protocolState.youShouldKnow.original != nil
                await host.updateProtocolState { $0.youShouldKnow = DemoYouShouldKnowStore() }
                return .youShouldKnowRestoreResult(.init(requestId: request.requestId, restored: restored))
            }
        case .agentsInstalled(let request):
            await serve(request.requestId) {
                // Demo 主機三種 Agent 都「裝了」。
                .agentsInstalledResult(.init(
                    requestId: request.requestId, agents: ["claude", "codex", "agy"].map { .init(agent: $0, installed: true) }))
            }
        case .modelCatalogRead(let request):
            await serve(request.requestId) {
                // 沒有 Claude Code 的快取:解析器退到公開目錄與內建對照表。
                .modelCatalogReadResult(.init(requestId: request.requestId, catalog: #"{"models":[]}"#))
            }
        case .fileUploadStart(let request):
            await startUpload(request)
        case .fileUploadChunk(let request):
            await receiveUploadChunk(request)
        case .folderUploadStart(let request):
            await startFolderUpload(request)
        case .folderUploadChunk(let request):
            await receiveFolderUploadChunk(request)
        case .slashList(let request):
            await serve(request.requestId) { .slashListResult(DemoSlashList.result(requestID: request.requestId, paneID: request.paneId, perAgent: request.perAgent == true)) }
        case .pushStatus(let request):
            await serve(request.requestId) { await { let push = await Self.pushState(host, device: request.deviceId); return .pushStatusResult(.init(requestId: request.requestId, pluginInstalled: push.installed, paired: push.paired, otherDevices: push.others, includePreview: push.paired ? push.preview : nil, notifyShellDone: push.paired ? push.shellDone : nil)) }() }
        case .pushInstall(let request):
            await serve(request.requestId) {
                await host.updateProtocolState {
                    $0.pushPluginInstalled = true
                    $0.pushPairings[request.deviceId] = request.pairing.muted ?? []
                    if request.pairing.includePreview == true { $0.pushPreviews.insert(request.deviceId) } else { $0.pushPreviews.remove(request.deviceId) }
                    // 沒帶就是開。
                    if request.pairing.notifyShellDone == false { $0.pushShellDoneOff.insert(request.deviceId) } else { $0.pushShellDoneOff.remove(request.deviceId) }
                }
                return await { let push = await Self.pushState(host, device: request.deviceId); return .pushInstallResult(.init(requestId: request.requestId, pluginInstalled: push.installed, paired: push.paired, otherDevices: push.others)) }()
            }
        case .pushRemove(let request):
            await serve(request.requestId) {
                await host.updateProtocolState {
                    $0.pushPairings[request.deviceId] = nil
                    $0.pushPreviews.remove(request.deviceId)
                    $0.pushShellDoneOff.remove(request.deviceId)
                    // 最後一支裝置移除時,外掛一起移除(與主機服務相同)。
                    if $0.pushPairings.isEmpty { $0.pushPluginInstalled = false }
                }
                return await { let push = await Self.pushState(host, device: request.deviceId); return .pushRemoveResult(.init(requestId: request.requestId, pluginInstalled: push.installed, paired: push.paired, otherDevices: push.others)) }()
            }
        case .pushUpdateMuted(let request):
            await serve(request.requestId) {
                guard await host.protocolState.pushPairings[request.deviceId] != nil else {
                    return .errorMessage(.init(requestId: request.requestId, code: .pushNotPaired, message: "not paired"))
                }
                await host.updateProtocolState {
                    $0.pushPairings[request.deviceId] = request.muted
                    // 沒給(只改靜音)保留原設定。
                    if let includePreview = request.includePreview {
                        if includePreview { $0.pushPreviews.insert(request.deviceId) } else { $0.pushPreviews.remove(request.deviceId) }
                    }
                    if let notify = request.notifyShellDone {
                        if notify { $0.pushShellDoneOff.remove(request.deviceId) } else { $0.pushShellDoneOff.insert(request.deviceId) }
                    }
                }
                return await { let push = await Self.pushState(host, device: request.deviceId); return .pushUpdateMutedResult(.init(requestId: request.requestId, pluginInstalled: push.installed, paired: push.paired, otherDevices: push.others)) }()
            }
        // Workspace 與 Tab 的操作(#458、#537):Demo 的 herdr 支援改名、關閉、新增 Tab 與啟動 Agent,照轉;
        // 建立 Workspace／worktree 由 herdr 回 demo_unsupported(說明加自己的主機)。
        case .workspaceRename(let request):
            markUnanswered(request.workspaceId, if: request.label == Self.noReplyName)
            await answer(request.requestId, method: "workspace.rename", params: ["workspace_id": request.workspaceId, "label": request.label]) { result in
                if unanswered.contains(request.workspaceId) { return interrupted(request.requestId) }
                return .workspaceRenameResult(.init(requestId: request.requestId, label: (result["workspace"] as? [String: Any])?["label"] as? String))
            }
        case .workspaceClose(let request):
            await answer(request.requestId, method: "workspace.close", params: ["workspace_id": request.workspaceId]) { _ in
                if unanswered.contains(request.workspaceId) { return interrupted(request.requestId) }
                return .workspaceCloseResult(.init(requestId: request.requestId))
            }
        case .tabRename(let request):
            markUnanswered(request.tabId, if: request.label == Self.noReplyName)
            await answer(request.requestId, method: "tab.rename", params: ["tab_id": request.tabId, "label": request.label]) { result in
                if unanswered.contains(request.tabId) { return interrupted(request.requestId) }
                return .tabRenameResult(.init(requestId: request.requestId, label: (result["tab"] as? [String: Any])?["label"] as? String))
            }
        case .tabClose(let request):
            await answer(request.requestId, method: "tab.close", params: ["tab_id": request.tabId]) { _ in
                if unanswered.contains(request.tabId) { return interrupted(request.requestId) }
                return .tabCloseResult(.init(requestId: request.requestId))
            }
        case .tabCreate(let request):
            var params: [String: Any] = ["workspace_id": request.workspaceId]
            if let label = request.label { params["label"] = label }
            await answer(request.requestId, method: "tab.create", params: params) { result in
                guard let tabID = (result["tab"] as? [String: Any])?["tab_id"] as? String,
                    let paneID = (result["root_pane"] as? [String: Any])?["pane_id"] as? String
                else { return nil }
                return .tabCreateResult(.init(requestId: request.requestId, tabId: tabID, rootPaneId: paneID))
            }
        case .sessionsList(let request):
            // 整台主機最近、沒開著的 session(Demo 固定三筆,新到舊)。
            await serve(request.requestId) { .sessionsListResult(DemoLaunchOptions.sessions(requestID: request.requestId, cwd: request.cwd)) }
        case .agentLaunchOptions(let request):
            await serve(request.requestId) { .agentLaunchOptionsResult(DemoLaunchOptions.options(requestID: request.requestId, kind: request.kind)) }
        case .agentStart(let request):
            await answer(request.requestId, method: "agent.start", params: ["pane_id": request.paneId, "kind": request.kind]) { result in
                let pending = (result["agent"] as? [String: Any])?["launch_pending"] as? Bool ?? false
                return .agentStartResult(.init(requestId: request.requestId, launchPending: pending))
            }
        case .workspaceCreate(let request):
            await answer(request.requestId, method: "workspace.create", params: ["cwd": request.cwd]) { _ in nil }
        case .worktreeCreate(let request):
            if request.branch == Self.noReplyBranch { return reply(interrupted(request.requestId)) }
            await answer(request.requestId, method: "worktree.create", params: ["workspace_id": request.workspaceId]) { _ in nil }
        case .paneReportPresence(let request):
            // 純裝飾:Demo 沒有桌機側欄,收下即可。
            await serve(request.requestId) { .paneReportPresenceResult(.init(requestId: request.requestId)) }
        case .authorizedKeyRestore(let request):
            // Demo 沒有真的 authorized_keys:直接回已還原。
            await serve(request.requestId) { .authorizedKeyRestoreResult(.init(requestId: request.requestId, restored: true)) }
        case .deviceRevokeSelf(let request):
            // Demo 沒有真的權杖:收下即可。
            await serve(request.requestId) { .deviceRevokeSelfResult(.init(requestId: request.requestId, deviceId: "demo-device")) }
        case .filesRoots(let request): await answerFiles(request.requestId) { self.filesRoots(request) }
        case .filesList(let request): await answerFiles(request.requestId) { await self.filesList(request) }
        case .filesDownload(let request): await answerFiles(request.requestId) { await self.filesDownload(request) }
        case .filesDelete(let request): await answerFiles(request.requestId) { await self.filesDelete(request) }
        case .filesRename(let request): await answerFiles(request.requestId) { await self.filesRename(request) }
        case .filesMkdir(let request): await answerFiles(request.requestId) { await self.filesMkdir(request) }
        case .filesMove(let request): await answerFiles(request.requestId) { await self.filesTransfer(request.requestId, request.paths, request.destinationDirectory, copying: false) }
        case .filesCopy(let request): await answerFiles(request.requestId) { await self.filesTransfer(request.requestId, request.paths, request.destinationDirectory, copying: true) }
        case .filesTextRead(let request): await answerFiles(request.requestId) { await self.filesTextRead(request) }
        case .filesTextWrite(let request): await answerFiles(request.requestId) { await self.filesTextWrite(request) }
        default:
            replyUnsupported(requestID: Self.requestID(of: message))
        }
    }

    /// 各 Agent 的啟用狀態(`agent_activation.*`,purrdr.host#378):Demo 主機只有這支裝置啟用;`restartFor` 是剛啟用、要重開的 Agent。
    private static func activations(_ host: DemoHost, restartFor: String?) async -> [HostServiceProtocol.AgentActivation] {
        let state = await host.protocolState
        return ["claude", "codex", "agy"].map { agent in
            let enabled = state.activatedAgents.contains(agent)
            var items: [HostServiceProtocol.AgentActivationItem] = [
                .init(item: "agent_integration", state: enabled ? .installed : .notInstalled)
            ]
            if AgentID(herdrName: agent) == .claude { items.append(.init(item: "claude_hook", state: enabled ? .installed : .notInstalled)) }
            return HostServiceProtocol.AgentActivation(
                agent: agent, enabled: enabled, deviceCount: enabled ? 1 : 0, items: items, restartRequired: enabled && restartFor == agent)
        }
    }

    /// 示範的對話來源沒在執行時,`agent_source.*` 回 `agent_source_unavailable`。
    private func replyIfSourceAvailable(_ requestID: String, _ make: () async -> HostServiceProtocol.ServerMessage) async {
        guard host.agentSource == .available else {
            return reply(.errorMessage(.init(requestId: requestID, code: .agentSourceUnavailable, message: "demo source not running")))
        }
        reply(await make())
    }

    private static func welcome(
        for hello: HostServiceProtocol.Hello, scenario: DemoHost.Scenario, herdr: DemoHerdr, includesAgentSources: Bool
    ) -> HostServiceProtocol.Welcome {
        var features = ["herdr_theme", "agent_requests", "agent_questions", "codex_launcher", "conversation_channel", "paged_tool_output", "you_should_know_actions", "folder_upload", "file_management", "pane_presence", "slash_list_context", "slash_list_agents", "authorized_key_restore", "device_revoke_self", "deny_reason", "push_preview", "push_shell_done", "screen_requests", "approval_completeness", "agent_controls", "agent_controls_switch", "agent_controls_switch_working", "agent_controls_ultracode", "agent_stop", "agent_stop_one", "pane_screen_state", "pane_screen_agents_status", "sessions_list_all", "agent_launch_options"]
        features.append("herdr_setup")
        if herdr.outdated != nil { features.append("herdr_update") }
        features.append("ade_status")
        if includesAgentSources { features += ["agent_sources", "agent_terminal_fit", "agent_source_usage", "agent_source_controls", "agent_messages", "conversation_suggestion", "ade_creates", "agent_source_create"] }
        // 啟用 Agent(purrdr.host#378):開關送啟用與停用,主機把設定全部裝好或撤掉。
        features.append("agent_activation")
        // Codex 手機核准(#1048):只有 `codexRequests` 情境宣告(其他情境的 Demo 主機不會有 Codex 請求)。
        if scenario == .codexRequests { features.append("codex_approval") }
        // 新裝置核准只在對應情境宣告(#904),其他情境的 Demo 主機沒有這項能力。
        let offersApproval = switch scenario {
        case .deviceApproval, .deviceApprovalMany, .deviceApprovalLater: true
        default: false
        }
        if offersApproval { features.append(DeviceApprovalFeature.name) }
        return HostServiceProtocol.Welcome(
            requestId: hello.requestId, protocolVersion: HostServiceProtocol.version, herdrState: herdr.readiness, hostOs: "macos",
            hostServiceVersion: hostServiceVersion,
            herdr: herdr.readiness == .ready
                ? .init(version: herdr.runningVersion, protocol: 22, capabilities: []) : .init(version: "", protocol: 0, capabilities: []),
            readOnly: false, homeDirectory: homeDirectory,
            hostId: "demo-host", features: features)
    }

    /// 對 `DemoHost` 的 herdr 通道送一個請求，結果交給 `makeReply`;herdr 回錯誤時照實轉成協定錯誤。
    /// 示範「沒有收到回覆」(#1735):改名成這個名稱的 Workspace／Tab,改名照做、但回 `request_interrupted`;之後關閉它也一樣。
    /// 建立 worktree 用分支名 `no-reply`。
    private static let noReplyName = "no reply"
    private static let noReplyBranch = "no-reply"

    private func markUnanswered(_ id: String, if condition: Bool) {
        if condition { unanswered.insert(id) }
    }

    private func interrupted(_ requestID: String) -> HostServiceProtocol.ServerMessage {
        .errorMessage(.init(requestId: requestID, code: .requestInterrupted, message: "interrupted"))
    }

    private func answer(
        _ requestID: String, method: String, params: [String: Any],
        makeReply: ([String: Any]) -> HostServiceProtocol.ServerMessage?
    ) async {
        do {
            let response = try await herdrRequest(method: method, params: params)
            if let error = response["error"] as? [String: Any] {
                return replyHerdrError(requestID: requestID, error: error)
            }
            guard let result = response["result"] as? [String: Any], let message = makeReply(result) else {
                return reply(.errorMessage(.init(requestId: requestID, code: .internalError, message: "unexpected demo response")))
            }
            reply(message)
        } catch {
            await fail(requestID, error)
        }
    }

    private func herdrRequest(method: String, params: [String: Any]) async throws -> [String: Any] {
        let bridge = try await host.execute(HerdrCommand.bridge())
        let request: [String: Any] = ["id": "demo", "method": method, "params": params]
        try await bridge.write(try JSONSerialization.data(withJSONObject: request) + [0x0A])
        for try await output in bridge.output {
            guard case .stdout(let line) = output else { continue }
            await bridge.close()
            return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] ?? [:]
        }
        return [:]
    }

    /// 斷網與連線中斷:關掉這條連線(app 會看到斷線);其他錯誤照實回報。
    private func fail(_ requestID: String?, _ error: any Error) async {
        switch error {
        case is CancellationError:
            return
        case is SSHConnectionError:
            await close()
        case TranscriptReadError.unreadable:
            reply(.errorMessage(.init(requestId: requestID, code: .transcriptUnreadable, message: "transcript unreadable")))
        case is TranscriptReadError:
            reply(.errorMessage(.init(requestId: requestID, code: .transcriptAbsent, message: "transcript not found")))
        default:
            reply(.errorMessage(.init(requestId: requestID, code: .herdrError, message: "demo host unavailable")))
        }
    }

    // MARK: - 事件

    private func subscribe(_ request: HostServiceProtocol.EventsSubscribe) async {
        let wanted = request.subscriptions
        do {
            let bridge = try await host.execute(HerdrCommand.bridge())
            let subscriptions = wanted.map { entry -> [String: Any] in
                var subscription: [String: Any] = ["type": entry.event]
                if let paneID = entry.paneId { subscription["pane_id"] = paneID }
                return subscription
            }
            let line: [String: Any] = ["id": "demo", "method": "events.subscribe", "params": ["subscriptions": subscriptions]]
            try await bridge.write(try JSONSerialization.data(withJSONObject: line) + [0x0A])
            let streamID = request.streamId
            let forwarding = Task { [weak self] in
                var isFirstLine = true
                do {
                    for try await output in bridge.output {
                        guard case .stdout(let data) = output else { continue }
                        if isFirstLine {
                            isFirstLine = false
                            await self?.acceptSubscription(request)
                            continue
                        }
                        await self?.forward(data, streamID: streamID, wanted: wanted)
                    }
                } catch {
                    await self?.fail(nil, SSHConnectionError.connectionLost)
                }
            }
            eventStreams[streamID] = EventStream(bridge: bridge, forwarding: forwarding)
        } catch {
            await fail(request.requestId, error)
        }
    }

    private func acceptSubscription(_ request: HostServiceProtocol.EventsSubscribe) {
        reply(.eventsSubscribeResult(.init(requestId: request.requestId, streamId: request.streamId)))
    }

    /// herdr 的事件行(`{"event":…,"data":{"pane_id":…}}`)依訂閱過濾後轉成協定事件。
    private func forward(_ data: Data, streamID: String, wanted: [HostServiceProtocol.EventSubscription]) {
        guard eventStreams[streamID] != nil,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = object["event"] as? String else { return }
        let paneID = (object["data"] as? [String: Any])?["pane_id"] as? String
        guard wanted.contains(where: { $0.event == name && ($0.paneId == nil || $0.paneId == paneID) }) else { return }
        reply(.subscribedEvent(.init(streamId: streamID, event: name, paneId: paneID)))
    }

    private func unsubscribe(_ request: HostServiceProtocol.EventsUnsubscribe) async {
        if let stream = eventStreams.removeValue(forKey: request.streamId) {
            stream.forwarding.cancel()
            await stream.bridge.close()
        }
        reply(.eventsUnsubscribeResult(.init(requestId: request.requestId)))
    }

    // MARK: - 對話紀錄

    /// 路徑對應的訊息:示範對話或唯讀的附屬對話(subagent、workflow 的 agent)。
    private func messages(ofPath path: String, in sessions: [DemoTranscripts.Session]) -> [TranscriptMessage]? {
        if let session = sessions.first(where: { $0.path == path }) { return session.messages }
        return DemoTranscripts.sideFiles.first { $0.path == path }?.messages
    }

    /// 讀取位置:herdr 的對話給路徑,其他來源給主機自己發的參照。
    private static func path(_ path: String?, or reference: String?) -> String? {
        if let path { return path }
        return switch reference {
        case DemoTranscripts.orcaReference: DemoTranscripts.orca.path
        case DemoTranscripts.groupReference: DemoTranscripts.groupMember.path
        default: reference.flatMap { DemoCreations.session(reference: $0)?.path }
        }
    }

    private func metadata(ofPath path: String, in sessions: [DemoTranscripts.Session]) -> TranscriptMetadata {
        sessions.first { $0.path == path }?.metadata ?? TranscriptMetadata()
    }

    /// Demo 主機只扮演聊天通道(`conversation.*`):逐行讀對話紀錄的舊請求不再回應(ADR-0024)。
    private func rejectRawTranscript(_ requestID: String) {
        reply(.errorMessage(.init(requestId: requestID, code: .transcriptUnsupported, message: "demo host answers conversation.* only")))
    }

    private func locate(_ request: HostServiceProtocol.TranscriptLocate) async {
        do {
            let sessions = try await host.transcriptSessions(locating: request.session.value)
            guard let session = sessions.first(where: { $0.sessionID == request.session.value }) else { throw TranscriptReadError.absent }
            reply(.transcriptLocateResult(.init(requestId: request.requestId, path: session.path, size: session.messages.count)))
        } catch {
            await fail(request.requestId, error)
        }
    }

    /// `conversation.open`:快照(或游標之後的增量),之後檔案長出新行就推送 `conversation.update`。
    private func conversationOpen(_ request: HostServiceProtocol.ConversationOpen) async {
        do {
            guard let path = Self.path(request.path, or: request.conversation) else { throw TranscriptReadError.invalidReference }
            let sessions = try await host.transcriptSessions(opening: path)
            guard let fileMessages = messages(ofPath: path, in: sessions) else { throw TranscriptReadError.absent }
            var page = DemoConversationWire.openPage(
                messages: fileMessages, metadata: metadata(ofPath: path, in: sessions), limit: request.limit, cursor: request.cursor)
            // 建議的下一句(#1728):只在還沒送過訊息時有,之後明確拿掉。
            if path == DemoTranscripts.orca.path, page.reset {
                page.suggestion = .init(text: await host.hasPromptedOrca ? nil : DemoTranscripts.orcaSuggestion)
            }
            reply(.conversationOpenResult(.init(requestId: request.requestId, streamId: request.streamId, page: page)))
            transcriptFollows[request.streamId]?.cancel()
            transcriptFollows[request.streamId] = Task { [weak self] in
                await self?.pushConversationUpdates(streamID: request.streamId, path: path, from: fileMessages.count)
            }
        } catch {
            await fail(request.requestId, error)
        }
    }

    private func conversationOlder(_ request: HostServiceProtocol.ConversationOlder) async {
        do {
            guard let path = Self.path(request.path, or: request.conversation) else { throw TranscriptReadError.invalidReference }
            let sessions = try await host.transcriptSessions()
            guard let fileMessages = messages(ofPath: path, in: sessions) else { throw TranscriptReadError.absent }
            guard let page = DemoConversationWire.olderPage(messages: fileMessages, cursor: request.cursor, limit: request.limit) else {
                throw TranscriptReadError.changed
            }
            reply(.conversationOlderResult(.init(requestId: request.requestId, page: page)))
        } catch {
            await fail(request.requestId, error)
        }
    }

    /// 追蹤中:檔案長出新的行就推送(`conversation.update`)。
    private func pushConversationUpdates(streamID: String, path: String, from start: Int) async {
        var sent = start
        while !Task.isCancelled {
            do {
                let sessions = try await host.transcriptSessions()
                guard let fileMessages = messages(ofPath: path, in: sessions) else {
                    return reply(.conversationUpdate(.init(
                        streamId: streamID, page: .init(reset: false, messages: []), ended: .absent)))
                }
                if fileMessages.count > sent {
                    let page = DemoConversationWire.openPage(
                        messages: fileMessages, metadata: metadata(ofPath: path, in: sessions), limit: 0, cursor: "demo:\(sent)")
                    reply(.conversationUpdate(.init(streamId: streamID, page: page)))
                    sent = fileMessages.count
                    continue
                }
                try await Task.sleep(for: Self.followInterval)
            } catch TranscriptReadError.unreadable {
                // 與主機服務相同:追蹤中的對話紀錄讀不到時以 `ended: unreadable` 結束串流,app 下次開啟才看到錯誤。
                return reply(.conversationUpdate(.init(streamId: streamID, page: .init(reset: false, messages: []), ended: .unreadable)))
            } catch {
                await fail(nil, error)
                return
            }
        }
    }

    private func conversationPreviews(_ request: HostServiceProtocol.ConversationPreviews) async {
        do {
            let sessions = try await host.transcriptSessions()
            let previews = request.entries.compactMap { entry -> HostServiceProtocol.ConversationPreview? in
                Self.path(entry.path, or: entry.conversation).flatMap { messages(ofPath: $0, in: sessions) }.map {
                    DemoConversationWire.preview(key: entry.key, messages: $0, knownVersion: entry.knownVersion)
                }
            }
            reply(.conversationPreviewsResult(.init(requestId: request.requestId, previews: previews)))
        } catch {
            await fail(request.requestId, error)
        }
    }

    private func conversationSubagent(_ request: HostServiceProtocol.ConversationSubagent) async {
        do {
            let sessions = try await host.transcriptSessions()
            guard let parentMessages = messages(ofPath: request.path, in: sessions) else { throw TranscriptReadError.absent }
            let checksum = "demo:\(parentMessages.count)"
            let isDemoCall = request.path == DemoTranscripts.weather.path && request.callId == DemoTranscripts.subagentCall
            let messages = request.knownChecksum == checksum ? nil : DemoConversationWire.delegationMessages(messages: parentMessages)
            let path = isDemoCall ? "\(DemoTranscripts.weatherFolder)/subagents/agent-\(DemoTranscripts.subagentID).jsonl" : nil
            reply(.conversationSubagentResult(.init(requestId: request.requestId, subagentPath: path, checksum: checksum, messages: messages)))
        } catch {
            await fail(request.requestId, error)
        }
    }

    private func conversationAway(_ request: HostServiceProtocol.ConversationAway) async {
        do {
            let sessions = try await host.transcriptSessions()
            guard let fileMessages = messages(ofPath: request.path, in: sessions), let since = ConversationTimestamp.date(from: request.since) else {
                throw TranscriptReadError.absent
            }
            let away = DemoConversationWire.away(messages: fileMessages, since: since, until: request.until.flatMap(ConversationTimestamp.date(from:)))
            reply(.conversationAwayResult(.init(requestId: request.requestId, turns: away.turns, workMinutes: away.workMinutes)))
        } catch {
            await fail(request.requestId, error)
        }
    }

    private func subagent(_ request: HostServiceProtocol.TranscriptSubagent) async {
        do {
            _ = try await host.transcriptSessions()
            guard request.path == DemoTranscripts.weather.path, request.callId == DemoTranscripts.subagentCall else {
                throw TranscriptReadError.absent
            }
            reply(.transcriptSubagentResult(.init(
                requestId: request.requestId, path: "\(DemoTranscripts.weatherFolder)/subagents/agent-\(DemoTranscripts.subagentID).jsonl")))
        } catch {
            await fail(request.requestId, error)
        }
    }

    private func workflow(_ request: HostServiceProtocol.TranscriptWorkflowRun) async {
        do {
            _ = try await host.transcriptSessions()
            guard request.path == DemoTranscripts.weather.path, request.runId == DemoTranscripts.workflowRun else {
                throw TranscriptReadError.absent
            }
            let checksum = DemoTranscripts.workflowChecksum
            let run = request.knownChecksum == checksum ? nil : DemoTranscripts.workflowProgress
            reply(.transcriptWorkflowRunResult(.init(requestId: request.requestId, kind: .journal, checksum: checksum, run: run)))
        } catch {
            await fail(request.requestId, error)
        }
    }

    // MARK: - Pane 終端機

    private func openTerminal(_ request: HostServiceProtocol.PaneTerminalOpen) async {
        do {
            let command = HerdrCommand.terminalSessionControl(
                target: request.target, columns: request.columns, rows: request.rows, takeover: request.takeover ?? false)
            let control = try await host.execute(command)
            let streamID = request.requestId
            reply(.paneTerminalOpenResult(.init(requestId: request.requestId, streamId: streamID, readOnly: false)))
            let forwarding = Task { [weak self] in
                do {
                    for try await output in control.output {
                        guard case .stdout(let data) = output else { continue }
                        await self?.forwardTerminal(data, streamID: streamID)
                    }
                } catch {
                    await self?.fail(nil, SSHConnectionError.connectionLost)
                }
            }
            terminals[streamID] = Terminal(control: control, forwarding: forwarding)
        } catch {
            await fail(request.requestId, error)
        }
    }

    /// 來源的終端機:照手機要的格數排(`agent_terminal_fit`)。
    private func openSourceTerminal(_ request: HostServiceProtocol.PaneTerminalOpen) {
        let streamID = request.requestId
        reply(.paneTerminalOpenResult(.init(requestId: request.requestId, streamId: streamID, readOnly: false)))
        sourceTerminals[streamID] = SourceTerminal(columns: request.columns, rows: request.rows)
        redrawSourceTerminal(streamID)
    }

    private func reclaimSourceTerminal(_ streamID: String) {
        sourceTerminals[streamID]?.isReclaimed = true
        sourceTerminals[streamID]?.columns = DemoTranscripts.orcaTerminalSize.columns
        sourceTerminals[streamID]?.rows = DemoTranscripts.orcaTerminalSize.rows
        redrawSourceTerminal(streamID)
    }

    /// 先重設再畫整個畫面(同主機服務接上時的第一個畫面)。
    private func redrawSourceTerminal(_ streamID: String) {
        sendSourceFrame(Data(("\u{1B}c" + DemoTranscripts.orcaTerminalScreen).utf8), streamID: streamID, full: true)
    }

    private func sendSourceFrame(_ bytes: Data, streamID: String, full: Bool = false) {
        guard let terminal = sourceTerminals[streamID] else { return }
        sourceTerminals[streamID]?.seq = terminal.seq + 1
        reply(.paneTerminalFrame(.init(
            streamId: streamID, seq: terminal.seq, width: terminal.columns, height: terminal.rows, full: full, bytes: bytes.base64EncodedString())))
    }

    /// herdr 的 `terminal.frame`／`terminal.closed` 行轉成協定的 Pane 終端機訊息。
    private func forwardTerminal(_ data: Data, streamID: String) {
        for line in data.split(separator: 0x0A) {
            guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let type = object["type"] as? String else { continue }
            switch type {
            case "terminal.frame":
                reply(.paneTerminalFrame(.init(
                    streamId: streamID, seq: object["seq"] as? Int ?? 0, width: object["width"] as? Int ?? 0,
                    height: object["height"] as? Int ?? 0, full: object["full"] as? Bool ?? false, bytes: object["bytes"] as? String ?? "")))
            case "terminal.closed":
                // Demo 主機的模擬 herdr 直接帶結構化的 code(不經任何文字比對)。
                let code = (object["code"] as? String).flatMap(HostServiceProtocol.PaneTerminalCloseCode.init(rawValue:)) ?? .unknown
                reply(.paneTerminalClosed(.init(streamId: streamID, ending: .closed, reason: object["reason"] as? String, code: code)))
                terminals[streamID]?.forwarding.cancel()
                terminals[streamID] = nil
            default:
                continue
            }
        }
    }

    private func writeToTerminal(_ streamID: String, _ message: [String: Any]) async {
        guard let terminal = terminals[streamID], let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        try? await terminal.control.write(data + [0x0A])
    }

    private func closeTerminal(_ streamID: String) async {
        await writeToTerminal(streamID, ["type": "terminal.release"])
        guard let terminal = terminals.removeValue(forKey: streamID) else { return }
        terminal.forwarding.cancel()
        await terminal.control.close()
    }

    // MARK: - 檔案、git

    private func fileStat(_ request: HostServiceProtocol.FileStat) async {
        do {
            try await host.ensureReachable()
            let status = try await DemoHostFileFetcher().status(of: HostFileTarget(path: request.path, root: nil))
            let (wire, version, size) = Self.wire(status)
            reply(.fileStatResult(.init(requestId: request.requestId, status: wire, version: version, size: size)))
        } catch {
            await fail(request.requestId, error)
        }
    }

    private func fileRead(_ request: HostServiceProtocol.FileRead) async {
        let target = HostFileTarget(path: request.path, root: nil)
        do {
            let data = try await DemoHostFileFetcher().read(
                target, version: HostFileVersion(checksum: request.version), offset: request.offset, length: request.length)
            reply(.fileReadResult(.init(
                requestId: request.requestId, status: .file, size: DemoHostFileFetcher.size(at: request.path),
                offset: request.offset, bytes: data.base64EncodedString())))
        } catch HostFileFetchError.changed {
            reply(.errorMessage(.init(requestId: request.requestId, code: .fileChanged, message: "file changed")))
        } catch HostFileFetchError.unavailable(let status) {
            reply(.fileReadResult(.init(requestId: request.requestId, status: Self.wire(status).status, size: Self.wire(status).size)))
        } catch {
            await fail(request.requestId, error)
        }
    }

    private static func wire(_ status: HostFileStatus) -> (status: HostServiceProtocol.FileStatus, version: String?, size: Int?) {
        switch status {
        case .file(let version, let size): (.file, version.checksum, size)
        case .missing: (.missing, nil, nil)
        case .notRegularFile: (.notRegularFile, nil, nil)
        case .unreadable: (.unreadable, nil, nil)
        case .denied: (.denied, nil, nil)
        case .tooLarge(let size): (.tooLarge, nil, size)
        }
    }

    private func gitStatus(_ request: HostServiceProtocol.GitStatus) {
        guard DemoGitChanges.isInRepository(request.cwd) else {
            return reply(.errorMessage(.init(requestId: request.requestId, code: .notGitRepository, message: "not a git repository")))
        }
        let files = DemoGitChanges.status.files.map { HostServiceProtocol.GitFileChange(path: $0.path, change: $0.kind) }
        reply(.gitStatusResult(.init(requestId: request.requestId, branch: DemoGitChanges.status.branch, files: files)))
    }

    private func gitDiff(_ request: HostServiceProtocol.GitDiff) async {
        guard DemoGitChanges.isInRepository(request.cwd) else {
            return reply(.errorMessage(.init(requestId: request.requestId, code: .notGitRepository, message: "not a git repository")))
        }
        // 第二次起單獨讀 CSV 匯出時,Demo 的 Agent 已經又改過它:送出評論前的重新確認看得到那一行變了。
        var diffs = DemoGitChanges.diffs
        if request.path == DemoGitChanges.editedAgainPath {
            await host.updateProtocolState { $0.csvDiffReads += 1 }
            if await host.protocolState.csvDiffReads > 1 {
                diffs[DemoGitChanges.editedAgainPath] = diffs[DemoGitChanges.editedAgainPath]?
                    .replacingOccurrences(of: "func field(", with: "func escaped(")
            }
        }
        let files = DemoGitChanges.status.files
            .filter { request.path == nil || $0.path == request.path }
            .map { HostServiceProtocol.GitFileDiff(path: $0.path, change: $0.kind, diff: diffs[$0.path] ?? "") }
        reply(.gitDiffResult(.init(requestId: request.requestId, files: files, truncated: false)))
    }

    // MARK: - 用量、上傳

    private static let antigravityPeriods: [HostServiceProtocol.AntigravityUsagePeriod] = [
        .init(group: .gemini, kind: .fiveHour, usedPercentage: 9, resetsAt: timestamp(2 * 3600 + 13 * 60)),
        .init(group: .gemini, kind: .week, usedPercentage: 3, resetsAt: timestamp(4 * 86400)),
        .init(group: .thirdParty, kind: .fiveHour, usedPercentage: 40, resetsAt: timestamp(3 * 3600)),
        .init(group: .thirdParty, kind: .week, usedPercentage: 62, resetsAt: timestamp(2 * 86400)),
    ]

    private static func timestamp(_ offsetSeconds: Int) -> String {
        Date(timeIntervalSinceNow: TimeInterval(offsetSeconds)).formatted(.iso8601)
    }

    /// 先確認連得到主機，再回 `makeReply` 的結果。
    /// 推播外掛的狀態(四種 `push.*` 結果同一個形狀):外掛裝了沒、這支裝置配對了沒、其他配對的裝置數。
    private static func pushState(_ host: DemoHost, device: String) async -> (installed: Bool, paired: Bool, others: Int, preview: Bool, shellDone: Bool) {
        let state = await host.protocolState
        return (
            state.pushPluginInstalled, state.pushPairings[device] != nil, state.pushPairings.keys.filter { $0 != device }.count,
            state.pushPreviews.contains(device), !state.pushShellDoneOff.contains(device))
    }

    private func serve(_ requestID: String, _ makeReply: () async throws -> HostServiceProtocol.ServerMessage) async {
        do {
            try await host.ensureReachable()
            reply(try await makeReply())
        } catch {
            await fail(requestID, error)
        }
    }

    private func startUpload(_ request: HostServiceProtocol.FileUploadStart) async {
        await serve(request.requestId) {
            await host.updateProtocolState { $0.uploads += 1 }
            let uploadID = "demo-upload-\(await host.protocolState.uploads)"
            uploads[uploadID] = Upload(size: request.size, fileExtension: request.extension, received: 0)
            return .fileUploadStartResult(.init(requestId: request.requestId, uploadId: uploadID))
        }
    }

    private func startFolderUpload(_ request: HostServiceProtocol.FolderUploadStart) async {
        await serve(request.requestId) {
            guard await host.directoryItems(at: request.folder) != nil else {
                return .errorMessage(.init(requestId: request.requestId, code: .directoryNotFound, message: "directory not found"))
            }
            guard request.size <= HostServiceProtocol.maximumFileSize else {
                return .errorMessage(.init(requestId: request.requestId, code: .uploadTooLarge, message: "too large"))
            }
            guard await host.withFolders({ !$0.isDiskFull(folder: request.folder) }) else {
                return .errorMessage(.init(requestId: request.requestId, code: .filesDiskFull, message: "disk full"))
            }
            guard folderUploads.count < 8 else {
                return .errorMessage(.init(requestId: request.requestId, code: .invalidMessage, message: "too many uploads"))
            }
            await host.updateProtocolState { $0.uploads += 1 }
            let uploadID = "demo-folder-upload-\(await host.protocolState.uploads)"
            folderUploads[uploadID] = FolderUploadState(
                folder: request.folder, name: request.name, size: request.size, transferSize: request.transferSize ?? request.size, received: 0)
            return .folderUploadStartResult(.init(requestId: request.requestId, uploadId: uploadID))
        }
    }

    private func receiveFolderUploadChunk(_ request: HostServiceProtocol.FolderUploadChunk) async {
        await serve(request.requestId) {
            guard var upload = folderUploads[request.uploadId], upload.received == request.offset,
                  let chunk = Data(base64Encoded: request.bytes) else {
                return .errorMessage(.init(requestId: request.requestId, code: .invalidMessage, message: "invalid upload chunk"))
            }
            upload.received += chunk.count
            folderUploads[request.uploadId] = upload
            guard upload.received == upload.transferSize else {
                return .folderUploadChunkResult(.init(requestId: request.requestId, uploadId: request.uploadId, received: upload.received))
            }
            folderUploads[request.uploadId] = nil
            guard let outcome = await host.recordFolderUpload(folder: upload.folder, name: upload.name, size: upload.size) else {
                return .errorMessage(.init(requestId: request.requestId, code: .directoryNotFound, message: "directory not found"))
            }
            return .folderUploadChunkResult(.init(
                requestId: request.requestId, uploadId: request.uploadId, received: upload.received, path: outcome.path, renamed: outcome.renamed))
        }
    }

    private func receiveUploadChunk(_ request: HostServiceProtocol.FileUploadChunk) async {
        await serve(request.requestId) {
            guard var upload = uploads[request.uploadId], upload.received == request.offset,
                  let chunk = Data(base64Encoded: request.bytes) else {
                return .errorMessage(.init(requestId: request.requestId, code: .invalidMessage, message: "invalid upload chunk"))
            }
            upload.received += chunk.count
            uploads[request.uploadId] = upload
            guard upload.received == upload.size else {
                return .fileUploadChunkResult(.init(requestId: request.requestId, uploadId: request.uploadId, received: upload.received))
            }
            uploads[request.uploadId] = nil
            let suffix = upload.fileExtension.map { "." + $0 } ?? ""
            return .fileUploadChunkResult(.init(
                requestId: request.requestId, uploadId: request.uploadId, received: upload.received,
                path: "\(DemoHost.uploadFolder)/\(request.uploadId)\(suffix)"))
        }
    }

    // MARK: - Agent 請求

    private func subscribeToRequests(_ request: HostServiceProtocol.AgentRequestsSubscribe) async {
        let (subscription, events) = await host.agentRequests.subscribe()
        let forwarding = Task { [weak self] in
            for await event in events {
                await self?.forward(event, streamID: request.streamId)
            }
        }
        requestStreams[request.streamId] = (forwarding, subscription)
        reply(.agentRequestsSubscribeResult(.init(
            requestId: request.requestId, streamId: request.streamId, pending: await host.agentRequests.pending())))
    }

    private func openLaterApproval(streamID: String) async {
        let approval = DemoDeviceApproval.request
        await host.updateProtocolState { $0.deviceApprovalPending = [approval] }
        reply(.deviceApprovalOpened(.init(streamId: streamID, approval: approval)))
    }

    /// 核准要輸入新裝置畫面上的驗證碼:不對就說不符,錯滿次數主機把請求作廢;拒絕直接結束這筆。
    private func answerDeviceApproval(_ request: HostServiceProtocol.DeviceApprovalAnswer) async {
        func fail(_ code: HostServiceProtocol.ErrorCode, _ message: String) {
            reply(.errorMessage(.init(requestId: request.requestId, code: code, message: message)))
        }
        let state = await host.protocolState
        guard state.deviceApprovalPending.contains(where: { $0.approvalId == request.approvalId }) else {
            return fail(.deviceApprovalClosed, "approval closed")
        }
        if request.approve, request.verificationCode != DemoDeviceApproval.code {
            let mismatches = state.deviceApprovalMismatches + 1
            let closes = mismatches >= DemoDeviceApproval.maximumMismatches
            await host.updateProtocolState {
                $0.deviceApprovalMismatches = mismatches
                if closes { $0.deviceApprovalPending.removeAll() }
            }
            return closes ? fail(.deviceApprovalClosed, "approval closed") : fail(.deviceApprovalCodeMismatch, "code mismatch")
        }
        await host.updateProtocolState {
            $0.deviceApprovalPending.removeAll { $0.approvalId == request.approvalId }
            $0.deviceApprovalMismatches = 0
        }
        reply(.deviceApprovalAnswerResult(.init(
            requestId: request.requestId, approvalId: request.approvalId, outcome: request.approve ? .approved : .denied)))
    }

    private func unsubscribeFromRequests(_ request: HostServiceProtocol.AgentRequestsUnsubscribe) async {
        if let stream = requestStreams.removeValue(forKey: request.streamId) {
            stream.forwarding.cancel()
            await host.agentRequests.unsubscribe(stream.subscription)
        }
        reply(.agentRequestsUnsubscribeResult(.init(requestId: request.requestId, streamId: request.streamId)))
    }

    private func forward(_ event: DemoAgentRequests.Event, streamID: String) {
        switch event {
        case .opened(let agentRequest):
            reply(.agentRequestOpened(.init(streamId: streamID, agentRequest: agentRequest)))
        case .closed(let id, let outcome):
            reply(.agentRequestClosed(.init(streamId: streamID, agentRequestId: id, outcome: outcome)))
        }
    }

    /// 答了權限請求就放行那個 Pane(結構化的回答,不經按鍵;ADR-0037)。
    private func answerPermission(_ request: HostServiceProtocol.PermissionAnswer) async {
        guard let paneID = await host.agentRequests.answerPermission(id: request.agentRequestId) else {
            return reply(.errorMessage(.init(requestId: request.requestId, code: .agentRequestUnknown, message: "unknown agent request")))
        }
        await host.finishRequest(paneID: paneID)
        let isSource = paneID == DemoTranscripts.orca.paneID
        if isSource { await host.notifyAgentSourcesChanged() }
        // Codex 的拒絕理由是另以一則訊息送進同一輪:Demo 演出沒送到(`message_delivered: false`),畫面說明已拒絕但理由沒傳到。
        let isCodex = await host.agentRequests.isCodexRequest(request.agentRequestId)
        let reasonNotDelivered = isCodex && request.decision == .deny && request.message != nil
        reply(.permissionAnswerResult(.init(
            requestId: request.requestId, agentRequestId: request.agentRequestId, outcome: isSource ? .delivered : nil,
            messageDelivered: reasonNotDelivered ? false : nil)))
    }

    private func answerQuestion(_ request: HostServiceProtocol.QuestionAnswer) async {
        guard let result = await host.agentRequests.answerQuestion(
            id: request.agentRequestId, action: request.action, answers: request.answers) else {
            return reply(.errorMessage(.init(requestId: request.requestId, code: .agentRequestUnknown, message: "unknown agent request")))
        }
        await host.recordQuestion(result.recorded, requestID: request.agentRequestId, paneID: result.paneID)
        if result.paneID == DemoTranscripts.orca.paneID { await host.notifyAgentSourcesChanged() }
        reply(.questionAnswerResult(.init(
            requestId: request.requestId, agentRequestId: request.agentRequestId, outcome: result.outcome, actualAnswers: result.actualAnswers)))
    }

    // MARK: - 資料夾(檔案頁、新增聊天,#783)

    private func listDirectory(_ request: HostServiceProtocol.DirectoryList) async -> HostServiceProtocol.ServerMessage {
        var path = request.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        guard HostPathSyntax.isAbsolute(path), let items = await host.directoryItems(at: path) else {
            return .errorMessage(.init(requestId: request.requestId, code: .directoryNotFound, message: "directory not found"))
        }
        let entries = request.includeFiles == true
            ? items.map {
                HostServiceProtocol.DirectoryEntry(
                    name: $0.name, isDirectory: $0.isFolder, size: $0.isFolder ? nil : $0.size, modifiedAt: DemoFolders.modifiedAt)
            }.sorted { $0.name.lowercased() < $1.name.lowercased() }
            : nil
        return .directoryListResult(.init(
            requestId: request.requestId, path: path, directories: items.filter(\.isFolder).map(\.name).sorted(), truncated: false,
            entries: entries))
    }

    // MARK: - 主機檔案管理(`files.*`,#1131)

    /// Demo 允許的根目錄:只有 Demo 的家目錄。
    private static let filesRoot = DemoFolders.home
    private static let filesLimits = HostServiceProtocol.FilesLimits(
        listPageSize: 200, downloadChunkBytes: 192 * 1024, textMaximumBytes: 1_048_576, fileMaximumBytes: 25 * 1024 * 1024)

    private func filesError(_ requestID: String, _ code: HostServiceProtocol.ErrorCode) -> HostServiceProtocol.ServerMessage {
        .errorMessage(.init(requestId: requestID, code: code, message: code.rawValue))
    }

    /// 先確認 Demo 主機連得上(離線情境),再回覆 `files.*` 的結果。
    private func answerFiles(_ requestID: String, _ make: () async -> HostServiceProtocol.ServerMessage) async {
        do {
            try await host.ensureReachable()
        } catch {
            return await fail(requestID, error)
        }
        reply(await make())
    }

    /// 路徑去掉尾端斜線;不是絕對路徑、含 `.` 或 `..` 段落回 `nil`。
    private static func normalizedFilesPath(_ raw: String) -> String? {
        var path = raw
        guard HostPathSyntax.isAbsolute(path) else { return nil }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        guard !HostPathSyntax.components(path).contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return path
    }

    private static func isInsideFilesRoot(_ path: String) -> Bool {
        path == filesRoot || path.hasPrefix(filesRoot + "/")
    }

    private func filesRoots(_ request: HostServiceProtocol.FilesRoots) -> HostServiceProtocol.ServerMessage {
        .filesRootsResult(.init(
            requestId: request.requestId, roots: [.init(path: Self.filesRoot, isDefault: true)],
            addCommandExample: "purrdr file-roots add /path/to/folder", limits: Self.filesLimits))
    }

    private func filesList(_ request: HostServiceProtocol.FilesList) async -> HostServiceProtocol.ServerMessage {
        guard let path = Self.normalizedFilesPath(request.path) else { return filesError(request.requestId, .invalidMessage) }
        guard Self.isInsideFilesRoot(path) else { return filesError(request.requestId, .filesOutOfScope) }
        guard let items = await host.directoryItems(at: path) else { return filesError(request.requestId, .filesNotFound) }
        let sorted = items.sorted { $0.name.lowercased() == $1.name.lowercased() ? $0.name < $1.name : $0.name.lowercased() < $1.name.lowercased() }
        let limit = min(request.limit ?? Self.filesLimits.listPageSize, Self.filesLimits.listPageSize)
        let start = request.cursor.flatMap(Int.init) ?? 0
        let page = sorted.dropFirst(start).prefix(max(limit, 1))
        let entries = page.map {
            HostServiceProtocol.DirectoryEntry(
                name: $0.name, isDirectory: $0.isFolder, size: $0.isFolder ? nil : $0.size, modifiedAt: DemoFolders.modifiedAt)
        }
        return .filesListResult(.init(
            requestId: request.requestId, path: path, entries: entries,
            nextCursor: start + page.count < sorted.count ? String(start + page.count) : nil))
    }

    private func filesDownload(_ request: HostServiceProtocol.FilesDownload) async -> HostServiceProtocol.ServerMessage {
        guard let path = Self.normalizedFilesPath(request.path), request.offset >= 0, request.length > 0
        else { return filesError(request.requestId, .invalidMessage) }
        guard Self.isInsideFilesRoot(path) else { return filesError(request.requestId, .filesOutOfScope) }
        let found = await host.withFolders { folders in
            (folders.item(at: path), folders.body(at: path), folders.downloadVersion(at: path))
        }
        guard let item = found.0 else { return filesError(request.requestId, .filesNotFound) }
        guard !item.isFolder, let body = found.1, let version = found.2 else { return filesError(request.requestId, .filesNotFile) }
        if let sent = request.version, sent != version { return filesError(request.requestId, .filesVersionMismatch) }
        let end = min(request.offset + min(request.length, Self.filesLimits.downloadChunkBytes), body.count)
        let chunk = request.offset < body.count ? body.subdata(in: request.offset..<end) : Data()
        return .filesDownloadResult(.init(
            requestId: request.requestId, path: path, offset: request.offset, bytes: chunk.base64EncodedString(), size: body.count,
            version: version, endOfFile: end >= body.count))
    }

    /// 範圍檢查後的路徑;不在 Demo 的根目錄內回 `nil`(呼叫端回 `files_out_of_scope`)。
    private static func scopedPath(_ raw: String) -> String? {
        guard let path = normalizedFilesPath(raw), isInsideFilesRoot(path) else { return nil }
        return path
    }

    private static func itemResult(_ path: String, _ failure: HostServiceProtocol.ErrorCode?, destination: String? = nil) -> HostServiceProtocol.FilesItemResult {
        .init(path: path, ok: failure == nil, errorCode: failure, destinationPath: failure == nil ? destination : nil)
    }

    private func filesDelete(_ request: HostServiceProtocol.FilesDelete) async -> HostServiceProtocol.ServerMessage {
        let dryRun = request.dryRun == true
        let results = await host.withFolders { folders in
            request.paths.map { raw -> HostServiceProtocol.FilesItemResult in
                guard let path = Self.scopedPath(raw), path != Self.filesRoot else { return Self.itemResult(raw, .filesOutOfScope) }
                guard let counts = folders.counts(at: path) else { return Self.itemResult(raw, .filesNotFound) }
                if dryRun { return .init(path: raw, ok: true, files: counts.files, directories: counts.directories) }
                return Self.itemResult(raw, folders.delete(path))
            }
        }
        return .filesDeleteResult(.init(requestId: request.requestId, results: results))
    }

    private func filesRename(_ request: HostServiceProtocol.FilesRename) async -> HostServiceProtocol.ServerMessage {
        guard HostFileName.problem(with: request.newName) == nil else { return filesError(request.requestId, .invalidMessage) }
        guard let path = Self.scopedPath(request.path), path != Self.filesRoot else { return filesError(request.requestId, .filesOutOfScope) }
        let outcome = await host.withFolders { $0.rename(path, to: request.newName) }
        if let failure = outcome.failure { return filesError(request.requestId, failure) }
        return .filesRenameResult(.init(requestId: request.requestId, path: path, newPath: outcome.newPath))
    }

    private func filesMkdir(_ request: HostServiceProtocol.FilesMkdir) async -> HostServiceProtocol.ServerMessage {
        guard let path = Self.scopedPath(request.path) else { return filesError(request.requestId, .filesOutOfScope) }
        if let failure = await host.withFolders({ $0.makeDirectory(path) }) { return filesError(request.requestId, failure) }
        return .filesMkdirResult(.init(requestId: request.requestId, path: path))
    }

    private func filesTransfer(_ requestID: String, _ paths: [String], _ destinationDirectory: String, copying: Bool) async -> HostServiceProtocol.ServerMessage {
        guard let destination = Self.scopedPath(destinationDirectory) else { return filesError(requestID, .filesOutOfScope) }
        let results = await host.withFolders { folders in
            paths.map { raw -> HostServiceProtocol.FilesItemResult in
                guard let path = Self.scopedPath(raw), path != Self.filesRoot else { return Self.itemResult(raw, .filesOutOfScope) }
                let outcome = folders.transfer(path, into: destination, copying: copying)
                return Self.itemResult(raw, outcome.failure, destination: outcome.path)
            }
        }
        return copying ? .filesCopyResult(.init(requestId: requestID, results: results)) : .filesMoveResult(.init(requestId: requestID, results: results))
    }

    private func filesTextRead(_ request: HostServiceProtocol.FilesTextRead) async -> HostServiceProtocol.ServerMessage {
        guard let path = Self.scopedPath(request.path) else { return filesError(request.requestId, .filesOutOfScope) }
        let found = await host.withFolders { ($0.item(at: path), $0.body(at: path)) }
        guard let item = found.0 else { return filesError(request.requestId, .filesNotFound) }
        guard !item.isFolder, let body = found.1 else { return filesError(request.requestId, .filesNotFile) }
        if DemoFolders.isBinary(name: item.name) { return filesError(request.requestId, .filesNotUtf8) }
        let text = String(decoding: body, as: UTF8.self)
        return .filesTextReadResult(.init(requestId: request.requestId, path: path, text: text, version: DemoFolders.textVersion(of: text), size: body.count))
    }

    private func filesTextWrite(_ request: HostServiceProtocol.FilesTextWrite) async -> HostServiceProtocol.ServerMessage {
        guard let path = Self.scopedPath(request.path) else { return filesError(request.requestId, .filesOutOfScope) }
        if request.text.utf8.count > Self.filesLimits.textMaximumBytes { return filesError(request.requestId, .filesTooLarge) }
        switch await host.withFolders({ $0.writeText(request.text, to: path, expectedVersion: request.expectedVersion) }) {
        case .written(let version, let size):
            return .filesTextWriteResult(.init(requestId: request.requestId, path: path, status: .written, version: version, size: size))
        case .versionMismatch(let version, let size):
            return .filesTextWriteResult(.init(requestId: request.requestId, path: path, status: .versionMismatch, version: version, size: size))
        case .failed(let failure):
            return filesError(request.requestId, failure)
        }
    }

    // MARK: - You Should Know(#783)

    private func readYouShouldKnow(_ request: HostServiceProtocol.YouShouldKnowRead) async -> HostServiceProtocol.ServerMessage {
        let store = await host.protocolState.youShouldKnow
        if request.knownVersion == store.version {
            return .youShouldKnowReadResult(.init(requestId: request.requestId, found: true, unchanged: true, version: store.version))
        }
        return .youShouldKnowReadResult(.init(
            requestId: request.requestId, found: true, version: store.version, path: DemoFiles.youShouldKnowStore, store: store.text))
    }

    private func knewIt(_ request: HostServiceProtocol.YouShouldKnowKnewIt) async -> HostServiceProtocol.ServerMessage {
        await changeYouShouldKnow(
            .knewIt, requestID: request.requestId, session: request.sessionId, kind: request.kind, line: request.line,
            shownAt: request.shownAt, expectedVersion: request.expectedVersion)
    }

    /// 早就知道、略過、深入了解:比對版本與註記,套用同一份 store 規則後寫回。
    private func changeYouShouldKnow(
        _ action: YouShouldKnowAction, requestID: String, session: String, kind: String, line: String, shownAt: Int?, expectedVersion: String
    ) async -> HostServiceProtocol.ServerMessage {
        var store = await host.protocolState.youShouldKnow
        func failure(_ code: HostServiceProtocol.ErrorCode) -> HostServiceProtocol.ServerMessage {
            .errorMessage(.init(requestId: requestID, code: code, message: "you should know"))
        }
        guard expectedVersion == store.version else { return failure(.youShouldKnowConflict) }
        guard let parsed = YouShouldKnowStore(data: Data(store.text.utf8)),
            let current = parsed.note(forSession: session), current.kind.rawValue == kind, current.line == line,
            current.shownAt == shownAt.map(Double.init),
            let updated = try? parsed.applying(action, to: current, now: Date())
        else { return failure(.youShouldKnowNoteChanged) }
        store.original = store.original ?? store.text
        store.text = String(decoding: updated, as: UTF8.self)
        store.revision += 1
        await host.updateProtocolState { $0.youShouldKnow = store }
        switch action {
        case .knewIt: return .youShouldKnowKnewItResult(.init(requestId: requestID, version: store.version))
        case .dismiss: return .youShouldKnowDismissResult(.init(requestId: requestID, version: store.version))
        case .learnMore: return .youShouldKnowLearnMoreResult(.init(requestId: requestID, version: store.version))
        }
    }

    // MARK: - 回覆

    private func reply(_ message: HostServiceProtocol.ServerMessage) {
        guard !isClosed, let data = try? JSONEncoder().encode(message) else { return }
        outbox.yield(.text(String(decoding: data, as: UTF8.self)))
    }

    private func replyUnsupported(requestID: String?) {
        reply(.errorMessage(.init(
            requestId: requestID, code: .herdrError, message: DemoHost.unsupportedMessage, herdrCode: "demo_unsupported")))
    }

    private func replyHerdrError(requestID: String, error: [String: Any]) {
        reply(.errorMessage(.init(
            requestId: requestID, code: .herdrError, message: error["message"] as? String ?? "", herdrCode: error["code"] as? String)))
    }

    private static func requestID(of message: HostServiceProtocol.ClientMessage) -> String? {
        guard let data = try? JSONEncoder().encode(message) else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["request_id"] as? String
    }

    // MARK: - herdr snapshot → Agent 列表

    private static func agentsList(from snapshot: [String: Any], requestID: String) -> HostServiceProtocol.AgentsListResult {
        func decode<T: Decodable>(_ key: String, as type: T.Type) -> [T]? {
            guard let value = snapshot[key], let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return try? JSONDecoder().decode([T].self, from: data)
        }
        let agents = (snapshot["agents"] as? [[String: Any]] ?? []).map { entry in
            // Demo 扮演主機:示範聊天都有使用者取的名字(Codex 的終端機標題是「名稱 | 資料夾」,取名稱)。
            var userTitle = (entry["terminal_title_stripped"] as? String)?.trimmingCharacters(in: .whitespaces)
            if (entry["agent"] as? String).map(AgentID.init(herdrName:)) == .codex, let range = userTitle?.range(of: " | ", options: .backwards) {
                userTitle = userTitle.map { String($0[..<range.lowerBound]) }
            }
            let hasTitle = userTitle?.isEmpty == false
            return HostServiceProtocol.Agent(
                paneId: entry["pane_id"] as? String ?? "", workspaceId: entry["workspace_id"] as? String ?? "",
                tabId: entry["tab_id"] as? String ?? "", agent: entry["agent"] as? String,
                status: HostServiceProtocol.AgentStatus(rawValue: entry["agent_status"] as? String ?? "") ?? .unknown,
                title: entry["terminal_title_stripped"] as? String, titleIsDefault: !hasTitle, sessionTitle: hasTitle ? userTitle : nil,
                cwd: entry["cwd"] as? String,
                session: (entry["agent_session"] as? [String: Any]).flatMap(session(from:)))
        }
        return HostServiceProtocol.AgentsListResult(
            requestId: requestID, workspaces: decode("workspaces", as: HostServiceProtocol.Workspace.self) ?? [],
            tabs: decode("tabs", as: HostServiceProtocol.Tab.self), panes: decode("panes", as: HostServiceProtocol.Pane.self),
            layouts: decode("layouts", as: HostServiceProtocol.Layout.self), agents: agents)
    }

    /// 多來源的示範:一段在 Orca 裡的對話(能讀、送訊息、停止),沒有 herdr 的 Workspace 與 Tab。來源不可用時對話留著,
    /// 狀態未知、沒有能力與參照(purrdr.host#ADR-0042)。
    private static func appendOrca(
        to result: inout HostServiceProtocol.AgentsListResult, state: HostServiceProtocol.AgentSourceState, isWorking: Bool,
        isWaiting: Bool
    ) {
        let isAvailable = state == .available
        result.agents.append(.init(
            paneId: DemoTranscripts.orca.paneID, workspaceId: "", tabId: "", agent: "claude", status: isAvailable ? (isWaiting ? .blocked : isWorking ? .working : .idle) : .unknown, titleIsDefault: false,
            sessionTitle: "Tidy seed list", cwd: DemoTranscripts.orca.cwd,
            session: .init(source: "orca", agent: "claude", kind: "id", value: DemoTranscripts.orca.sessionID),
            source: "orca", sourceName: "Orca", capabilities: isAvailable ? [.read, .send, .answer, .stop] : [], conversation: isAvailable ? DemoTranscripts.orcaReference : nil))
        // 另一個讀不了對話的:只能看畫面與輸入。
        result.agents.append(.init(
            paneId: DemoTranscripts.orcaTerminalPaneID, workspaceId: "", tabId: "", agent: "codex", status: isAvailable ? .idle : .unknown, titleIsDefault: false,
            sessionTitle: "Plan garden beds", cwd: DemoTranscripts.orca.cwd,
            source: "orca", sourceName: "Orca", capabilities: isAvailable ? [.terminal] : []))
        // 群組成員:送出的訊息貼到群組。
        result.agents.append(.init(
            paneId: DemoTranscripts.groupMember.paneID, workspaceId: "", tabId: "", agent: "claude", status: isAvailable ? .idle : .unknown, titleIsDefault: false,
            sessionTitle: "Watering rota", cwd: DemoTranscripts.groupMember.cwd,
            session: .init(source: "orca", agent: "claude", kind: "id", value: DemoTranscripts.groupMember.sessionID),
            source: "orca", sourceName: "Orca", capabilities: isAvailable ? [.read, .postToGroup] : [],
            chatKind: .botGroup, groupName: DemoTranscripts.groupName, conversation: isAvailable ? DemoTranscripts.groupReference : nil))
        result.agentSources = [.init(id: "orca", name: "Orca", state: state)]
    }

    /// 從手機新增的聊天(#1712)。
    private static func appendCreated(
        to result: inout HostServiceProtocol.AgentsListResult, chats: [DemoCreations.Chat], state: HostServiceProtocol.AgentSourceState
    ) {
        let isAvailable = state == .available
        for chat in chats {
            let session = DemoCreations.session(chat.number)
            result.agents.append(.init(
                paneId: session.paneID, workspaceId: "", tabId: "", agent: chat.agent,
                status: isAvailable ? (chat.isWorking ? .working : .idle) : .unknown,
                titleIsDefault: false, sessionTitle: chat.title, cwd: session.cwd,
                session: .init(source: "orca", agent: chat.agent, kind: "id", value: session.sessionID),
                source: "orca", sourceName: "Orca",
                capabilities: !isAvailable ? [] : chat.opensTerminal ? [.terminal] : [.read, chat.groupName == nil ? .send : .postToGroup, .stop],
                chatKind: chat.kind, groupName: chat.groupName,
                conversation: isAvailable && !chat.opensTerminal ? DemoCreations.referencePrefix + String(chat.number) : nil))
        }
    }

    private static func session(from entry: [String: Any]) -> HostServiceProtocol.AgentSession? {
        guard let source = entry["source"] as? String, let agent = entry["agent"] as? String,
              let kind = entry["kind"] as? String, let value = entry["value"] as? String else { return nil }
        return .init(source: source, agent: agent, kind: kind, value: value)
    }
}
