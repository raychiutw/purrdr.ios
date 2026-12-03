import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增聊天時的 Agent 整合(#828 動線 B):整合沒裝就先問,同意並裝好才由 Purrdr 啟動 Agent;預設先擋住。
@MainActor
@Suite("新增對話:Agent 整合")
struct NewChatAgentIntegrationTests {
    private static func model(
        host: FakeHost, status: [AgentIntegrationEntry], consented: Bool, readOnly: Bool = false, installFailures: [AgentIntegrationError] = []
    ) -> (model: NewChatModel, integration: AgentIntegrationModel, provider: ScriptedIntegration) {
        let provider = ScriptedIntegration(status: status, installFailures: installFailures)
        let integration = AgentIntegrationModel(
            provider: provider, consent: InMemoryAgentIntegrationConsent(consented: consented ? ["host"] : []), hostKey: "host",
            isReadOnly: { readOnly })
        let model = NewChatModel(
            launcher: NewChatLauncher(client: HerdrClient(channel: host), folders: SSHNewChatFolders(channel: host)),
            folders: SSHNewChatFolders(channel: host), integration: integration)
        model.folder = "~/ledger"
        model.message = "Fix the CSV quoting"
        return (model, integration, provider)
    }

    private static func expectLaunch(_ host: FakeHost) async {
        await host.expect(SSHNewChatFolders.command(for: "~/ledger"), reply: NewChatModelTests.listing("/Users/demo/ledger", []))
        await host.expect(NewChatModelTests.bridge, reply: NewChatModelTests.reply(NewChatModelTests.created))
        await host.expect(
            NewChatModelTests.bridge,
            reply: NewChatModelTests.reply(#"{"id":"purrdr:agent.start","result":{"type":"agent_started","agent":{"pane_id":"w4:p1"},"argv":["claude"]}}"#))
        await host.expect(
            NewChatModelTests.bridge,
            reply: NewChatModelTests.reply(#"{"id":"purrdr:agent.prompt","result":{"type":"agent_prompted","delivery":"submitted"}}"#))
    }

    @Test("沒同意過:先擋住不啟動 Agent、也不寫主機,等同意")
    func blocksUntilConsent() async {
        let host = FakeHost()
        let (model, integration, provider) = Self.model(host: host, status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], consented: false)

        let workspace = await model.start()

        #expect(workspace == nil)
        #expect(model.integrationBlocked)
        #expect(integration.pendingConsent == .claude)
        #expect(provider.installed.isEmpty)
        #expect(await host.executions.isEmpty, "沒有啟動任何東西")
    }

    @Test("同意過的主機:先裝好整合、再啟動 Agent,不需重開")
    func installsThenStartsWhenConsented() async {
        let host = FakeHost()
        await Self.expectLaunch(host)
        let (model, _, provider) = Self.model(host: host, status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], consented: true)

        let workspace = await model.start()

        #expect(provider.installed == [.claude])
        #expect(workspace == CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        #expect(!model.integrationBlocked)
    }

    @Test("在同意畫面同意後再開始:裝好、啟動")
    func startsAfterConsentIsGiven() async {
        let host = FakeHost()
        await Self.expectLaunch(host)
        let (model, integration, provider) = Self.model(host: host, status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], consented: false)
        _ = await model.start()

        await integration.confirmConsent()
        let workspace = await model.start()

        #expect(provider.installed == [.claude])
        #expect(workspace != nil)
        #expect(!model.integrationBlocked)
    }

    @Test("整合已是最新:照舊啟動,不問")
    func upToDateIntegrationStartsNormally() async {
        let host = FakeHost()
        await Self.expectLaunch(host)
        let (model, integration, provider) = Self.model(host: host, status: [AgentIntegrationEntry(agent: .claude, state: .current)], consented: false)

        let workspace = await model.start()

        #expect(workspace != nil)
        #expect(integration.pendingConsent == nil)
        #expect(provider.installed.isEmpty)
    }

    @Test("安裝失敗:不啟動,留下原因")
    func failedInstallBlocksStart() async {
        let host = FakeHost()
        let (model, integration, _) = Self.model(
            host: host, status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], consented: true, installFailures: [.agentNotFound])

        let workspace = await model.start()

        #expect(workspace == nil)
        #expect(model.integrationBlocked)
        guard case .failed(let failure) = integration.status(for: .claude) else {
            Issue.record("應該是失敗")
            return
        }
        #expect(failure.reason == .agentNotFound)
        #expect(await host.executions.isEmpty)
    }

    @Test("讀不到整合狀態(主機服務太舊):不擋,照舊啟動")
    func unreadableStatusDoesNotBlock() async {
        let host = FakeHost()
        await Self.expectLaunch(host)
        let (model, _, provider) = Self.model(host: host, status: [], consented: false)
        provider.failStatus()

        let workspace = await model.start()

        #expect(workspace != nil)
    }
}
