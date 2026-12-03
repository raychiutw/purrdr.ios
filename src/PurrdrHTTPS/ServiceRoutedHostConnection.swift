import Foundation
import PurrdrCore

/// SSH 主機的連線:所有主機操作都經主機服務(SSH 橋接;對話紀錄由 `ChatRoutedHostConnection` 接走,#754、#783、ADR-0018)。
/// `legacy`(SSH 連線)只留通道本身的生命週期:keepalive 與斷線。
public struct ServiceRoutedHostConnection: ForwardingHostConnection {
    public let base: any HostConnection
    let hostService: any HostConnection

    public init(legacy: any HostConnection, hostService: any HostConnection) {
        base = legacy
        self.hostService = hostService
    }

    public func readSnapshot() async throws -> HostSnapshot { try await hostService.readSnapshot() }

    public func herdrVersion() async throws -> String { try await hostService.herdrVersion() }

    public func hostServiceID() async throws -> String? { try await hostService.hostServiceID() }

    public func subscribeToEvents(_ subscriptions: [EventSubscription]) async throws -> AsyncThrowingStream<HerdrEvent, any Error> {
        try await hostService.subscribeToEvents(subscriptions)
    }

    /// Pane 終端機走主機服務(#756);主機服務缺失或太舊時丟錯誤，不退回 SSH 的終端機指令。
    public func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool) async throws -> PaneTerminalConnection {
        try await hostService.openPaneTerminal(target: target, columns: columns, rows: rows, takeover: takeover)
    }

    /// SSH 本身沒有主機服務版本:取自橋接的主機服務,新增聊天等才走主機服務的就緒判斷與版本門檻(#783)。
    public func hostServiceVersion() async throws -> String? { try await hostService.hostServiceVersion() }

    // MARK: - workspace、tab、啟動 Agent、續接清單(#783):協定已有對應訊息,不再經 SSH 的 herdr wire

    public func renameWorkspace(_ workspaceID: String, to label: String) async throws {
        try await hostService.renameWorkspace(workspaceID, to: label)
    }

    public func renameTab(_ tabID: String, to label: String) async throws { try await hostService.renameTab(tabID, to: label) }

    public func closeTab(_ tabID: String) async throws { try await hostService.closeTab(tabID) }

    public func closeWorkspace(_ workspaceID: String) async throws { try await hostService.closeWorkspace(workspaceID) }

    public func createWorktree(from workspaceID: String, branch: String) async throws -> CreatedWorkspace {
        try await hostService.createWorktree(from: workspaceID, branch: branch)
    }

    public func createWorkspace(cwd: String, label: String?) async throws -> NewWorkspace {
        try await hostService.createWorkspace(cwd: cwd, label: label)
    }

    public func createTab(in workspaceID: String, label: String?) async throws -> CreatedTab {
        try await hostService.createTab(in: workspaceID, label: label)
    }

    public func startAgent(_ request: AgentStartRequest) async throws -> Bool { try await hostService.startAgent(request) }

    public func agentLaunchState(target: String) async throws -> AgentLaunchState {
        try await hostService.agentLaunchState(target: target)
    }

    public func listSessions(cwd: String, agent: String) async throws -> [ResumableSession] {
        try await hostService.listSessions(cwd: cwd, agent: agent)
    }

    public func waitForAgent(target: String, until: [AgentStatus], timeout: Duration) async throws -> Bool {
        try await hostService.waitForAgent(target: target, until: until, timeout: timeout)
    }

    // MARK: - 其餘操作也走主機服務(#783):舊路徑(SSH 的 herdr wire 與主機腳本)只剩連線測試與通道本身的 keepalive

    public func isReadOnlyDevice() async throws -> Bool { try await hostService.isReadOnlyDevice() }

    public func checksSendExpectations() async -> Bool { await hostService.checksSendExpectations() }

    public func listIntegrations() async throws -> [AgentIntegration] { try await hostService.listIntegrations() }

    // `reportPresence`(「手機正在看」,F5.13)協定沒有對應訊息:仍經 SSH 的 herdr wire,留在 `legacy`。

    public func readTranscriptPreviews(_ requests: [PreviewRequest]) async throws -> [String: TranscriptPreviewBody] {
        try await hostService.readTranscriptPreviews(requests)
    }

    public func locateSubagent(sessionFolder: String, callID: String) async throws -> String {
        try await hostService.locateSubagent(sessionFolder: sessionFolder, callID: callID)
    }

    public func readWorkflow(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> WorkflowRead {
        try await hostService.readWorkflow(sessionFolder: sessionFolder, runID: runID, knownChecksum: knownChecksum)
    }

    public func readDelegationLines(path: String, callID: String, agentID: String, knownChecksum: String?) async throws -> DelegationRead {
        try await hostService.readDelegationLines(path: path, callID: callID, agentID: agentID, knownChecksum: knownChecksum)
    }

    public func beginQuickDisconnectDetection() async {
        await base.beginQuickDisconnectDetection()
        await hostService.beginQuickDisconnectDetection()
    }

    public func endQuickDisconnectDetection() async {
        await base.endQuickDisconnectDetection()
        await hostService.endQuickDisconnectDetection()
    }

    public func disconnect() async {
        await base.disconnect()
        await hostService.disconnect()
    }
}
