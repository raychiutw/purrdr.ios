import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 聊天視窗的建議提示詞(#121、#123、#1409):Claude Code 完成時,輸入列上方顯示**主機判讀**的建議(`pane.screen_state`);
/// 接受只填入輸入框、不送任何 herdr 請求。測試只用假主機送結構化欄位,不出現任何畫面或 Agent 原文(ADR-0037)。
@MainActor
@Suite("建議提示詞(聊天)")
struct ConversationSuggestionTests {
    typealias Setup = ConversationAnswerTests.Setup
    static let bridge = HerdrCommand.bridge()
    static let text = "add subtract to calc.py"

    static func snapshot(status: String, kind: String = "claude") -> FakeReply {
        ConversationAnswerTests.snapshot(status: status, kind: kind)
    }

    /// 主機之後回報的建議(`nil` = 畫面上沒有建議)。
    static func host(_ setup: Setup, suggestion: String?) async {
        await setup.host.screenStateStub.set(.claude(suggestion: suggestion))
    }

    /// 向主機問過建議的次數(指令預算)。
    static func suggestionReads(_ setup: Setup) async -> Int {
        await setup.host.screenStateStub.reads.filter { $0.want.contains(.suggestion) }.count
    }

    /// 完成的 Claude Code,主機回報有建議。
    static func withSuggestion() async throws -> Setup {
        let setup = try ConversationAnswerTests.setup()
        await host(setup, suggestion: text)
        await setup.host.bridge.expect(bridge, reply: snapshot(status: "done"))
        await setup.model.poll()
        return setup
    }

    @Test("Claude Code 完成:問主機一次,顯示它回報的建議;只問建議、不讀 Pane 畫面")
    func doneClaudeShowsSuggestion() async throws {
        let setup = try await Self.withSuggestion()

        #expect(setup.model.suggestion == Self.text)
        #expect(await Self.suggestionReads(setup) == 1)
        #expect(await setup.host.screenStateStub.reads.first?.want == [.suggestion])
        #expect(await ConversationAnswerTests.paneReads(setup) == 0)
        #expect(await setup.host.bridge.unmetExpectations.isEmpty)
    }

    @Test("接受建議:輸入框是建議文字,不送任何 herdr 請求;之後建議不再顯示(輸入框非空)")
    func acceptFillsDraftWithoutSending() async throws {
        let setup = try await Self.withSuggestion()
        await ConversationSlashPanelTests.expectSlashSend(setup)
        let executionsBefore = await setup.host.bridge.executions.count
        let shellBefore = await setup.host.shellCommands.count

        #expect(setup.model.acceptSuggestion())

        #expect(setup.model.draft == Self.text)
        #expect(setup.model.suggestion == nil)
        #expect(await setup.host.bridge.executions.count == executionsBefore)
        #expect(await setup.host.shellCommands.count == shellBefore)
        #expect(setup.model.echoes.isEmpty)
    }

    @Test("主機回報沒有建議(使用者打的字、沒有建議):不顯示")
    func noSuggestionFromHost() async throws {
        let setup = try ConversationAnswerTests.setup()
        await Self.host(setup, suggestion: nil)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))

        await setup.model.poll()

        #expect(setup.model.suggestion == nil)
        #expect(await Self.suggestionReads(setup) == 1)
    }

    @Test(
        "工作中、需要你、非 Claude 的 Agent:不問建議、不顯示",
        arguments: [("working", "claude"), ("blocked", "claude"), ("done", "codex"), ("idle", "codex")]
    )
    func notCompletedClaudeHasNoSuggestion(status: String, kind: String) async throws {
        let setup = try ConversationAnswerTests.setup()
        await Self.host(setup, suggestion: Self.text)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: status, kind: kind))
        if status == "working" || status == "blocked" {
            await setup.host.bridge.expect(Self.bridge, reply: PaneScreens.read("claude-idle"))
        }

        await setup.model.poll()

        #expect(setup.model.suggestion == nil)
        #expect(await Self.suggestionReads(setup) == 0)
    }

    @Test("輸入框已有字:不顯示建議、接受不蓋掉;清空後建議再出現")
    func nonEmptyDraftHidesSuggestion() async throws {
        let setup = try await Self.withSuggestion()
        setup.model.draft = "my own words"

        #expect(setup.model.suggestion == nil)
        #expect(setup.model.acceptSuggestion() == false)
        #expect(setup.model.draft == "my own words")

        setup.model.draft = ""
        #expect(setup.model.suggestion == Self.text)
    }

    @Test("接受建議後把字刪光:建議再出現,輸入框上方是建議卡")
    func clearingAcceptedSuggestionShowsItAgain() async throws {
        let setup = try await Self.withSuggestion()
        #expect(setup.model.topAccessory == .suggestion(Self.text))
        #expect(setup.model.acceptSuggestion())
        #expect(setup.model.topAccessory == nil)

        setup.model.draft = ""

        #expect(setup.model.suggestion == Self.text)
        #expect(setup.model.topAccessory == .suggestion(Self.text))
    }

    @Test("同一段完成期間只問一次(指令預算)")
    func readsOncePerCompletion() async throws {
        let setup = try await Self.withSuggestion()
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))

        await setup.model.poll()

        #expect(setup.model.suggestion == Self.text)
        #expect(await Self.suggestionReads(setup) == 1)
    }

    @Test("離開完成就拿掉建議;再次完成時重問")
    func rereadsAfterWorking() async throws {
        let setup = try await Self.withSuggestion()
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "working"))
        await setup.host.bridge.expect(Self.bridge, reply: PaneScreens.read("claude-idle"))
        await setup.model.poll()
        #expect(setup.model.suggestion == nil)

        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))
        await setup.model.poll()

        #expect(setup.model.suggestion == Self.text)
        #expect(await Self.suggestionReads(setup) == 2)
    }

    @Test("從手機送出:建議立刻拿掉,下次輪詢重問(herdr 可能來不及回報工作中)")
    func sendClearsAndRereads() async throws {
        let setup = try await Self.withSuggestion()
        #expect(setup.model.acceptSuggestion())
        await ConversationSlashPanelTests.expectSlashSend(setup)

        await setup.model.send()

        #expect(setup.model.suggestion == nil)
        await Self.host(setup, suggestion: nil)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))
        await setup.model.poll()
        #expect(await Self.suggestionReads(setup) == 2)
        #expect(setup.model.suggestion == nil)
    }

    @Test("閒置(herdr 已把完成標成看過)也是等下一步:問主機、顯示建議(#121 故事 5)")
    func idleClaudeShowsSuggestion() async throws {
        let setup = try ConversationAnswerTests.setup()
        await Self.host(setup, suggestion: Self.text)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "idle"))

        await setup.model.poll()

        #expect(setup.model.suggestion == Self.text)
        #expect(await Self.suggestionReads(setup) == 1)
    }

    @Test("完成轉閒置不算新的一段:已讀到建議就不重問,建議保留")
    func doneToIdleKeepsSuggestion() async throws {
        let setup = try await Self.withSuggestion()
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "idle"))

        await setup.model.poll()

        #expect(setup.model.suggestion == Self.text)
        #expect(await Self.suggestionReads(setup) == 1)
    }

    @Test("Claude 還沒產生建議:同一段完成期間之後的輪詢再問,有了就停")
    func rereadsUntilSuggestionAppears() async throws {
        let setup = try ConversationAnswerTests.setup()
        await Self.host(setup, suggestion: nil)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))
        await setup.model.poll()
        #expect(setup.model.suggestion == nil)

        await Self.host(setup, suggestion: Self.text)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))
        await setup.model.poll()
        #expect(setup.model.suggestion == Self.text)

        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))
        await setup.model.poll()
        #expect(await Self.suggestionReads(setup) == 2)
    }

    @Test("一直沒有建議:同一段完成期間最多問 3 次(指令預算 R-F01)")
    func rereadsAreBounded() async throws {
        let setup = try ConversationAnswerTests.setup()
        await Self.host(setup, suggestion: nil)
        for _ in 0..<4 {
            await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))
            await setup.model.poll()
        }

        #expect(setup.model.suggestion == nil)
        #expect(await Self.suggestionReads(setup) == 3)
    }

    @Test("連不上主機:拿掉建議;恢復後重問")
    func offlineClearsSuggestion() async throws {
        let setup = try await Self.withSuggestion()
        for _ in 0..<2 {
            await setup.host.bridge.expect(Self.bridge, reply: FakeReply(stderr: Data("ssh: connect to host timed out".utf8), exitCode: 255))
        }
        await setup.model.poll()
        #expect(setup.model.isOffline)
        #expect(setup.model.suggestion == nil)

        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))
        await setup.model.poll()
        #expect(setup.model.suggestion == Self.text)
    }

    @Test("Agent 不在了:拿掉建議")
    func agentGoneClearsSuggestion() async throws {
        let setup = try await Self.withSuggestion()
        await setup.host.bridge.expect(Self.bridge, reply: ConversationModelTests.snapshot { $0["pane_id"] = "w1:p99" })
        await setup.model.poll()

        #expect(setup.model.suggestion == nil)
    }

    @Test("面板剛關掉的這次輪詢:建議立刻出現")
    func suggestionAfterPanelClosesUsesThisPoll() async throws {
        let setup = try await ConversationSlashPanelTests.panelOpen()
        #expect(setup.model.panel != nil)
        await Self.host(setup, suggestion: Self.text)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "idle"))
        await setup.host.bridge.expect(Self.bridge, reply: PaneScreens.read("claude-idle"))
        await setup.model.poll()

        #expect(setup.model.panel == nil)
        #expect(setup.model.suggestion == Self.text)
    }

    // MARK: - 舊主機與看不懂(ADR-0037)

    @Test("主機明確沒宣告 pane_screen_state:不問、不顯示建議、不退回讀畫面")
    func oldHostShowsNothingAndDoesNotReadScreen() async throws {
        let setup = try ConversationAnswerTests.setup()
        await setup.host.screenStateStub.set(.claude(suggestion: Self.text))
        await setup.host.screenStateStub.set(advertised: false)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))

        await setup.model.poll()

        #expect(setup.model.suggestion == nil)
        #expect(await Self.suggestionReads(setup) == 0)
        #expect(await ConversationAnswerTests.paneReads(setup) == 0)
    }

    @Test("主機回報 unknown:不顯示、記一筆診斷類別事件(只記類別與 Agent)")
    func unknownIsNotShownAndReported() async throws {
        let setup = try ConversationAnswerTests.setup()
        await setup.host.screenStateStub.set(ReportedScreenState(agent: "claude", suggestion: .unknown))
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(status: "done"))

        await setup.model.poll()

        #expect(setup.model.suggestion == nil)
        #expect(UnknownInterpretation.kinds(in: ReportedScreenState(suggestion: .unknown)) == [.suggestion])
    }
}
