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

    static func opened(provider: (any ModelCatalogProviding)?) async throws -> ConversationSetup.Setup {
        let setup = try ConversationSetup.setup(modelCatalog: provider)
        await setup.host.setAgentControls(.claude(model: "claude-opus-5-5"))
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationSetup.snapshot(status: "idle", kind: "claude"))
        await setup.model.poll()
        await setup.model.refreshControls()
        return setup
    }

    /// 依序回不同的目錄(最後一份重複回),並記下被讀了幾次。
    actor SequenceCatalog: ModelCatalogProviding {
        private var pending: [ResolvedModelCatalog]
        private(set) var reads = 0

        init(_ pending: [ResolvedModelCatalog]) { self.pending = pending }

        func catalog() async -> ResolvedModelCatalog {
            reads += 1
            return pending.count > 1 ? pending.removeFirst() : pending[0]  // index:exempt 腳本至少一筆,removeFirst 只在多於一筆時
        }
    }

    /// 只有指定模型的目錄(模擬還沒更新到新模型的舊目錄)。
    static func only(_ ids: [String]) -> ResolvedModelCatalog {
        ResolvedModelCatalog(
            catalog: ModelCatalog(models: ids.map { ModelCatalogEntry(id: $0, name: $0) }), source: .publicCatalog)
    }

    /// 每次讀取都停住,由測試放行並指定結果。
    actor HeldCatalog: ModelCatalogProviding {
        private(set) var reads = 0
        private var pending: CheckedContinuation<ResolvedModelCatalog, Never>?

        func catalog() async -> ResolvedModelCatalog {
            reads += 1
            return await withCheckedContinuation { pending = $0 }
        }

        func release(_ resolved: ResolvedModelCatalog) {
            pending?.resume(returning: resolved)
            pending = nil
        }
    }

    static func waitForRead(_ model: ConversationModel) async throws {
        try await waitUntil { !model.isReadingModelCatalog }
    }

    static func waitForCatalog(_ model: ConversationModel, source: ModelCatalogSource) async throws {
        try await waitUntil { model.modelCatalog.source == source }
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
        try await Self.waitForCatalog(setup.model, source: .hostCache)

        #expect(setup.model.modelCatalog.source == .hostCache)
        #expect(setup.model.currentModelEntry?.id == "claude-opus-5-5")
        #expect(setup.model.modelChoices == Self.fromHost.catalog.models)
        // 目前模型的 effort 徽章取自目錄:Medium 推薦、Max 的使用量倍率警示。
        #expect(setup.model.effortOption("medium")?.badge?.message == "Recommended")
        #expect(setup.model.effortOption("max")?.badge == ModelBadge(message: "3.5× or more usage", variant: .warning))
        #expect(setup.model.effortOption("low")?.badge == nil)
    }

    @Test("Codex:沒有模型清單、不讀目錄,不拿 Claude 的清單給別的 Agent 選")
    func codexHasNoChoicesAndDoesNotReadCatalog() async throws {
        let setup = try ConversationSetup.setup(modelCatalog: StubCatalog(resolved: Self.fromHost))
        await setup.host.setAgentControls(.codex())
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationSetup.snapshot(status: "idle", kind: "codex"))
        await setup.model.poll()
        await setup.model.refreshControls()

        #expect(setup.model.modelChoices.isEmpty)
        #expect(setup.model.unlistedModel == nil)
        #expect(setup.model.agentLacksModelChoice)
        #expect(setup.model.modelCatalog.source == .builtIn)
    }

    @Test("目錄來源失敗退到內建:目前模型沒有倍率徽章")
    func builtInHasNoMultiplierBadge() async throws {
        let builtIn = ResolvedModelCatalog(catalog: .builtIn, source: .builtIn)
        let setup = try await Self.opened(provider: StubCatalog(resolved: builtIn))
        #expect(setup.model.effortOption("max")?.badge == nil)
        #expect(setup.model.currentModelEntry?.supportsXHigh == true)
    }

    @Test("主機回報的目前模型不在目錄:自己再讀一次;同一個模型 id 不重複讀")
    func rereadsWhenCurrentModelIsMissing() async throws {
        let provider = SequenceCatalog([Self.only(["claude-old"]), Self.only(["claude-old", "claude-new"])])
        let setup = try ConversationSetup.setup(modelCatalog: provider)
        await setup.host.setAgentControls(.claude(model: "claude-old"))
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationSetup.snapshot(status: "idle", kind: "claude"))
        await setup.model.poll()
        await setup.model.refreshControls()
        try await waitUntil { setup.model.modelCatalog.source == .publicCatalog }
        #expect(await provider.reads == 1)

        await setup.host.setAgentControls(.claude(model: "claude-new"))
        await setup.model.refreshControls()
        try await waitUntil { setup.model.currentModelEntry != nil }
        #expect(setup.model.currentModelEntry?.id == "claude-new")
        #expect(await provider.reads == 2)

        await setup.host.setAgentControls(.claude(model: "claude-unheard-of"))
        await setup.model.refreshControls()
        try await Self.waitForRead(setup.model)
        #expect(await provider.reads == 3)
        // 讀完之後才再更新:沒在讀的時候也不重讀(不是被「正在讀」擋下的)。
        await setup.model.refreshControls()
        #expect(!setup.model.isReadingModelCatalog)
        await setup.model.refreshControls()
        #expect(!setup.model.isReadingModelCatalog)
        #expect(await provider.reads == 3)
    }

    @Test("Claude Code 的目前模型不在目錄:仍列出目錄的模型可選")
    func claudeStillChoosesWhenCurrentModelIsMissing() async throws {
        let catalog = Self.only(["claude-old"])
        let setup = try await Self.opened(provider: StubCatalog(resolved: catalog))
        try await waitUntil { setup.model.modelCatalog == catalog }

        #expect(setup.model.modelChoices == catalog.catalog.models)
        #expect(setup.model.canChooseModel)
        #expect(!setup.model.agentLacksModelChoice)
        #expect(setup.model.unlistedModel?.id == "claude-opus-5-5")
    }

    @Test("內建目錄含 Opus 5.6 與 Sonnet 5.6", arguments: [("claude-opus-5-6", "Opus 5.6", "Opus"), ("claude-sonnet-5-6", "Sonnet 5.6", "Sonnet")])
    func builtInHasCurrentModels(id: String, name: String, shortName: String) {
        let entry = ModelCatalog.builtIn.entry(id: id)
        #expect(entry?.name == name)
        #expect(entry?.shortName == shortName)
        #expect(entry?.supportsXHigh == true)
    }

    @Test("讀不到目錄(退到內建)不算讀過:間隔內不重讀,滿 60 秒後重讀並換上新目錄")
    func retriesAfterFailedRead() async throws {
        let failed = ResolvedModelCatalog(catalog: .builtIn, source: .builtIn)
        let good = Self.only(["claude-new"])
        let provider = SequenceCatalog([failed, good])
        let setup = try ConversationSetup.setup(modelCatalog: provider)
        await setup.host.setAgentControls(.claude(model: "claude-new"))
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationSetup.snapshot(status: "idle", kind: "claude"))
        await setup.model.poll()
        await setup.model.refreshControls()
        try await Self.waitForRead(setup.model)
        #expect(await provider.reads == 1)

        setup.clock.advance(by: 59)
        await setup.model.refreshControls()
        #expect(!setup.model.isReadingModelCatalog)
        #expect(await provider.reads == 1)

        setup.clock.advance(by: 1)
        await setup.model.refreshControls()
        try await Self.waitForRead(setup.model)
        #expect(await provider.reads == 2)
        #expect(setup.model.modelCatalog == good)
    }

    @Test("讀取途中目前模型換了:讀完對新的模型 id 重新判斷")
    func rechecksModelChangedDuringRead() async throws {
        let provider = HeldCatalog()
        let setup = try ConversationSetup.setup(modelCatalog: provider)
        await setup.host.setAgentControls(.claude(model: "claude-old"))
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationSetup.snapshot(status: "idle", kind: "claude"))
        await setup.model.poll()
        await setup.model.refreshControls()
        try await waitUntil { await provider.reads == 1 }

        await setup.host.setAgentControls(.claude(model: "claude-new"))
        await setup.model.refreshControls()
        await provider.release(Self.only(["claude-old"]))
        try await waitUntil { await provider.reads == 2 }
        #expect(await provider.reads == 2)

        await provider.release(Self.only(["claude-old", "claude-new"]))
        try await Self.waitForRead(setup.model)
        #expect(setup.model.currentModelEntry?.id == "claude-new")
        #expect(await provider.reads == 2)
    }
}
