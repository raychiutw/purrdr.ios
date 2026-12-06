import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 提問或核准只能到終端機回答、Claude Code hook 又還沒開啟時(#989):聊天卡片要有「開啟 hook」入口,
/// 同意、唯讀與被鎖的規則沿用主機設定頁同一個 `ClaudeHooksSettingsModel`。
@MainActor
@Suite("聊天:Claude Code hook 的開啟入口", .timeLimit(.minutes(1)))
struct ConversationClaudeHookOfferTests {
    private final class Box: Sendable {
        let value: Mutex<ClaudeHooksState>
        init(_ state: ClaudeHooksState) { value = Mutex(state) }
    }

    private struct HooksConnection: ForwardingHostConnection, ClaudeHooksManaging {
        let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        let state: Box
        var readOnly = false

        func isReadOnlyDevice() async throws -> Bool { readOnly }
        func claudeHooksState() async throws -> ClaudeHooksState { state.value.withLock { $0 } }
        func installClaudeHooks() async throws -> ClaudeHooksState {
            state.value.withLock {
                $0 = ClaudeHooksState(isActive: true, claudeFound: true)
                return $0
            }
        }
        func removeClaudeHooks() async throws -> ClaudeHooksState { state.value.withLock { $0 } }
    }

    private static func setup(
        hooks: ClaudeHooksState, readOnly: Bool = false
    ) throws -> (setup: ConversationAnswerTests.Setup, hooks: ClaudeHooksSettingsModel) {
        let connection = HooksConnection(state: Box(hooks), readOnly: readOnly)
        let model = ClaudeHooksSettingsModel(connection: connection)
        let setup = try ConversationAnswerTests.setup(links: .init(claudeHooks: model))
        return (setup, model)
    }

    private static let notInstalled = ClaudeHooksState(isActive: false, claudeFound: true)

    @Test("hook 沒裝:提問畫面出現開啟入口,同意後才送出,開啟後入口消失")
    func offersInstallThenHides() async throws {
        let (setup, hooks) = try Self.setup(hooks: Self.notInstalled)
        await ConversationAnswerTests.expectPoll(setup, screen: "claude-ask-question")
        await setup.model.poll()
        #expect(!setup.model.offersClaudeHook)

        await setup.model.prepareClaudeHook()
        #expect(setup.model.offersClaudeHook)

        hooks.requestInstall()
        #expect(hooks.isConfirmingInstall)
        await hooks.confirmInstall()

        #expect(hooks.content == .loaded(ClaudeHooksState(isActive: true, claudeFound: true)))
        #expect(!setup.model.offersClaudeHook)
    }

    @Test("hook 已開啟:沒有開啟入口")
    func activeShowsNothing() async throws {
        let (setup, _) = try Self.setup(hooks: ClaudeHooksState(isActive: true, claudeFound: true))
        await ConversationAnswerTests.expectPoll(setup, screen: "claude-ask-question")
        await setup.model.poll()
        await setup.model.prepareClaudeHook()

        #expect(!setup.model.offersClaudeHook)
    }

    @Test("唯讀裝置:沒有開啟入口")
    func readOnlyShowsNothing() async throws {
        let (setup, _) = try Self.setup(hooks: Self.notInstalled, readOnly: true)
        await ConversationAnswerTests.expectPoll(setup, screen: "claude-ask-question")
        await setup.model.poll()
        await setup.model.prepareClaudeHook()

        #expect(!setup.model.offersClaudeHook)
    }

    @Test("設定被鎖:沒有開啟入口")
    func lockedShowsNothing() async throws {
        let (setup, _) = try Self.setup(hooks: ClaudeHooksState(isActive: false, claudeFound: true, lockedReason: "disableAllHooks is set"))
        await ConversationAnswerTests.expectPoll(setup, screen: "claude-ask-question")
        await setup.model.poll()
        await setup.model.prepareClaudeHook()

        #expect(!setup.model.offersClaudeHook)
    }

    @Test("沒有接 hook 設定(例如沒有主機服務連線):沒有入口")
    func noModelNoOffer() async throws {
        let setup = try ConversationAnswerTests.setup(links: .init())
        await ConversationAnswerTests.expectPoll(setup, screen: "claude-ask-question")
        await setup.model.poll()
        await setup.model.prepareClaudeHook()

        #expect(!setup.model.offersClaudeHook)
    }
}
