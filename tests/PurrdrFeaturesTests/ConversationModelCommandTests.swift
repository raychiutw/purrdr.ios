import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 輸入 `/model`、`/effort`(#1413、ADR-0037):Claude Code 且主機有 `agent.controls` 時不送到終端機、不讀畫面,
/// 改開與「⋯ → 模型」相同的控制項 sheet(切換由主機執行)。其他 Agent 或主機沒有能力時照一般指令送出。
@MainActor
@Suite("輸入 /model、/effort 開控制項")
struct ConversationModelCommandTests {
    static let bridge = HerdrCommand.bridge()

    static func prompts(_ setup: ConversationSetup.Setup) async -> [String] {
        await setup.host.bridge.executions.map(\.stdinText).filter { $0.contains(#""method":"agent.prompt""#) }
    }

    @Test("Claude Code 輸入 /model 或 /effort:開控制項 sheet,清掉輸入,不送出、不讀畫面", arguments: ["/model", "/effort", " /model  "])
    func opensControlsSheet(text: String) async throws {
        let (setup, _) = try await ConversationPermissionModeTests.opened()
        setup.model.draft = text

        await setup.model.send()

        #expect(setup.model.showsModelSheet)
        #expect(setup.model.draft.isEmpty)
        #expect(await Self.prompts(setup).isEmpty)
        #expect(await ConversationSetup.paneReads(setup) == 0)
    }

    @Test("帶參數的 /model opus 照一般指令送出,不開 sheet")
    func commandWithArgumentIsSent() async throws {
        let (setup, _) = try await ConversationPermissionModeTests.opened()
        await setup.host.bridge.expect(Self.bridge, reply: ConversationSetup.snapshot(status: "idle"))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.prompted())
        setup.model.draft = "/model opus"

        await setup.model.send()

        #expect(!setup.model.showsModelSheet)
        #expect(await Self.prompts(setup).count == 1)
    }

    @Test("主機沒有 agent.controls 能力:/model 照一般指令送出")
    func hostWithoutControlsSendsNormally() async throws {
        let (setup, _) = try await ConversationPermissionModeTests.opened(reply: .updateRequired)
        await setup.host.bridge.expect(Self.bridge, reply: ConversationSetup.snapshot(status: "idle"))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.prompted())
        setup.model.draft = "/model"

        await setup.model.send()

        #expect(!setup.model.showsModelSheet)
        #expect(await Self.prompts(setup).count == 1)
    }

    @Test("Codex 輸入 /model:照一般指令送出,不開 sheet")
    func codexSendsNormally() async throws {
        let setup = try ConversationSetup.setup()
        await setup.host.bridge.expect(Self.bridge, reply: ConversationSetup.snapshot(status: "idle", kind: "codex"))
        await setup.model.poll()
        await setup.host.bridge.expect(Self.bridge, reply: ConversationSetup.snapshot(status: "idle", kind: "codex"))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.prompted())
        setup.model.draft = "/model"

        await setup.model.send()

        #expect(!setup.model.showsModelSheet)
        #expect(await Self.prompts(setup).count == 1)
    }
}
