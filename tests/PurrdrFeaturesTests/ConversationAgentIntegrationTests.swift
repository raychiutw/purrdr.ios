import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 聊天讀不到對話時的整合提醒(#828 動線 C):取代「正在準備」的空等;其他原因的 80 秒「無法辨識這個聊天」照舊。
@MainActor
@Suite("聊天:Agent 整合提醒")
struct ConversationAgentIntegrationTests {
    private static let noSession = ConversationModelTests.snapshot { $0.removeValue(forKey: "agent_session") }
    private static let idleScreen = PaneScreens.read("claude-idle")

    private static func setup(
        status: [AgentIntegrationEntry], consented: Bool = false, readOnly: Bool = false, installFailures: [AgentIntegrationError] = []
    ) throws -> (setup: ConversationModelTests.Setup, integration: AgentIntegrationModel, provider: ScriptedIntegration) {
        let provider = ScriptedIntegration(status: status, installFailures: installFailures)
        let integration = AgentIntegrationModel(
            provider: provider, consent: InMemoryAgentIntegrationConsent(consented: consented ? ["host"] : []), hostKey: "host",
            isReadOnly: { readOnly })
        let setup = try ConversationModelTests.setup(knownSessionID: nil, links: .init(agentIntegration: integration))
        return (setup, integration, provider)
    }

    private static func expectPoll(_ host: RoutingHost, times: Int = 1) async {
        for _ in 0..<times {
            await host.bridge.expect(ConversationModelTests.bridge, reply: noSession)
            await host.bridge.expect(ConversationModelTests.bridge, reply: idleScreen)
        }
    }

    @Test("沒裝整合:不顯示「正在準備」,改成需要安裝整合")
    func missingIntegrationReplacesWaiting() async throws {
        let (setup, _, _) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        await Self.expectPoll(setup.host)

        await setup.model.poll()

        #expect(setup.model.phase == .needsIntegration)
    }

    @Test("需要整合時 80 秒也不變成「無法辨識這個聊天」")
    func needsIntegrationDoesNotTurnIntoMissingSession() async throws {
        let (setup, _, _) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        await Self.expectPoll(setup.host, times: 2)

        await setup.model.poll()
        setup.clock.advance(by: 100)
        await setup.model.poll()

        #expect(setup.model.phase == .needsIntegration)
    }

    @Test("整合已是最新:照舊等待,80 秒後才是「無法辨識這個聊天」(其他原因)")
    func installedIntegrationKeepsOriginalBehavior() async throws {
        let (setup, _, _) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .current)])
        await Self.expectPoll(setup.host, times: 2)

        await setup.model.poll()
        #expect(setup.model.phase == .waitingForSession)
        setup.clock.advance(by: 81)
        await setup.model.poll()

        #expect(setup.model.phase == .missingSession)
    }

    @Test("讀不到整合狀態:不空等,顯示可行動的說明(#989)")
    func unreadableStatusShowsActionableCard() async throws {
        let (setup, integration, provider) = try Self.setup(status: [])
        provider.failStatus(with: URLError(.timedOut))
        await Self.expectPoll(setup.host, times: 2)

        await setup.model.poll()
        setup.clock.advance(by: 100)
        await setup.model.poll()

        #expect(setup.model.phase == .needsIntegration)
        #expect(setup.model.integrationStatus == .unknown)
        #expect(integration.readFailure == .unreachable)
        #expect(setup.model.integrationManualCommand == "herdr integration install claude")
    }

    @Test("讀不到整合狀態後讀得到了:回到正常流程")
    func unreadableStatusRecovers() async throws {
        let (setup, integration, provider) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .current)])
        provider.failStatus(with: URLError(.timedOut))
        await Self.expectPoll(setup.host, times: 2)
        await setup.model.poll()
        #expect(setup.model.phase == .needsIntegration)

        provider.recoverStatus()
        await setup.model.retryIntegrationStatus()
        await setup.model.poll()

        #expect(integration.readFailure == nil)
        #expect(setup.model.phase == .waitingForSession)
    }

    @Test("沒有接整合的聊天:行為不變")
    func withoutIntegrationNothingChanges() async throws {
        let setup = try ConversationModelTests.setup(knownSessionID: nil)
        await Self.expectPoll(setup.host)

        await setup.model.poll()

        #expect(setup.model.phase == .waitingForSession)
    }

    @Test("在聊天安裝:同意後安裝,成功但 Agent 還在跑時提示重開,仍不是 80 秒的無法辨識")
    func installFromChatThenAskForRestart() async throws {
        let (setup, integration, provider) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        await Self.expectPoll(setup.host, times: 2)
        await setup.model.poll()

        await setup.model.installIntegration()
        #expect(provider.installed.isEmpty)
        #expect(integration.pendingConsent == .claude)

        await integration.confirmConsent()
        setup.clock.advance(by: 100)
        await setup.model.poll()

        #expect(provider.installed == [.claude])
        #expect(setup.model.phase == .needsIntegration)
        #expect(setup.model.integrationStatus == .installed(restartRequired: true))
    }

    @Test("唯讀裝置:仍顯示需要整合的說明,但不能安裝")
    func readOnlyShowsExplanationOnly() async throws {
        let (setup, integration, provider) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], readOnly: true)
        await Self.expectPoll(setup.host)
        await setup.model.poll()

        await setup.model.installIntegration()

        #expect(setup.model.phase == .needsIntegration)
        #expect(!integration.canInstall)
        #expect(provider.installed.isEmpty)
    }

    @Test("安裝失敗:留下原因與手動指令,再試一次能成功")
    func failedInstallKeepsReasonAndRetries() async throws {
        let (setup, _, provider) = try Self.setup(
            status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], consented: true, installFailures: [.permissionDenied])
        await Self.expectPoll(setup.host)
        await setup.model.poll()

        await setup.model.installIntegration()
        guard case .failed(let failure) = setup.model.integrationStatus else {
            Issue.record("應該是失敗")
            return
        }
        #expect(failure.reason == .permissionDenied)
        #expect(failure.manualCommand == "herdr integration install claude")

        await setup.model.installIntegration()
        #expect(provider.installed == [.claude])
    }
}
