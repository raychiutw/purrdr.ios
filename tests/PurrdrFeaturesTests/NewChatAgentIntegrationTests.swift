import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增聊天時的 Agent 整合(#828 動線 B):沒設定好就直接送啟用(沒有同意畫面),裝好才由 Purrdr 啟動 Agent;失敗就擋住並留下原因。
@MainActor
@Suite("新增對話:Agent 整合")
struct NewChatAgentIntegrationTests {
    private static func model(
        host: FakeHost, status: [AgentActivation], readOnly: Bool = false, installFailures: [String] = []
    ) -> (model: NewChatModel, integration: AgentIntegrationModel, provider: ScriptedIntegration) {
        let provider = ScriptedIntegration(status: status, installFailures: installFailures)
        let integration = AgentIntegrationModel.scripted(provider, readOnly: readOnly)
        let model = NewChatModel(
            launcher: NewChatLauncher(client: HerdrClient(channel: host), folders: StubNewChatFolders()),
            folders: StubNewChatFolders(), integration: integration)
        model.folder = "~/ledger"
        model.message = "Fix the CSV quoting"
        return (model, integration, provider)
    }

    private static func expectLaunch(_ host: FakeHost) async {
        await host.expect(NewChatModelTests.bridge, reply: NewChatModelTests.reply(NewChatModelTests.created))
        await host.expect(
            NewChatModelTests.bridge,
            reply: NewChatModelTests.reply(#"{"id":"purrdr:agent.start","result":{"type":"agent_started","agent":{"pane_id":"w4:p1"},"argv":["claude"]}}"#))
        await host.expect(
            NewChatModelTests.bridge,
            reply: NewChatModelTests.reply(#"{"id":"purrdr:agent.prompt","result":{"type":"agent_prompted","delivery":"submitted"}}"#))
    }

    @Test("沒設定好:先送啟用、再啟動 Agent,不需重開、沒有同意畫面")
    func enablesThenStarts() async {
        let host = FakeHost()
        await Self.expectLaunch(host)
        let (model, _, provider) = Self.model(host: host, status: [.notEnabled(.claude)])

        let workspace = await model.start()

        #expect(provider.installed == [.claude])
        #expect(workspace == CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        #expect(!model.integrationBlocked)
    }

    @Test("唯讀裝置:不送啟用,照舊啟動")
    func readOnlyDoesNotEnable() async {
        let host = FakeHost()
        await Self.expectLaunch(host)
        let (model, _, provider) = Self.model(host: host, status: [.notEnabled(.claude)], readOnly: true)

        let workspace = await model.start()

        #expect(workspace != nil)
        #expect(provider.enableCalls == 0)
    }

    @Test("整合已是最新:照舊啟動,不問")
    func upToDateIntegrationStartsNormally() async {
        let host = FakeHost()
        await Self.expectLaunch(host)
        let (model, integration, provider) = Self.model(host: host, status: [.ready(.claude)])

        let workspace = await model.start()

        #expect(workspace != nil)
        #expect(integration.status(for: .claude) == .fine)
        #expect(provider.enableCalls == 0)
    }

    @Test("安裝失敗:不啟動,留下原因")
    func failedInstallBlocksStart() async {
        let host = FakeHost()
        let (model, integration, _) = Self.model(
            host: host, status: [.notEnabled(.claude)], installFailures: [ScriptedIntegration.agentNotFoundCode])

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
        let (model, _, provider) = Self.model(host: host, status: [])
        provider.failStatus()

        let workspace = await model.start()

        #expect(workspace != nil)
    }
}
