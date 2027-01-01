import Foundation
import PurrdrCore

// herdr NDJSON 的 wire 解析(只給測試替身用,#783):錄製的 herdr 回應(`Fixtures/`)經它判讀成型別化的值,
// 讓假的主機連線與假的主機服務能以真實主機的資料為底。出貨的 target 不再有這一層——app 只說主機服務協定,
// herdr 的 NDJSON 由主機服務(Rust)處理。

/// 一次一行回應的 herdr 傳輸(測試把錄製的回應交給解析層用)。
protocol HerdrWire: Sendable {
    func herdrRequest(_ request: Data, deadline: Duration) async throws -> Data
    func herdrEvents(_ request: Data) async throws -> AsyncThrowingStream<Data, any Error>
    func checksSendExpectations() async -> Bool
}

/// herdr NDJSON 的 wire 實作(SSH 連線方式用,ADR-0015):請求一行 NDJSON 進、回應一行出,事件逐行。
/// HTTPS 直接對應主機服務訊息,不經這裡;wire format(snake_case)只在這個檔案處理。
struct HerdrWireClient: Sendable {
    private let wire: any HerdrWire

    init(wire: any HerdrWire) {
        self.wire = wire
    }

    /// `snapshot()` 的 herdr NDJSON 實作(SSH 的型別化操作用)。
    func snapshot() async throws -> HostSnapshot {
        let result = try await request(method: "session.snapshot", as: SnapshotResult.self)
        return result.snapshot.hostSnapshot
    }

    func ping() async throws -> String {
        try await request(method: "ping", as: PingResult.self).version
    }

    func integrations() async throws -> [AgentIntegration] {
        try await request(method: "integration.list", as: IntegrationListResult.self).integrations.map {
            AgentIntegration(
                target: $0.target, label: $0.label ?? $0.target,
                state: AgentIntegration.State(rawValue: $0.state ?? "") ?? .unknown, available: $0.available ?? false)
        }
    }

    func reportPresence(paneID: String, model: String?, seq: UInt64) async throws {
        var tokens = ["phone": "on"]
        if let model, !model.isEmpty { tokens["model"] = String(model.prefix(80)) }
        let params = ReportMetadataParams(paneID: paneID, source: "purrdr:presence", tokens: tokens, ttlMs: 45_000, seq: seq)
        _ = try await request(method: "pane.report_metadata", params: params, as: TypedResult.self)
    }

    /// `readPane` 的 herdr NDJSON 實作。
    func readPane(paneID: String, lines: Int, format: PaneReadFormat) async throws -> String {
        let params = PaneReadParams(paneID: paneID, source: format == .unwrappedText ? "recent_unwrapped" : "visible", lines: lines, format: format == .ansi ? "ansi" : nil)
        let result = try await request(method: "pane.read", params: params, as: PaneReadResult.self)
        return result.read.text
    }

    /// `subscribe` 的 herdr NDJSON 實作。
    func subscribe(_ subscriptions: [EventSubscription]) async throws -> AsyncThrowingStream<HerdrEvent, any Error> {
        let lines = try await wire.herdrEvents(Self.requestLine(method: "events.subscribe", params: SubscribeParams(subscriptions: subscriptions)))
        let (events, continuation) = AsyncThrowingStream<HerdrEvent, any Error>.makeStream()
        let reader = Task {
            do {
                var started = false
                for try await line in lines {
                    guard let event = try Self.decodeStreamLine(line, started: started) else { continue }
                    if event == .subscriptionStarted { started = true }
                    continuation.yield(event)
                }
                guard started else { throw HerdrError.noResponse(exitCode: nil, stderr: "") }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in reader.cancel() }
        return events
    }

    /// 一行事件串流的內容(已過 ack):事件、`nil`(看不懂的行略過),或錯誤 envelope(丟出)。測試的假連線用它把事件行換成型別化事件。
    static func decodeEventLine(_ line: Data) throws -> HerdrEvent? {
        try decodeStreamLine(line, started: true)
    }

    /// 事件串流從第一行起逐行判讀(ack 之前看不懂的行算失敗);測試的假連線把錄製的回應換成型別化事件用。
    static func decodeEventStream(_ line: Data, started: Bool) throws -> HerdrEvent? {
        try decodeStreamLine(line, started: started)
    }

    /// 串流中的一行:ack、事件，或錯誤 envelope(丟出)。ack 之後看不懂的行略過。
    private static func decodeStreamLine(_ line: Data, started: Bool) throws -> HerdrEvent? {
        guard let decoded = try? JSONDecoder().decode(StreamLine.self, from: line) else {
            if started { return nil }
            throw HerdrError.malformedResponse
        }
        if let error = decoded.error { throw HerdrError.herdr(code: error.code, message: error.message) }
        if decoded.result?.type == "subscription_started" { return .subscriptionStarted }
        if let name = decoded.event { return .event(name: name, paneID: decoded.data?.paneID) }
        return nil
    }

    func renameWorkspace(_ workspaceID: String, to label: String) async throws {
        _ = try await request(method: "workspace.rename", params: RenameParams(workspaceID: workspaceID, label: label), as: TypedResult.self)
    }

    func renameTab(_ tabID: String, to label: String) async throws {
        _ = try await request(method: "tab.rename", params: TabRenameParams(tabID: tabID, label: label), as: TypedResult.self)
    }

    func closeTab(_ tabID: String) async throws {
        _ = try await request(method: "tab.close", params: TabIDParams(tabID: tabID), as: TypedResult.self)
    }

    func closeWorkspace(_ workspaceID: String) async throws {
        _ = try await request(method: "workspace.close", params: WorkspaceIDParams(workspaceID: workspaceID), as: TypedResult.self)
    }

    func createWorktree(from workspaceID: String, branch: String) async throws -> CreatedWorkspace {
        let result = try await request(
            method: "worktree.create", params: WorktreeCreateParams(workspaceID: workspaceID, branch: branch), as: WorktreeCreatedResult.self
        )
        return CreatedWorkspace(workspaceID: result.workspace.workspaceID, rootPaneID: result.rootPane.paneID)
    }

    func createWorkspace(cwd: String, label: String?) async throws -> NewWorkspace {
        let result = try await request(
            method: "workspace.create", params: WorkspaceCreateParams(cwd: cwd, label: label), as: WorktreeCreatedResult.self,
            deadline: HerdrClient.createDeadline)
        return NewWorkspace(
            workspace: CreatedWorkspace(workspaceID: result.workspace.workspaceID, rootPaneID: result.rootPane.paneID),
            rootTabID: result.rootPane.tabID)
    }

    func createTab(in workspaceID: String, label: String?) async throws -> CreatedTab {
        let result = try await request(
            method: "tab.create", params: TabCreateParams(workspaceID: workspaceID, label: label), as: TabCreatedResult.self,
            deadline: HerdrClient.createDeadline)
        return CreatedTab(workspaceID: workspaceID, tabID: result.tab.tabID, rootPaneID: result.rootPane.paneID)
    }

    func startAgent(_ start: AgentStartRequest) async throws -> Bool {
        let params = AgentStartParams(
            name: start.name, kind: start.kind, paneID: start.paneID, args: start.arguments.isEmpty ? nil : start.arguments,
            resumeSession: start.resumeSession, timeoutMs: Self.milliseconds(start.timeout))
        let result = try await request(method: "agent.start", params: params, as: AgentStartResult.self, deadline: HerdrClient.startDeadline(timeout: start.timeout))
        return result.agent?.launchPending != true
    }

    func agentLaunchState(target: String) async throws -> AgentLaunchState {
        let result = try await request(method: "agent.get", params: AgentGetParams(target: target), as: AgentGetResult.self)
        var state = AgentLaunchState(
            status: result.agent?.agentStatus.flatMap(AgentStatus.init(rawValue:)), launchPending: result.agent?.launchPending == true,
            interactiveReady: result.agent?.interactiveReady)
        // agent 結束後 herdr 仍可能回 launch_pending(#745):還在啟動時才多看一次前景行程。
        if !state.isReady, !state.isBlocked {
            state.shellInForeground = try? await shellInForeground(paneID: target)
        }
        return state
    }

    /// `pane.process_info`:前景行程群組就是 shell 自己,代表 pane 回到提示字元。
    /// Windows 的回報不可靠(PowerShell 跑 .ps1 shim 時 agent 還在,前景仍是 shell),回 `nil`。
    private func shellInForeground(paneID: String) async throws -> Bool? {
        let result = try await request(method: "pane.process_info", params: PaneProcessInfoParams(paneID: paneID), as: PaneProcessInfoResult.self)
        let info = result.processInfo
        let isWindows = info.foregroundProcesses.contains { process in
            process.name.lowercased().hasSuffix(".exe") || HostPathSyntax.isWindowsDrivePath(process.argv0 ?? "")
        }
        guard !isWindows, let shellPID = info.shellPID, let foregroundGroup = info.foregroundProcessGroupID else { return nil }
        return foregroundGroup == shellPID
    }

    func listSessions(cwd: String, agent: String) async throws -> [ResumableSession] {
        let result = try await request(method: "sessions.list", params: SessionsListParams(cwd: cwd, agentKind: agent), as: SessionsListResult.self)
        return result.sessions.map { entry in
            ResumableSession(
                id: entry.id, modified: try? Date(entry.modified, strategy: .iso8601),
                summary: entry.summary.flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    func prompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply {
        let params = Expecting(
            PromptParams(
                target: target, text: text,
                wait: wait.map { PromptParams.Wait(until: ["working", "blocked"], timeoutMs: Self.milliseconds($0)) }),
            await checked(expecting))
        let result = try await request(
            method: "agent.prompt", params: params, as: PromptResult.self, deadline: HerdrClient.promptDeadline(wait: wait))
        return PromptReply(writtenOnly: result.delivery == "written_to_pty")
    }

    func waitForAgent(target: String, until: [AgentStatus], timeout: Duration) async throws -> Bool {
        let params = WaitParams(target: target, until: until.map(\.rawValue), timeoutMs: Self.milliseconds(timeout))
        do {
            _ = try await request(method: "agent.wait", params: params, as: TypedResult.self, deadline: timeout + HostCommandDeadline.standard)
            return true
        } catch HerdrError.herdr(code: "timeout", _) {
            return false
        }
    }

    /// `sendKeys` 的 herdr NDJSON 實作。
    func sendKeys(paneID: String, keys: [String], expecting: SendExpectation) async throws {
        _ = try await request(method: "pane.send_keys", params: Expecting(SendKeysParams(paneID: paneID, keys: keys), await checked(expecting)), as: TypedResult.self)
    }

    /// `sendText` 的 herdr NDJSON 實作。
    func sendText(paneID: String, text: String, expecting: SendExpectation) async throws {
        _ = try await request(method: "pane.send_text", params: Expecting(SendTextParams(paneID: paneID, text: text), await checked(expecting)), as: TypedResult.self)
    }

    /// 主機會比對時才帶比對欄位;herdr(SSH 主機)與舊版主機服務不認得它們。
    private func checked(_ expectation: SendExpectation) async -> SendExpectation {
        guard !expectation.isEmpty, await wire.checksSendExpectations() else { return .none }
        return expectation
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    private func request<Result: Decodable>(
        method: String, params: some Encodable = NoParams(), as: Result.Type, deadline: Duration = HostCommandDeadline.standard
    ) async throws -> Result {
        let line = try await wire.herdrRequest(Self.requestLine(method: method, params: params), deadline: deadline)
        return try Self.decode(line, as: Result.self)
    }

    /// 一行請求(結尾換行)。請求 id 固定是 `purrdr:<method>`:一個 bridge 程序只處理一個請求。
    private static func requestLine(method: String, params: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(WireRequest(id: "purrdr:\(method)", method: method, params: params)) + [0x0A]
    }

    private static func decode<Result: Decodable>(_ line: Data, as: Result.Type) throws -> Result {
        let envelope: Envelope<Result>
        do {
            envelope = try JSONDecoder().decode(Envelope<Result>.self, from: line)
        } catch {
            throw HerdrError.malformedResponse
        }
        if let error = envelope.error { throw HerdrError.herdr(code: error.code, message: error.message) }
        guard let result = envelope.result else { throw HerdrError.malformedResponse }
        return result
    }
}

// MARK: - wire format(只在這裡處理 snake_case)

private struct WireRequest<Params: Encodable>: Encodable {
    var id: String
    var method: String
    var params: Params
}

private struct NoParams: Encodable {}

/// 送出類請求的參數加上送出前比對(#304):`SendExpectation` 直接編碼成 `expected_session`(沒有就不編碼),
/// 各請求的參數型別不必逐欄重複。
private struct Expecting<Base: Encodable>: Encodable {
    var base: Base
    var expectation: SendExpectation

    init(_ base: Base, _ expectation: SendExpectation) {
        self.base = base
        self.expectation = expectation
    }

    func encode(to encoder: any Encoder) throws {
        try base.encode(to: encoder)
        try expectation.encode(into: encoder)
    }
}

private struct PromptParams: Encodable {
    var target: String
    var text: String
    var wait: Wait?

    struct Wait: Encodable {
        var until: [String]
        var timeoutMs: Int

        enum CodingKeys: String, CodingKey {
            case until
            case timeoutMs = "timeout_ms"
        }
    }
}

private struct PromptResult: Decodable {
    var type: String?
    var delivery: String?
}

private struct WaitParams: Encodable {
    var target: String
    var until: [String]
    var timeoutMs: Int

    enum CodingKeys: String, CodingKey {
        case target
        case until
        case timeoutMs = "timeout_ms"
    }
}

private struct SendKeysParams: Encodable {
    var paneID: String
    var keys: [String]

    enum CodingKeys: String, CodingKey {
        case paneID = "pane_id"
        case keys
    }
}

private struct SendTextParams: Encodable {
    var paneID: String
    var text: String

    enum CodingKeys: String, CodingKey {
        case paneID = "pane_id"
        case text
    }
}

private struct WorkspaceIDParams: Encodable {
    var workspaceID: String

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
    }
}

private struct TabIDParams: Encodable {
    var tabID: String

    enum CodingKeys: String, CodingKey {
        case tabID = "tab_id"
    }
}

private struct TabCreateParams: Encodable {
    var workspaceID: String
    var label: String?
    var focus = false

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case label, focus
    }
}

private struct TabCreatedResult: Decodable {
    var tab: Tab
    var rootPane: RootPane

    struct Tab: Decodable {
        var tabID: String

        enum CodingKeys: String, CodingKey { case tabID = "tab_id" }
    }

    struct RootPane: Decodable {
        var paneID: String

        enum CodingKeys: String, CodingKey { case paneID = "pane_id" }
    }

    enum CodingKeys: String, CodingKey {
        case tab
        case rootPane = "root_pane"
    }
}

private struct TabRenameParams: Encodable {
    var tabID: String
    var label: String

    enum CodingKeys: String, CodingKey {
        case tabID = "tab_id"
        case label
    }
}

private struct RenameParams: Encodable {
    var workspaceID: String
    var label: String

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case label
    }
}

private struct WorktreeCreateParams: Encodable {
    var workspaceID: String
    var branch: String
    var focus = false

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case branch
        case focus
    }
}

private struct WorkspaceCreateParams: Encodable {
    var cwd: String
    var label: String?
    var focus = false
}

private struct AgentStartParams: Encodable {
    var name: String
    var kind: String
    var paneID: String
    var args: [String]?
    var resumeSession: String?
    var timeoutMs: Int

    enum CodingKeys: String, CodingKey {
        case name, kind, args
        case paneID = "pane_id"
        case resumeSession = "resume_session"
        case timeoutMs = "timeout_ms"
    }
}

private struct SessionsListParams: Encodable {
    var cwd: String
    var agentKind: String

    enum CodingKeys: String, CodingKey {
        case cwd
        case agentKind = "agent_kind"
    }
}

private struct SessionsListResult: Decodable {
    struct Entry: Decodable {
        var id: String
        var modified: String
        var summary: String?
    }

    var sessions: [Entry]
}

/// `workspace_created` 與 `worktree_created` 共用:都有 workspace 與 root_pane。
private struct WorktreeCreatedResult: Decodable {
    var workspace: WireWorkspace
    var rootPane: RootPane

    struct RootPane: Decodable {
        var paneID: String
        var tabID: String?

        enum CodingKeys: String, CodingKey {
            case paneID = "pane_id"
            case tabID = "tab_id"
        }
    }

    enum CodingKeys: String, CodingKey {
        case workspace
        case rootPane = "root_pane"
    }
}

private struct ReportMetadataParams: Encodable {
    var paneID: String
    var source: String
    var tokens: [String: String]
    var ttlMs: Int
    var seq: UInt64

    enum CodingKeys: String, CodingKey {
        case paneID = "pane_id"
        case source
        case tokens
        case ttlMs = "ttl_ms"
        case seq
    }
}

private struct PaneReadParams: Encodable {
    var paneID: String
    var source: String
    var lines: Int
    /// `nil` 時不送(herdr 預設 `text`),既有請求的 bytes 不變。
    var format: String?

    enum CodingKeys: String, CodingKey {
        case paneID = "pane_id"
        case source
        case lines
        case format
    }
}

private struct PaneProcessInfoParams: Encodable {
    var paneID: String

    enum CodingKeys: String, CodingKey { case paneID = "pane_id" }
}

/// `pane.process_info` 的成功回應;只讀判斷前景是不是 shell 需要的欄位。
private struct PaneProcessInfoResult: Decodable {
    var processInfo: Info

    struct Info: Decodable {
        var shellPID: Int?
        var foregroundProcessGroupID: Int?
        var foregroundProcesses: [ForegroundProcess]

        enum CodingKeys: String, CodingKey {
            case shellPID = "shell_pid"
            case foregroundProcessGroupID = "foreground_process_group_id"
            case foregroundProcesses = "foreground_processes"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            shellPID = try container.decodeIfPresent(Int.self, forKey: .shellPID)
            foregroundProcessGroupID = try container.decodeIfPresent(Int.self, forKey: .foregroundProcessGroupID)
            foregroundProcesses = try container.decodeIfPresent([ForegroundProcess].self, forKey: .foregroundProcesses) ?? []
        }
    }

    struct ForegroundProcess: Decodable {
        var name: String
        var argv0: String?
    }

    enum CodingKeys: String, CodingKey { case processInfo = "process_info" }
}

private struct PaneReadResult: Decodable {
    struct Read: Decodable {
        var text: String
    }

    var read: Read
}

private struct AgentGetParams: Encodable {
    var target: String
}

private struct AgentGetResult: Decodable {
    var agent: Agent?

    struct Agent: Decodable {
        var agentStatus: String?
        var launchPending: Bool?
        var interactiveReady: Bool?

        enum CodingKeys: String, CodingKey {
            case agentStatus = "agent_status"
            case launchPending = "launch_pending"
            case interactiveReady = "interactive_ready"
        }
    }
}

/// `agent.start` 的成功回應;只讀 `launch_pending`(還沒就緒)。
private struct AgentStartResult: Decodable {
    var agent: Agent?

    struct Agent: Decodable {
        var launchPending: Bool?

        enum CodingKeys: String, CodingKey { case launchPending = "launch_pending" }
    }
}

/// 只有 `{"type":…}` 的結果(例如 `{"type":"ok"}`)。
private struct TypedResult: Decodable {
    var type: String?
}

private struct SubscribeParams: Encodable {
    var subscriptions: [EventSubscription]
}

extension EventSubscription: Encodable {
    private enum CodingKeys: String, CodingKey {
        case type
        case paneID = "pane_id"
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type.rawValue, forKey: .type)
        try container.encodeIfPresent(paneID, forKey: .paneID)
    }
}

/// 訂閱串流的一行:`{id,result:{type:"subscription_started"}}`、`{event,data}` 或 `{id,error}`。
private struct StreamLine: Decodable {
    var result: Started?
    var error: WireError?
    var event: String?
    var data: EventData?

    struct Started: Decodable {
        var type: String?
    }

    /// 有些事件的 pane id 在頂層，有些包在 `pane` 物件內。
    struct EventData: Decodable {
        var paneID: String?

        private enum CodingKeys: String, CodingKey {
            case paneID = "pane_id"
            case pane
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let nested = try? container.nestedContainer(keyedBy: CodingKeys.self, forKey: .pane)
            paneID = (try? container.decodeIfPresent(String.self, forKey: .paneID))
                ?? (try? nested?.decodeIfPresent(String.self, forKey: .paneID))
        }
    }
}

private struct Envelope<Result: Decodable>: Decodable {
    var result: Result?
    var error: WireError?
}

private struct WireError: Decodable {
    var code: String
    var message: String
}

private struct PingResult: Decodable {
    var version: String
}

private struct IntegrationListResult: Decodable {
    var integrations: [WireIntegration]
}

private struct WireIntegration: Decodable {
    var target: String
    var label: String?
    var available: Bool?
    var state: String?
}

private struct SnapshotResult: Decodable {
    var snapshot: WireSnapshot
}

private struct WireSnapshot: Decodable {
    var version: String
    var workspaces: [WireWorkspace]?
    var agents: [WireAgent]?
    var tabs: [WireTab]?
    var panes: [WirePane]?
    var layouts: [WireLayout]?

    var hostSnapshot: HostSnapshot {
        let labels = Dictionary((workspaces ?? []).map { ($0.workspaceID, $0.label) }, uniquingKeysWith: { first, _ in first })
        return HostSnapshot(
            version: version,
            workspaces: (workspaces ?? []).map {
                Workspace(id: $0.workspaceID, number: $0.number ?? 0, label: $0.label.nonEmpty, activeTabID: $0.activeTabID.nonEmpty)
            },
            agents: (agents ?? []).map { $0.agent(workspaceLabel: labels[$0.workspaceID] ?? nil) },
            tabs: (tabs ?? []).map { Tab(id: $0.tabID, workspaceID: $0.workspaceID, number: $0.number ?? 0, label: $0.label.nonEmpty) },
            panes: (panes ?? []).map(\.pane),
            layouts: layouts?.map(\.tabLayout)
        )
    }
}

private struct WireTab: Decodable {
    var tabID: String
    var workspaceID: String
    var number: Int?
    var label: String?

    enum CodingKeys: String, CodingKey {
        case tabID = "tab_id"
        case workspaceID = "workspace_id"
        case number
        case label
    }
}

private struct WirePane: Decodable {
    var paneID: String
    var workspaceID: String
    var tabID: String
    var agent: String?
    var cwd: String?
    var label: String?
    var terminalTitleStripped: String?
    var restoreError: String?

    enum CodingKeys: String, CodingKey {
        case paneID = "pane_id"
        case workspaceID = "workspace_id"
        case tabID = "tab_id"
        case agent
        case cwd
        case label
        case terminalTitleStripped = "terminal_title_stripped"
        case restoreError = "restore_error"
    }

    var pane: Pane {
        Pane(
            id: paneID, workspaceID: workspaceID, tabID: tabID, agentKind: agent.nonEmpty, cwd: cwd.nonEmpty,
            label: label.nonEmpty, terminalTitle: terminalTitleStripped.nonEmpty, restoreError: restoreError.nonEmpty
        )
    }
}

private struct WireLayout: Decodable {
    var workspaceID: String
    var tabID: String
    var zoomed: Bool?
    var focusedPaneID: String?
    var panes: [WirePaneRect]?

    struct WirePaneRect: Decodable {
        var paneID: String
        var rect: WireRect

        enum CodingKeys: String, CodingKey {
            case paneID = "pane_id"
            case rect
        }
    }

    struct WireRect: Decodable {
        var x: Int
        var y: Int
        var width: Int
        var height: Int
    }

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case tabID = "tab_id"
        case zoomed
        case focusedPaneID = "focused_pane_id"
        case panes
    }

    var tabLayout: TabLayout {
        TabLayout(
            workspaceID: workspaceID, tabID: tabID, zoomed: zoomed ?? false, focusedPaneID: focusedPaneID.nonEmpty,
            panes: (panes ?? []).map {
                TabLayout.PaneRect(paneID: $0.paneID, rect: GridRect(x: $0.rect.x, y: $0.rect.y, width: $0.rect.width, height: $0.rect.height))
            }
        )
    }
}

private struct WireWorkspace: Decodable {
    var workspaceID: String
    var number: Int?
    var label: String?
    var activeTabID: String?

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case number
        case label
        case activeTabID = "active_tab_id"
    }
}

private struct WireAgent: Decodable {
    var paneID: String
    var workspaceID: String
    var agent: String?
    var agentStatus: String?
    var name: String?
    var terminalTitleStripped: String?
    var title: String?
    var inputPending: Bool?
    var cwd: String?
    var tabID: String?
    var agentSession: WireSession?

    struct WireSession: Decodable {
        var kind: String?
        var value: String?
    }

    enum CodingKeys: String, CodingKey {
        case paneID = "pane_id"
        case workspaceID = "workspace_id"
        case agent
        case agentStatus = "agent_status"
        case name
        case terminalTitleStripped = "terminal_title_stripped"
        case title
        case inputPending = "input_pending"
        case cwd
        case tabID = "tab_id"
        case agentSession = "agent_session"
    }

    func agent(workspaceLabel: String?) -> Agent {
        // 扮演主機:預設標題判斷在主機(`title_is_default`、`session_title`),app 只讀。
        let reading = HostSideDisplayFields.sessionTitle(agent: agent, herdrTitle: title.nonEmpty, terminalTitle: terminalTitleStripped.nonEmpty)
        return Agent(
            paneID: paneID,
            workspaceID: workspaceID,
            kind: agent ?? "",
            status: agentStatus.flatMap(AgentStatus.init(rawValue:)) ?? .unknown,
            name: name.nonEmpty,
            terminalTitle: terminalTitleStripped.nonEmpty,
            titleIsDefault: reading.isDefault,
            userTitle: reading.title,
            inputPending: inputPending ?? false,
            workspaceLabel: workspaceLabel.nonEmpty,
            cwd: cwd.nonEmpty,
            session: agentSession.flatMap { wire in
                guard let kind = wire.kind, let value = wire.value else { return nil }
                return AgentSessionReference(kind: kind, value: value)
            },
            tabID: tabID.nonEmpty
        )
    }
}

private extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}
