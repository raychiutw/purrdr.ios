import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增聊天選 Shell(#845,spec #838):不啟動 Agent,只建立 Workspace 或 Tab。
@MainActor
@Suite("新增對話:Shell")
struct NewChatShellTests {
    private static let bridge = NewChatModelTests.bridge

    private static func model(_ host: FakeHost, agents: [AgentID] = [.claude], integration: AgentIntegrationModel? = nil) -> NewChatModel {
        NewChatModel(
            launcher: NewChatLauncher(client: HerdrClient(channel: host), folders: StubNewChatFolders()),
            folders: StubNewChatFolders(), agents: agents, integration: integration)
    }

    private static func expectWorkspaceCreated(_ host: FakeHost) async {
        await host.expect(bridge, reply: NewChatModelTests.reply(NewChatModelTests.created))
    }

    @Test("預設選第一個 Agent;選 Shell 後 selection 是 shell,選回 Agent 會換回去")
    func selectionSwitchesBetweenAgentAndShell() {
        let model = Self.model(FakeHost(), agents: [.claude, .codex])
        #expect(model.selection == .agent(.claude))
        #expect(!model.startsShell)

        model.selection = .shell
        #expect(model.startsShell)
        #expect(model.selection == .shell)

        model.selection = .agent(.codex)
        #expect(!model.startsShell)
        #expect(model.agent == .codex)
    }

    @Test("沒有開啟任何 Agent 時 Shell 仍可選、只要有資料夾就能開始;不需要第一則訊息")
    func shellStartableWithoutAgentsOrMessage() {
        let model = Self.model(FakeHost(), agents: [])
        model.folder = "~/ledger"
        #expect(!model.canStart, "沒有 Agent 又沒選 Shell")

        model.selection = .shell
        #expect(model.canStart)
        #expect(model.message.isEmpty)

        model.folder = "  "
        #expect(!model.canStart, "Shell 仍然需要資料夾")
    }

    @Test("選 Shell 時沒有權限模式、不是續接、不讀續接清單")
    func shellHidesAgentOnlyOptions() async {
        let model = Self.model(FakeHost())
        model.folder = "~/ledger"
        model.permissionMode = .bypassPermissions
        model.selection = .shell

        #expect(!model.supportsPermissionMode)
        #expect(model.permissionConfirmation == nil)
        #expect(!model.isResuming)
        await model.refreshSessions()
        #expect(model.sessions == .idle)
    }

    @Test("開始:只建立 Workspace(帶 Tab 名稱),不啟動 Agent、不送訊息")
    func startCreatesWorkspaceOnly() async {
        let host = FakeHost()
        await Self.expectWorkspaceCreated(host)
        let model = Self.model(host)
        model.folder = "~/ledger"
        model.tabName = " Build "
        model.message = "ignored text"
        model.selection = .shell

        let workspace = await model.start()

        #expect(workspace == CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        #expect(model.error == nil)
        #expect(model.unsentMessage == nil)
        let sent = await host.executions.map(\.stdinText)
        #expect(sent.contains { $0.contains("workspace.create") })
        #expect(!sent.contains { $0.contains("agent.start") }, "不啟動 Agent")
        #expect(!sent.contains { $0.contains("agent.prompt") }, "不送訊息")
    }

    @Test("選 Shell 時隱藏的第一則訊息不算沒送出的訊息")
    func shellIgnoresHiddenMessageAsUnsent() async {
        let host = FakeHost()
        await Self.expectWorkspaceCreated(host)
        let model = Self.model(host)
        model.folder = "~/ledger"
        model.message = "hidden draft"
        model.selection = .shell

        _ = await model.start()

        #expect(model.unsentMessage == nil)
    }

    @Test("讀續接清單途中切到 Shell:過期的結果不寫回")
    func staleResumeListDoesNotOverwriteShell() async {
        let service = NewChatResumeTests.hostService()
        let model = NewChatResumeTests.model(service)
        model.folder = "/Users/demo/ledger"
        service.hold("sessions.list")

        let refresh = Task { await model.refreshSessions() }
        for _ in 0..<200 where service.requests(of: "sessions.list").isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        model.selection = .shell
        service.releaseHeld()
        await refresh.value

        #expect(model.sessions == .idle)
    }

    @Test("在既有 Workspace 選 Shell:只建立 Tab,不啟動 Agent")
    func startInExistingWorkspaceCreatesTabOnly() async {
        let host = FakeHost()
        await host.expect(Self.bridge, reply: .recorded("session.snapshot.ndjson"))
        let model = Self.model(host)
        await model.loadWorkspaces()
        await host.expect(Self.bridge, reply: NewChatModelTests.reply(NewChatExistingWorkspaceModelTests.tabCreated))
        model.selectWorkspace("w1")
        model.selection = .shell

        let workspace = await model.start()

        #expect(workspace == CreatedWorkspace(workspaceID: "w1", rootPaneID: "w1:p12"))
        let sent = await host.executions.map(\.stdinText)
        #expect(sent.contains { $0.contains("tab.create") })
        #expect(!sent.contains { $0.contains("agent.start") })
    }

    @Test("Shell 不受 Agent 整合擋住:整合沒裝也直接開始")
    func shellIgnoresAgentIntegration() async {
        let host = FakeHost()
        await Self.expectWorkspaceCreated(host)
        let provider = ScriptedIntegration(status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], installFailures: [])
        let integration = AgentIntegrationModel(
            provider: provider, consent: InMemoryAgentIntegrationConsent(consented: []), hostKey: "host", isReadOnly: { false })
        let model = Self.model(host, integration: integration)
        model.folder = "~/ledger"
        model.selection = .shell

        let workspace = await model.start()

        #expect(workspace != nil)
        #expect(!model.integrationBlocked)
        #expect(provider.installed.isEmpty)
    }

    @Test("開始 Shell 後離開:新建的 Workspace 不會被當成未啟動的半成品關掉")
    func discardAfterShellStartKeepsWorkspace() async {
        let host = FakeHost()
        await Self.expectWorkspaceCreated(host)
        let model = Self.model(host)
        model.folder = "~/ledger"
        model.selection = .shell
        _ = await model.start()
        let countBeforeDiscard = await host.executions.count

        await model.discardUnstarted()

        #expect(await host.executions.count == countBeforeDiscard, "沒有送 workspace.close")
    }

    @Test("對照:Agent 啟動失敗後離開,半成品仍會關掉(Shell 的例外不影響原行為)")
    func discardAfterAgentFailureStillCloses() async {
        let host = FakeHost()
        await Self.expectWorkspaceCreated(host)
        await host.expect(Self.bridge, reply: NewChatModelTests.herdrError("agent.start", code: "invalid_params", message: "bad"))
        let model = Self.model(host)
        model.folder = "~/ledger"
        model.message = "Hi"
        #expect(await model.start() == nil)
        await host.expect(Self.bridge, reply: NewChatModelTests.reply(#"{"id":"purrdr:workspace.close","result":{"type":"ok"}}"#))

        await model.discardUnstarted()

        #expect(await host.executions.last?.stdinText.contains("workspace.close") == true)
    }
}
