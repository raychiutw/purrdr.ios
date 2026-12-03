import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導的 Agent 整合頁(#828 動線 A):存好、主機服務就緒後,已啟用而沒裝好的整合問要不要現在安裝(可跳過)。
@MainActor
@Suite("新增主機引導:Agent 整合")
struct AddHostGuideAgentIntegrationTests {
    private static func savedGuide(
        integration: AgentIntegrationModel?, enabled: Set<AgentID> = [.claude, .codex]
    ) async throws -> AddHostGuideModel {
        let model = AddHostGuideModelTests.model(factory: ChannelFactory(await HostEditorModelTests.healthyHost()))
        model.attachHostServiceInstaller { _ in nil }  // 這題只看整合那一頁,略過主機服務那一頁
        if let integration { model.attachAgentIntegration { _ in (integration, { enabled }) } }
        AddHostGuideModelTests.atDetails(model)
        await model.testConnection()
        _ = try #require(model.save())
        return model
    }

    private static func integration(
        _ status: [AgentIntegrationEntry], readOnly: Bool = false
    ) -> (AgentIntegrationModel, ScriptedIntegration, InMemoryAgentIntegrationConsent) {
        let provider = ScriptedIntegration(status: status)
        let consent = InMemoryAgentIntegrationConsent()
        return (AgentIntegrationModel(provider: provider, consent: consent, hostKey: "host", isReadOnly: { readOnly }), provider, consent)
    }

    @Test("有已啟用而沒裝好的整合:存好後多一頁,同意前沒寫主機")
    func offersIntegrationPage() async throws {
        let (integration, provider, _) = Self.integration([AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        let model = try await Self.savedGuide(integration: integration)

        #expect(model.step == .agentIntegration)
        await model.loadAgentIntegration()

        #expect(model.step == .agentIntegration)
        #expect(model.integrationAgents == [.claude])
        #expect(provider.installed.isEmpty)
    }

    @Test("沒有要問的(都裝好):不多一頁,直接完成")
    func skipsPageWhenNothingToInstall() async throws {
        let (integration, _, _) = Self.integration([AgentIntegrationEntry(agent: .claude, state: .current)])
        let model = try await Self.savedGuide(integration: integration)

        await model.loadAgentIntegration()

        #expect(model.step == .finished)
    }

    @Test("沒啟用的 Agent 不問")
    func ignoresDisabledAgents() async throws {
        let (integration, _, _) = Self.integration([AgentIntegrationEntry(agent: .grok, state: .notInstalled)])
        let model = try await Self.savedGuide(integration: integration, enabled: [.claude])

        await model.loadAgentIntegration()

        #expect(model.step == .finished)
    }

    @Test("唯讀裝置:不問、直接完成")
    func readOnlySkipsPage() async throws {
        let (integration, _, _) = Self.integration([AgentIntegrationEntry(agent: .claude, state: .notInstalled)], readOnly: true)
        let model = try await Self.savedGuide(integration: integration)

        await model.loadAgentIntegration()

        #expect(model.step == .finished)
    }

    @Test("跳過(之後再說):被記住,到完成頁,沒寫主機")
    func skipIsRemembered() async throws {
        let (integration, provider, consent) = Self.integration([AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        let model = try await Self.savedGuide(integration: integration)
        await model.loadAgentIntegration()

        model.finishAgentIntegration()

        #expect(model.step == .finished)
        #expect(consent.isDeferred(hostKey: "host"))
        #expect(provider.installed.isEmpty)
    }

    @Test("在這一頁同意並安裝後,「繼續」不再記成之後再說")
    func installThenContinue() async throws {
        let (integration, provider, consent) = Self.integration([AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        let model = try await Self.savedGuide(integration: integration)
        await model.loadAgentIntegration()

        await integration.requestInstall(.claude)
        await integration.confirmConsent()
        #expect(!model.hasPendingIntegration)
        model.finishAgentIntegration()

        #expect(provider.installed == [.claude])
        #expect(model.step == .finished)
        #expect(!consent.isDeferred(hostKey: "host"))
        #expect(consent.hasConsent(hostKey: "host"))
    }

    @Test("沒有接整合(Demo、測試):照舊直接完成")
    func withoutIntegrationFinishesDirectly() async throws {
        let model = try await Self.savedGuide(integration: nil)

        #expect(model.step == .finished)
    }
}
