import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 已經在跑的 session 問問題、卻沒有 Agent 整合時(#949):提問卡只能「到終端機回答」,聊天裡要有開啟整合的入口;
/// 讀不到整合狀態時要看得見原因與「再試一次」。不改 ADR-0020:沒有整合時仍不逐鍵作答。
@MainActor
@Suite("聊天:提問卡的整合入口")
struct ConversationQuestionIntegrationTests {
    private static func setup(
        status: [AgentIntegrationEntry], consented: Bool = false, readOnly: Bool = false, failStatus: Bool = false
    ) throws -> (setup: ConversationSetup.Setup, integration: AgentIntegrationModel, provider: ScriptedIntegration) {
        let provider = ScriptedIntegration(status: status)
        if failStatus { provider.failStatus() }
        let integration = AgentIntegrationModel(
            provider: provider, consent: InMemoryAgentIntegrationConsent(consented: consented ? ["host"] : []), hostKey: "host",
            isReadOnly: { readOnly })
        let setup = try ConversationSetup.setup(links: .init(agentIntegration: integration))
        return (setup, integration, provider)
    }

    @Test("提問畫面、整合沒裝:卡片有安裝入口,可呼叫安裝(先走同意)")
    func needsInstallOffersInstallOnQuestion() async throws {
        let (setup, integration, provider) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.awaitsTerminalAnswer)
        #expect(setup.model.integrationOfferStatus == .needsInstall)

        await setup.model.installIntegration()
        #expect(integration.pendingConsent == .claude)
        #expect(provider.installed.isEmpty)
        await integration.confirmConsent()
        #expect(provider.installed == [.claude])
        #expect(setup.model.integrationOfferStatus == .installed(restartRequired: true))
    }

    @Test("提問畫面、讀不到整合狀態:狀態是 unknown 且有失敗原因,重試成功後變成需要安裝")
    func unknownKeepsReasonAndRetries() async throws {
        let (setup, integration, provider) = try Self.setup(
            status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], failStatus: true)
        await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.integrationOfferStatus == .unknown)
        #expect(integration.readFailure == .hostServiceOutdated)

        provider.recoverStatus()
        await setup.model.retryIntegrationStatus()
        #expect(setup.model.integrationOfferStatus == .needsInstall)
        #expect(integration.readFailure == nil)
    }

    @Test("整合已是最新:提問卡不顯示安裝入口")
    func currentIntegrationShowsNothing() async throws {
        let (setup, _, _) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .current)])
        await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.integrationOfferStatus == nil)
    }

    @Test("唯讀裝置:有入口(說明),但不能安裝")
    func readOnlyCannotInstall() async throws {
        let (setup, integration, provider) = try Self.setup(
            status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)], readOnly: true)
        await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()
        await setup.model.installIntegration()

        #expect(setup.model.integrationOfferStatus == .needsInstall)
        #expect(!integration.canInstall)
        #expect(provider.installed.isEmpty)
    }

    @Test("Codex 的核准或提問卡:不出現整合入口(Codex 的請求走 agent_requests,畫面讀取退路也不需要整合),Claude 照舊")
    func codexHidesIntegrationOffer() async throws {
        let (setup, _, _) = try Self.setup(status: [
            AgentIntegrationEntry(agent: .codex, state: .notInstalled),
            AgentIntegrationEntry(agent: .claude, state: .notInstalled),
        ])
        await ConversationSetup.openTerminalOnlyQuestion(setup, kind: "codex")
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.awaitsTerminalAnswer)
        #expect(setup.model.integrationOfferStatus == nil)
    }

    @Test("Claude 的核准卡退到終端機:整合入口照舊(對照 Codex 被擋)")
    func claudeKeepsIntegrationOfferOnApproval() async throws {
        let (setup, _, _) = try Self.setup(status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        await ConversationSetup.expectPoll(setup, screen: nil)
        await setup.model.poll()
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.integrationOfferStatus == .needsInstall)
    }
}
