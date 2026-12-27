import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 已經在跑的 session 問問題、卻沒有 Agent 整合時(#949、#1487):提問卡只能「到終端機回答」,聊天裡顯示「正在設定…」(自動送啟用)
/// 或失敗原因加「再試一次」,沒有同意畫面;讀不到整合狀態時要看得見原因與「再試一次」。不改 ADR-0020:沒有整合時仍不逐鍵作答。
@MainActor
@Suite("聊天:提問卡的整合入口")
struct ConversationQuestionIntegrationTests {
    private static func setup(
        status: [AgentActivation], readOnly: Bool = false, failStatus: Bool = false
    ) throws -> (setup: ConversationSetup.Setup, integration: AgentIntegrationModel, provider: ScriptedIntegration) {
        let provider = ScriptedIntegration(status: status)
        if failStatus { provider.failStatus() }
        let integration = AgentIntegrationModel.scripted(provider, readOnly: readOnly)
        let setup = try ConversationSetup.setup(links: .init(agentIntegration: integration))
        return (setup, integration, provider)
    }

    @Test("提問畫面、沒設定好:自動送一次啟用(沒有同意畫面),成功後提示重開 Agent")
    func needsSetupEnablesOnQuestion() async throws {
        let (setup, _, provider) = try Self.setup(status: [.notEnabled(.claude)])
        try await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()
        await setup.model.integrationPreparation?.value

        #expect(setup.model.awaitsTerminalAnswer)
        #expect(provider.installed == [.claude])
        #expect(provider.enableCalls == 1)
        #expect(setup.model.integrationOfferStatus == .installed(restartRequired: true))
    }

    @Test("提問畫面、設定失敗:顯示失敗原因,「再試一次」重送啟用")
    func failedSetupRetriesOnQuestion() async throws {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)], installFailures: [ScriptedIntegration.permissionDeniedCode])
        let integration = AgentIntegrationModel.scripted(provider)
        let setup = try ConversationSetup.setup(links: .init(agentIntegration: integration))
        try await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()
        await setup.model.integrationPreparation?.value

        guard case .failed(let failure) = setup.model.integrationOfferStatus else {
            Issue.record("應該是失敗")
            return
        }
        #expect(failure.reason == .permissionDenied)

        await setup.model.installIntegration()
        #expect(setup.model.integrationOfferStatus == .installed(restartRequired: true))
    }

    @Test("提問畫面、讀不到整合狀態:狀態是 unknown 且有失敗原因,重試讀到後自動啟用,不再問使用者")
    func unknownKeepsReasonAndRetries() async throws {
        let (setup, integration, provider) = try Self.setup(
            status: [.notEnabled(.claude)], failStatus: true)
        try await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.integrationOfferStatus == .unknown)
        #expect(integration.readFailure == .hostServiceOutdated)

        provider.recoverStatus()
        await setup.model.retryIntegrationStatus()
        #expect(integration.readFailure == nil)
        #expect(setup.model.integrationOfferStatus != .needsInstall)
        #expect(setup.model.integrationOfferStatus != .unknown)
    }

    @Test("整合已是最新:提問卡不顯示安裝入口")
    func currentIntegrationShowsNothing() async throws {
        let (setup, _, _) = try Self.setup(status: [.ready(.claude)])
        try await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.integrationOfferStatus == nil)
    }

    @Test("唯讀裝置:有入口(說明),但不送")
    func readOnlyCannotInstall() async throws {
        let (setup, integration, provider) = try Self.setup(
            status: [.notEnabled(.claude)], readOnly: true)
        try await ConversationSetup.openTerminalOnlyQuestion(setup)
        await setup.model.prepareQuestionIntegration()
        await setup.model.installIntegration()

        #expect(setup.model.integrationOfferStatus == .needsInstall)
        #expect(!integration.canInstall)
        #expect(provider.enableCalls == 0)
    }

    @Test("Codex 的核准或提問卡:不出現整合入口(Codex 的請求走 agent_requests,畫面讀取退路也不需要整合),Claude 照舊")
    func codexHidesIntegrationOffer() async throws {
        let (setup, _, _) = try Self.setup(status: [
            .notEnabled(.codex),
            .notEnabled(.claude),
        ])
        try await ConversationSetup.openTerminalOnlyQuestion(setup, kind: "codex")
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.awaitsTerminalAnswer)
        #expect(setup.model.integrationOfferStatus == nil)
    }

    @Test("Claude 的核准卡退到終端機:整合入口照舊(對照 Codex 被擋)")
    func claudeKeepsIntegrationOfferOnApproval() async throws {
        let (setup, _, _) = try Self.setup(status: [.notEnabled(.claude)])
        await ConversationSetup.expectPoll(setup, screen: nil)
        await setup.model.poll()
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.integrationOfferStatus == .installed(restartRequired: true))
    }
}
