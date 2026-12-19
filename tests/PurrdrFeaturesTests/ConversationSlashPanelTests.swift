import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Slash 點選行為(#45、#83;一律只填入／參數提示,行為規格 F9.3)。`/model`、`/effort` 開控制項見 `ConversationModelCommandTests`。
/// herdr 走假主機。**不對任何真實 agent 送 slash 指令或按鍵。**
@MainActor
@Suite("Slash 點選")
struct ConversationSlashPanelTests {
    static let bridge = HerdrCommand.bridge()

    static func idle() -> FakeReply { ConversationSetup.snapshot(status: "idle") }

    static func opened(sleeper: RecordingSleeper = RecordingSleeper()) async throws -> ConversationSetup.Setup {
        let setup = try ConversationSetup.setup(sleeper: sleeper)
        await setup.host.bridge.expect(bridge, reply: idle())
        await setup.model.poll()
        return setup
    }

    static func promptRequests(_ setup: ConversationSetup.Setup) async -> [String] {
        await setup.host.bridge.executions.map(\.stdinText).filter { $0.contains(#""method":"agent.prompt""#) }
    }

    /// 送出 slash 指令：新鮮 snapshot + `agent.prompt`。
    static func expectSlashSend(_ setup: ConversationSetup.Setup) async {
        await setup.host.bridge.expect(bridge, reply: idle())
        await setup.host.bridge.expect(bridge, reply: PromptReplies.prompted())
    }

    // MARK: - 點選行為

    @Test(
        "點選任何指令都只填入 `/名稱 `,不送出任何主機指令;有參數提示照樣提示(#83)",
        arguments: [
            SlashCommand(name: "context", summary: "Show context usage"),
            SlashCommand(name: "model", argumentHint: "[model]", summary: "Choose the model"),
            SlashCommand(name: "review", summary: "Review a pull request"),
            SlashCommand(name: "demo-kit:changelog", summary: "Summarize recent changes"),
        ]
    )
    func pickOnlyFills(command: SlashCommand) async throws {
        let setup = try await Self.opened()
        // 備好送出的回應：真的送出就會被用掉。
        await Self.expectSlashSend(setup)
        let executionsBefore = await setup.host.bridge.executions.count
        setup.model.draft = "/" + String(command.name.prefix(3))

        setup.model.pick(slash: command)

        #expect(setup.model.draft == "/\(command.name) ")
        #expect(setup.model.slashArgumentHint == command.argumentHint)
        #expect(await setup.host.bridge.executions.count == executionsBefore)
        #expect(await setup.host.bridge.unmetExpectations.count == 2)
    }

    @Test("選單選用的指令進入文中上色的已知名稱，送出後仍在(#469)")
    func pickedNamesStayKnown() async throws {
        let setup = try await Self.opened()
        #expect(setup.model.inlineSlashNames.isEmpty)
        setup.model.draft = "先 /gri"
        setup.model.pick(slash: SlashCommand(name: "grill", summary: "Grill me"))
        #expect(setup.model.draft == "先 /grill ")
        #expect(setup.model.inlineSlashNames == ["/grill"])
        setup.model.draft = ""
        #expect(setup.model.inlineSlashNames == ["/grill"])
    }

    @Test("在 slash 選單按 Return 選定 `/model`:只填入 `/model `,不送出(#83)")
    func returnInMenuOnlyFills() async throws {
        let setup = try await Self.opened()
        setup.model.draft = "/model"
        await setup.model.slash.load()
        let executionsBefore = await setup.host.bridge.executions.count

        #expect(setup.model.slash.handle(.select))

        #expect(setup.model.draft == "/model ")
        #expect(setup.model.slashArgumentHint == "[model]")
        #expect(await setup.host.bridge.executions.count == executionsBefore)
    }

    @Test("點選有副作用的指令(/compact):只填入 `/compact `,不送出;選填參數照樣淡淡提示")
    func pickSideEffectOnlyFills() async throws {
        let setup = try await Self.opened()
        setup.model.draft = "/comp"

        setup.model.pick(slash: SlashCommand(name: "compact", argumentHint: "[instructions]", summary: "Compact the conversation"))

        #expect(setup.model.draft == "/compact ")
        #expect(await Self.promptRequests(setup).isEmpty)
        #expect(setup.model.slashArgumentHint == "[instructions]")
    }

    @Test("點選需要參數的指令：填入 `/名稱 ` 並在游標後提示;開始打參數就不再提示")
    func pickRequiredArgumentShowsHint() async throws {
        let setup = try await Self.opened()
        setup.model.draft = "/add"

        setup.model.pick(slash: SlashCommand(name: "add-dir", argumentHint: "<path>", summary: "Add a working directory"))

        #expect(setup.model.draft == "/add-dir ")
        #expect(setup.model.slashArgumentHint == "<path>")
        #expect(await Self.promptRequests(setup).isEmpty)
        setup.model.draft = "/add-dir ~/src"
        #expect(setup.model.slashArgumentHint == nil)
    }

    @Test("文字中間選定需要參數的 skill:游標後提示參數;開始打參數就不再提示(#230)")
    func inlinePickShowsArgumentHint() async throws {
        let setup = try await Self.opened()
        let draft = "請 /ad 這裡"
        setup.model.updateDraftCaret(5, in: draft)
        setup.model.draft = draft

        setup.model.pick(slash: SlashCommand(name: "add-dir", argumentHint: "<path>", summary: "Add a working directory"))

        #expect(setup.model.draft == "請 /add-dir 這裡")
        #expect(setup.model.draftCaret == 11)
        #expect(setup.model.slashArgumentHint == "<path>")
        #expect(await Self.promptRequests(setup).isEmpty)
        setup.model.draft = "請 /add-dir ~ 這裡"
        #expect(setup.model.slashArgumentHint == nil)
    }
}
