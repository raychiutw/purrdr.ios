import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 模型選擇 sheet 的目錄來源(#385、#1407):讀到就換上;清單與目前模型對到目錄項目,徽章取自目錄。
/// 切換由主機執行,**不對任何真實 agent 送 slash 指令或按鍵。**
@MainActor
@Suite("模型選擇 sheet:模型目錄")
struct ConversationModelCatalogTests {
    struct StubCatalog: ModelCatalogProviding {
        var resolved: ResolvedModelCatalog
        func catalog() async -> ResolvedModelCatalog { resolved }
    }

    static let fromHost = ResolvedModelCatalog(
        catalog: ModelCatalogParser.parse(Fixtures.modelCatalog("host-cache-cc.json")) ?? .builtIn, source: .hostCache)

    static func opened(provider: (any ModelCatalogProviding)?) async throws -> ConversationAnswerTests.Setup {
        let setup = try ConversationAnswerTests.setup(modelCatalog: provider)
        await setup.host.setAgentControls(.claude(model: "claude-opus-5-5"))
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationAnswerTests.snapshot(status: "idle", kind: "claude"))
        await setup.model.poll()
        await setup.model.refreshControls()
        setup.model.refreshModelCatalog()
        return setup
    }

    static func waitForCatalog(_ model: ConversationModel, source: ModelCatalogSource) async {
        let deadline = ContinuousClock.now + asyncWaitLimit
        while model.modelCatalog.source != source, ContinuousClock.now < deadline { await Task.yield() }
    }

    @Test("沒有目錄提供者(或還沒讀到):用內建對照表,模型清單仍可選、不顯示倍率徽章")
    func startsWithBuiltIn() async throws {
        let setup = try await Self.opened(provider: nil)
        #expect(setup.model.modelCatalog.source == .builtIn)
        #expect(setup.model.effortOption("max")?.badge == nil)
        #expect(!setup.model.modelChoices.isEmpty)
    }

    @Test("讀到主機快取就換上:模型清單與目前模型的 effort 徽章取自目錄")
    func loadsCatalogFromHost() async throws {
        let setup = try await Self.opened(provider: StubCatalog(resolved: Self.fromHost))
        await Self.waitForCatalog(setup.model, source: .hostCache)

        #expect(setup.model.modelCatalog.source == .hostCache)
        #expect(setup.model.currentModelEntry?.id == "claude-opus-5-5")
        #expect(setup.model.modelChoices == Self.fromHost.catalog.models)
        // 目前模型的 effort 徽章取自目錄:Medium 推薦、Max 的使用量倍率警示。
        #expect(setup.model.effortOption("medium")?.badge?.message == "Recommended")
        #expect(setup.model.effortOption("max")?.badge == ModelBadge(message: "3.5× or more usage", variant: .warning))
        #expect(setup.model.effortOption("low")?.badge == nil)
    }

    @Test("目前模型不在目錄(Codex 等):沒有模型清單,不拿 Claude 的清單給別的 Agent 選")
    func noChoicesWhenCurrentModelIsNotInCatalog() async throws {
        let setup = try ConversationAnswerTests.setup(modelCatalog: StubCatalog(resolved: Self.fromHost))
        await setup.host.setAgentControls(.codex())
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationAnswerTests.snapshot(status: "idle", kind: "codex"))
        await setup.model.poll()
        await setup.model.refreshControls()
        setup.model.refreshModelCatalog()
        await Self.waitForCatalog(setup.model, source: .hostCache)

        #expect(setup.model.modelChoices.isEmpty)
    }

    @Test("目錄來源失敗退到內建:目前模型沒有倍率徽章")
    func builtInHasNoMultiplierBadge() async throws {
        let builtIn = ResolvedModelCatalog(catalog: .builtIn, source: .builtIn)
        let setup = try await Self.opened(provider: StubCatalog(resolved: builtIn))
        #expect(setup.model.effortOption("max")?.badge == nil)
        #expect(setup.model.currentModelEntry?.supportsXHigh == true)
    }
}
