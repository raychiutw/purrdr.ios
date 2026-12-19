import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導的 Agent 啟用(#1487):存好、主機服務就緒後,對已啟用(偵測到並預設啟用)的 Agent 在背景送啟用,
/// 不多一頁、沒有同意畫面,直接到完成頁。
@MainActor
@Suite("新增主機引導:Agent 啟用")
struct AddHostGuideAgentIntegrationTests {
    private static func savedGuide(
        integration: AgentIntegrationModel?, enabled: Set<AgentID> = [.claude, .codex]
    ) async throws -> AddHostGuideModel {
        let model = AddHostGuideModelTests.model(factory: ChannelFactory(await HostEditorModelTests.healthyHost()))
        model.attachHostServiceInstaller { _ in nil }  // 這題只看啟用,略過主機服務那一頁
        if let integration { model.attachAgentIntegration { _ in (integration, { enabled }) } }
        AddHostGuideModelTests.atDetails(model)
        await model.testConnection()
        _ = try #require(model.save())
        return model
    }

    private static func integration(
        _ status: [AgentActivation], readOnly: Bool = false
    ) -> (AgentIntegrationModel, ScriptedIntegration) {
        let provider = ScriptedIntegration(status: status)
        return (AgentIntegrationModel.scripted(provider, readOnly: readOnly), provider)
    }

    @Test("存好後直接到完成頁(沒有同意頁),並對已啟用的 Agent 送啟用")
    func enablesEnabledAgentsAndFinishes() async throws {
        let (integration, provider) = Self.integration([
            .notEnabled(.claude), .notEnabled(.codex),
            .notEnabled(.agy),
        ])
        let model = try await Self.savedGuide(integration: integration)

        #expect(model.step == .finished)
        await model.activationTask?.value
        #expect(provider.installed == [.claude, .codex], "沒啟用的 Antigravity 不送")
    }

    @Test("唯讀裝置:不送")
    func readOnlyDoesNotEnable() async throws {
        let (integration, provider) = Self.integration([.notEnabled(.claude)], readOnly: true)
        let model = try await Self.savedGuide(integration: integration)

        await model.activationTask?.value

        #expect(model.step == .finished)
        #expect(provider.enableCalls == 0)
    }

    @Test("啟用失敗不擋完成:靜默,之後在 Agent 頁或聊天「再試一次」")
    func failureDoesNotBlockFinish() async throws {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)], installFailures: [ScriptedIntegration.permissionDeniedCode])
        let model = try await Self.savedGuide(integration: AgentIntegrationModel.scripted(provider))

        await model.activationTask?.value

        #expect(model.step == .finished)
    }

    @Test("沒有接啟用(Demo、測試):照舊直接完成")
    func withoutIntegrationFinishesDirectly() async throws {
        let model = try await Self.savedGuide(integration: nil)

        #expect(model.step == .finished)
    }
}
