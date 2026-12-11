import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 提問或核准只能到終端機回答、Claude Code hook 又還沒開啟時(#989):聊天卡片要有「開啟」入口,
/// 讀不到狀態時要說明並給「再試一次」(同 #949 的整合入口),
/// 同意、唯讀與被鎖的規則沿用主機設定頁同一個 `ClaudeHooksSettingsModel`。
@MainActor
@Suite("聊天:Claude Code hook 的開啟入口", .timeLimit(.minutes(1)))
struct ConversationClaudeHookOfferTests {
    private final class Box: Sendable {
        let value: Mutex<ClaudeHooksState>
        let fails = Mutex(false)
        init(_ state: ClaudeHooksState) { value = Mutex(state) }
    }

    private struct HooksConnection: ForwardingHostConnection, ClaudeHooksManaging {
        let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        let state: Box
        var readOnly = false

        func isReadOnlyDevice() async throws -> Bool { readOnly }
        func claudeHooksState() async throws -> ClaudeHooksState {
            if state.fails.withLock({ $0 }) { throw HostServiceError.unexpectedResponse }
            return state.value.withLock { $0 }
        }
        func installClaudeHooks() async throws -> ClaudeHooksState {
            state.value.withLock {
                $0 = ClaudeHooksState(isActive: true, claudeFound: true)
                return $0
            }
        }
        func removeClaudeHooks() async throws -> ClaudeHooksState { state.value.withLock { $0 } }
    }

    private static func setup(
        hooks: ClaudeHooksState, readOnly: Bool = false, failing: Bool = false, integration: AgentIntegrationModel? = nil
    ) throws -> (setup: ConversationAnswerTests.Setup, hooks: ClaudeHooksSettingsModel, box: Box) {
        let box = Box(hooks)
        box.fails.withLock { $0 = failing }
        let model = ClaudeHooksSettingsModel(connection: HooksConnection(state: box, readOnly: readOnly))
        let setup = try ConversationAnswerTests.setup(links: .init(agentIntegration: integration, claudeHooks: model))
        return (setup, model, box)
    }

    private static let notInstalled = ClaudeHooksState(isActive: false, claudeFound: true)

    private static func prepared(_ setup: ConversationAnswerTests.Setup) async {
        await ConversationAnswerTests.expectPoll(setup, screen: "claude-ask-question")
        await setup.model.poll()
        await setup.model.prepareClaudeHook()
    }

    @Test("hook 沒裝:提問畫面出現開啟入口,同意後才送出,開啟後入口消失")
    func offersInstallThenHides() async throws {
        let (setup, hooks, _) = try Self.setup(hooks: Self.notInstalled)
        await ConversationAnswerTests.expectPoll(setup, screen: "claude-ask-question")
        await setup.model.poll()
        // 提示一出現,model 自己在背景讀 hook 狀態,不靠卡片 view 的 `.task`(#1288:聊天列表的卡片沒有執行它,入口永遠不出現)。
        await setup.model.claudeHookPreparation?.value
        #expect(setup.model.claudeHookOffer == .install)

        hooks.requestInstall()
        #expect(hooks.isConfirmingInstall)
        await hooks.acceptInstall()?.value

        #expect(hooks.content == .loaded(ClaudeHooksState(isActive: true, claudeFound: true)))
        #expect(setup.model.claudeHookOffer == nil)
    }

    @Test("Codex 的聊天:Claude Code hook 入口不出現(只對 Claude Code),即使 hook 沒裝、也不會去讀狀態(#1048)")
    func codexChatNeverOffersClaudeHook() async throws {
        let (setup, hooks, _) = try Self.setup(hooks: Self.notInstalled)
        await ConversationAnswerTests.expectPoll(setup, kind: "codex", screen: nil)
        await setup.model.poll()
        await setup.model.prepareClaudeHook()

        #expect(setup.model.claudeHookOffer == nil)
        #expect(hooks.needsLoad, "Codex 的聊天不該為 Claude hook 讀主機狀態")
    }

    @Test("hook 已開啟:沒有入口")
    func activeShowsNothing() async throws {
        let (setup, _, _) = try Self.setup(hooks: ClaudeHooksState(isActive: true, claudeFound: true))
        await Self.prepared(setup)

        #expect(setup.model.claudeHookOffer == nil)
    }

    @Test("唯讀裝置:沒有入口")
    func readOnlyShowsNothing() async throws {
        let (setup, _, _) = try Self.setup(hooks: Self.notInstalled, readOnly: true)
        await Self.prepared(setup)

        #expect(setup.model.claudeHookOffer == nil)
    }

    @Test("設定被鎖:沒有入口")
    func lockedShowsNothing() async throws {
        let (setup, _, _) = try Self.setup(hooks: ClaudeHooksState(isActive: false, claudeFound: true, lockedReason: "disableAllHooks is set"))
        await Self.prepared(setup)

        #expect(setup.model.claudeHookOffer == nil)
    }

    @Test("讀不到狀態:卡片顯示讀不到,再試一次成功後變成開啟入口")
    func unreadableThenRetry() async throws {
        let (setup, hooks, box) = try Self.setup(hooks: Self.notInstalled, failing: true)
        await Self.prepared(setup)

        #expect(setup.model.claudeHookOffer == .unreadable)

        box.fails.withLock { $0 = false }
        await setup.model.retryClaudeHook()

        #expect(hooks.content == .loaded(Self.notInstalled))
        #expect(setup.model.claudeHookOffer == .install)
    }

    @Test("讀不到狀態、重試仍失敗:維持讀不到,不會變成什麼都沒有")
    func unreadableStaysUntilRecovered() async throws {
        let (setup, _, _) = try Self.setup(hooks: Self.notInstalled, failing: true)
        await Self.prepared(setup)

        await setup.model.retryClaudeHook()

        #expect(setup.model.claudeHookOffer == .unreadable)
    }

    @Test("Agent 整合還沒好:整合入口優先,hook 入口先不出現;裝好但要重開時仍不出現")
    func integrationOfferTakesPriority() async throws {
        let provider = ScriptedIntegration(status: [AgentIntegrationEntry(agent: .claude, state: .notInstalled)])
        let integration = AgentIntegrationModel(
            provider: provider, consent: InMemoryAgentIntegrationConsent(consented: []), hostKey: "host", isReadOnly: { false })
        let (setup, _, _) = try Self.setup(hooks: Self.notInstalled, integration: integration)
        await Self.prepared(setup)
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.questionIntegrationStatus == .needsInstall)
        #expect(setup.model.claudeHookOffer == nil)

        await setup.model.installIntegration()
        await integration.confirmConsent()

        #expect(setup.model.questionIntegrationStatus == .installed(restartRequired: true))
        #expect(setup.model.claudeHookOffer == nil)
    }

    @Test("Agent 整合已是最新:hook 入口照常出現")
    func integrationCurrentShowsHookOffer() async throws {
        let provider = ScriptedIntegration(status: [AgentIntegrationEntry(agent: .claude, state: .current)])
        let integration = AgentIntegrationModel(
            provider: provider, consent: InMemoryAgentIntegrationConsent(consented: []), hostKey: "host", isReadOnly: { false })
        let (setup, _, _) = try Self.setup(hooks: Self.notInstalled, integration: integration)
        await Self.prepared(setup)
        await setup.model.prepareQuestionIntegration()

        #expect(setup.model.questionIntegrationStatus == nil)
        #expect(setup.model.claudeHookOffer == .install)
    }
}

/// 畫面接線守門:入口只依 `claudeHookOffer` 顯示,兩種卡片都有掛上,識別碼存在(沒有 app 宿主的 View 層替代)。
@Suite("聊天:Claude Code hook 入口的畫面接線")
struct ClaudeHookOfferWiringTests {
    private static func file(_ name: String) throws -> SourceFile {
        try #require(SourceScan.files(.features).first { $0.name.hasSuffix(name) }, "找不到 \(name)")
    }

    @Test("提問卡與核准卡都掛上入口;入口只在 install 或 unreadable 時畫東西")
    func offerIsWiredIntoBothCards() throws {
        #expect(try Self.file("NeedsYouCard.swift").contains("ClaudeHookOffer(conversation:"))
        #expect(try Self.file("AgentRequestCardViews.swift").contains("ClaudeHookOffer(conversation:"))
        let section = try Self.file("ClaudeHooksSection.swift")
        #expect(section.contains("conversation.claudeHookOffer"))
        for identifier in ["prompt.claudeHook.hint", "prompt.claudeHook.turnOn", "prompt.claudeHook.retry", "prompt.claudeHook.unreadable"] {
            #expect(section.contains("\"\(identifier)\""), "缺少識別碼 \(identifier)")
        }
    }

    @Test("同意文字:用使用者定案的白話,不寫原理(#1119)")
    func consentCopyIsPlain() throws {
        // 同意內容在統一的「寫入主機設定」sheet(#1262);「只加自己的項目」由檔案清單的說明句提供
        let section = try Self.file("WriteHostConsent.swift")
        let text = section.tokens.map(\.text).joined(separator: " ")
        #expect(text.contains("This lets Claude Code on this host send its questions and approvals to your phone."))
        #expect(text.contains("Purrdr only adds its own items. Your other settings stay the same."))
        #expect(!text.contains("Purrdr adds one small item to Claude Code on this host"))
    }
}
