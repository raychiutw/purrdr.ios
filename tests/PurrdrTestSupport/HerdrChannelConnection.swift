import Foundation
import PurrdrCore
import PurrdrSSH

// 錄製回應的回放用(只給測試,#783):app 不再經 SSH 說 herdr 的 NDJSON(那是主機服務的工作),
// 但「送出管線、新增聊天、讀畫面…對真實 herdr 回應(錄製檔)的反應」這些上層規則仍要用真實資料守住。
// 這個替身把 `FakeHost`(假主機通道)上的 `herdr remote-api-bridge` 回應,經測試用的 wire 解析層
// (`HerdrWireClient`)判讀成型別化的操作,讓上層的測試維持原本的斷言(含送出的請求行)。

/// 一次一行回應的 herdr wire,跑在主機通道的 bridge 上:寫一行請求、**不送 EOF**,讀到第一行回應就關閉通道。
struct HerdrChannelWire: HerdrWire {
    let channel: any HostChannel
    let herdr: HerdrInstallation
    let sleep: Sleep

    func herdrRequest(_ request: Data, deadline: Duration) async throws -> Data {
        do {
            return try await channel.runOnce(HerdrCommand.bridge(herdr), deadline: deadline, sleep: sleep) { session in
                try await session.write(request)
                return try await Self.firstLine(of: session)
            }
        } catch HostCommandError.deadlineExceeded {
            throw HerdrError.deadlineExceeded
        }
    }

    func herdrEvents(_ request: Data) async throws -> AsyncThrowingStream<Data, any Error> {
        let session = try await channel.execute(HerdrCommand.bridge(herdr))
        do {
            try await session.write(request)
        } catch {
            await session.close()
            throw error
        }
        let (lines, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        let reader = Task {
            do {
                var sawLine = false
                let result = try await session.read { buffer in
                    while let newline = buffer.firstIndex(of: 0x0A) {
                        continuation.yield(Data(buffer[buffer.startIndex..<newline]))
                        buffer.removeSubrange(buffer.startIndex...newline)
                        sawLine = true
                    }
                    return false
                }
                if !sawLine {
                    if let envelope = Self.errorEnvelope(in: result.stderr) { continuation.yield(envelope) }
                    throw HerdrError.noResponse(exitCode: result.exitStatus, stderr: String(decoding: result.stderr, as: UTF8.self))
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
            await session.close()
        }
        continuation.onTermination = { _ in
            reader.cancel()
            Task { await session.close() }
        }
        return lines
    }

    func checksSendExpectations() async -> Bool { false }

    private static func firstLine(of session: any ExecSession) async throws -> Data {
        let result = try await session.read { $0.contains(0x0A) }
        if let newline = result.stdout.firstIndex(of: 0x0A) { return Data(result.stdout[result.stdout.startIndex..<newline]) }
        if result.stdout.isEmpty, let envelope = errorEnvelope(in: result.stderr) { return envelope }
        let stderrText = String(decoding: result.stderr, as: UTF8.self)
        if result.stdout.isEmpty, stderrText.contains("failed to connect to remote Herdr API socket") {
            throw HerdrError.herdr(code: "server_not_running", message: stderrText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard !result.stdout.isEmpty else {
            throw HerdrError.noResponse(exitCode: result.exitStatus, stderr: stderrText)
        }
        return result.stdout
    }

    private static func errorEnvelope(in stderr: Data) -> Data? {
        stderr.split(separator: 0x0A).first(where: { $0.first == UInt8(ascii: "{") }).map { Data($0) }
    }
}

/// herdr 的型別化操作經 `HerdrChannelWire`;其餘操作(對話紀錄、Pane 終端機…)不支援。
public struct HerdrChannelConnection: ForwardingHostConnection {
    public let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
    let channel: any HostChannel
    private let client: HerdrWireClient

    public init(channel: any HostChannel, herdr: HerdrInstallation = HerdrInstallation(), sleep: @escaping Sleep = Sleeping.task) {
        self.channel = channel
        client = HerdrWireClient(wire: HerdrChannelWire(channel: channel, herdr: herdr, sleep: sleep))
    }

    public func disconnect() async { await channel.disconnect() }
    public func allowTailscaleCheckRetry() async { await channel.allowTailscaleCheckRetry() }
    public func beginQuickDisconnectDetection() async { await channel.beginQuickDisconnectDetection() }
    public func endQuickDisconnectDetection() async { await channel.endQuickDisconnectDetection() }

    public func readSnapshot() async throws -> HostSnapshot { try await client.snapshot() }
    public func herdrVersion() async throws -> String { try await client.ping() }
    public func listIntegrations() async throws -> [AgentIntegration] { try await client.integrations() }
    /// 只有 herdr wire 的替身沒有主機服務的停止:當成舊版主機。
    public func stopAgent(paneID: String, target: AgentStopTarget, expecting: SendExpectation) async throws -> AgentStopReport {
        throw HostServiceError.hostServiceUpdateRequired(.agentStop, installedVersion: nil)
    }
    public func backgroundAgents(paneID: String) async throws -> BackgroundAgentList {
        throw HostServiceError.hostServiceUpdateRequired(.agentStopOne, installedVersion: nil)
    }

    public func switchAgentControl(paneID: String, control: AgentControlKind, value: String, expecting: SendExpectation, source: AgentControlSource) async throws -> AgentControlSwitchResult {
        guard let host = channel as? any AgentControlsStubbing else { throw HostServiceError.unsupported("agent.controls.switch") }
        return try await host.agentControlsStub.respondSwitch(paneID: paneID, control: control, value: value, session: expecting.session)
    }

    /// 切換與畫面判讀能力以 stub 設定為準;其他能力不知道(`nil`)。
    public func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? {
        if let host = channel as? any ScreenStateStubbing {
            if feature == .paneScreenState { return await host.screenStateStub.advertised }
            if feature == .paneScreenAgentsStatus { return await host.screenStateStub.agentsStatusAdvertised }
        }
        if feature == .agentControlsUltracode, let host = channel as? any AgentControlsStubbing {
            return await host.agentControlsStub.advertisesUltracode
        }
        if feature == .agentControlsSwitchWorking, let host = channel as? any AgentControlsStubbing {
            return await host.agentControlsStub.advertisesSwitchWorking
        }
        guard feature == .agentControlsSwitch, let host = channel as? any AgentControlsStubbing else { return nil }
        return await host.agentControlsStub.advertisesSwitch
    }

    public func agentControls(paneID: String, source: AgentControlSource) async throws -> ReportedAgentControls {
        guard let host = channel as? any AgentControlsStubbing else { throw HostServiceError.unsupported("agent.controls") }
        return try await host.agentControlsStub.respond(paneID: paneID)
    }

    public func paneScreenState(paneID: String, want: [ScreenStateItem]) async throws -> ReportedScreenState {
        guard let host = channel as? any ScreenStateStubbing else { throw HostServiceError.unsupported("pane.screen_state") }
        return try await host.screenStateStub.respond(paneID: paneID, want: want)
    }

    public func reportPresence(paneID: String, model: String?, seq: UInt64) async throws {
        try await client.reportPresence(paneID: paneID, model: model, seq: seq)
    }
    public func readPaneScreen(paneID: String, lines: Int, format: PaneReadFormat) async throws -> String {
        try await client.readPane(paneID: paneID, lines: lines, format: format)
    }
    public func sendKeys(paneID: String, keys: [String], expecting: SendExpectation) async throws {
        try await client.sendKeys(paneID: paneID, keys: keys, expecting: expecting)
    }
    public func sendText(paneID: String, text: String, expecting: SendExpectation) async throws {
        try await client.sendText(paneID: paneID, text: text, expecting: expecting)
    }
    public func renameWorkspace(_ workspaceID: String, to label: String) async throws { try await client.renameWorkspace(workspaceID, to: label) }
    public func renameTab(_ tabID: String, to label: String) async throws { try await client.renameTab(tabID, to: label) }
    public func closeTab(_ tabID: String) async throws { try await client.closeTab(tabID) }
    public func closeWorkspace(_ workspaceID: String) async throws { try await client.closeWorkspace(workspaceID) }
    public func createWorktree(from workspaceID: String, branch: String) async throws -> CreatedWorkspace {
        try await client.createWorktree(from: workspaceID, branch: branch)
    }
    public func createWorkspace(cwd: String, label: String?) async throws -> NewWorkspace { try await client.createWorkspace(cwd: cwd, label: label) }
    public func createTab(in workspaceID: String, label: String?) async throws -> CreatedTab { try await client.createTab(in: workspaceID, label: label) }
    public func startAgent(_ request: AgentStartRequest) async throws -> Bool { try await client.startAgent(request) }
    public func agentLaunchState(target: String) async throws -> AgentLaunchState { try await client.agentLaunchState(target: target) }
    public func listSessions(cwd: String, agent: String) async throws -> [ResumableSession] {
        try await client.listSessions(cwd: cwd, agent: agent)
    }
    public func sendPrompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply {
        try await client.prompt(target: target, text: text, wait: wait, expecting: expecting)
    }
    public func waitForAgent(target: String, until: [AgentStatus], timeout: Duration) async throws -> Bool {
        try await client.waitForAgent(target: target, until: until, timeout: timeout)
    }
    public func subscribeToEvents(_ subscriptions: [EventSubscription]) async throws -> AsyncThrowingStream<HerdrEvent, any Error> {
        try await client.subscribe(subscriptions)
    }
}

extension HerdrClient {
    /// 測試用:herdr 的型別化操作經主機通道(`FakeHost`)上錄製的 bridge 回應回放。
    public init(
        channel: any HostChannel, herdr: HerdrInstallation = HerdrInstallation(), sleep: @escaping Sleep = Sleeping.task
    ) {
        self.init(connection: HerdrChannelConnection(channel: channel, herdr: herdr, sleep: sleep))
    }
}
