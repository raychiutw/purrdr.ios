import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// Claude 權限模式膠囊(#306、#1406):目前模式與可選項來自主機的 `agent.controls`(結構化欄位,不讀畫面);
/// 切換由主機執行(`ConversationControlSwitchTests`,#1407)。**不對任何真實 agent 送按鍵。**
@MainActor
@Suite("Claude 權限模式")
struct ConversationPermissionModeTests {
    static let bridge = HerdrCommand.bridge()

    /// 開好聊天,並讀一次主機回報的控制狀態(`reported` 預設是一般模式、三種可切換)。
    static func opened(
        reported: ReportedAgentControls = .claude(), reply: AgentControlsStub.Reply? = nil,
        links: ConversationModel.HostLinks = .init()
    ) async throws -> (setup: ConversationAnswerTests.Setup, reader: RoutingHost) {
        let setup = try ConversationAnswerTests.setup(sleeper: RecordingSleeper { $0 == .milliseconds(300) }, links: links)
        await setup.host.setAgentControls(reply ?? .controls(reported))
        await setup.host.bridge.expect(bridge, reply: ConversationAnswerTests.snapshot(status: "idle"))
        await setup.model.poll()
        await setup.model.refreshControls()
        return (setup, setup.host)
    }

    @Test("目前模式取自主機回報,不讀畫面")
    func readsCurrentModeFromHost() async throws {
        let (setup, _) = try await Self.opened(reported: .claude(mode: "acceptEdits"))

        #expect(setup.model.permissionMode == .acceptEdits)
        #expect(await ConversationAnswerTests.paneReads(setup) == 0)
    }

    @Test("只有 Claude Code 有權限模式")
    func onlyClaude() async throws {
        let setup = try ConversationAnswerTests.setup()
        await setup.host.bridge.expect(Self.bridge, reply: ConversationAnswerTests.snapshot(status: "idle", kind: "codex"))
        await setup.model.poll()

        #expect(!setup.model.supportsPermissionMode)
    }

    @Test("主機回報變了就跟著變(電腦端改了模式),不需要讀畫面")
    func hostChangeSyncs() async throws {
        let (setup, reader) = try await Self.opened(reported: .claude(mode: "plan"))
        #expect(setup.model.permissionMode == .plan)

        await reader.setAgentControls(.claude(mode: "acceptEdits"))
        await setup.model.refreshControls()

        #expect(setup.model.permissionMode == .acceptEdits)
        #expect(await ConversationAnswerTests.paneReads(setup) == 0)
    }

    @Test(
        "認得 6 種模式(主機回報的值)",
        arguments: [
            ("normal", AgentPermissionMode.normal), ("acceptEdits", .acceptEdits), ("plan", .plan),
            ("auto", .auto), ("dontAsk", .dontAsk), ("bypassPermissions", .bypassPermissions),
        ]
    )
    func sixModes(value: String, expected: AgentPermissionMode) async throws {
        let (setup, _) = try await Self.opened(reported: .claude(mode: value))
        #expect(setup.model.permissionMode == expected)
    }

    @Test("主機讀不出模式(unknown):沒有目前模式、不能切換,不猜")
    func unknownModeIsNotGuessed() async throws {
        let (setup, _) = try await Self.opened(reported: .claude(mode: nil))

        #expect(setup.model.permissionMode == nil)
        #expect(!setup.model.canSwitchPermissionMode)
    }

    @Test("主機回報這個 Agent 沒有權限模式(unsupported):不顯示權限模式控制,即使它是 Claude 方言")
    func unsupportedFromHostHidesPermissionMode() async throws {
        let unsupported = ReportedAgentControls(
            model: .value("claude-opus-5-5"), effort: .value("medium"), permissionMode: ReportedControl(state: .unsupported))
        let (setup, _) = try await Self.opened(reported: unsupported)

        #expect(!setup.model.supportsPermissionMode)
        #expect(!setup.model.canSwitchPermissionMode)
    }

    @Test("effort 選項取自主機(不從模型目錄推);主機只給預設五級時標出來")
    func effortChoicesComeFromHost() async throws {
        let narrowed = ReportedAgentControls(
            model: .value("claude-opus-5-5"), effort: .value("medium"), permissionMode: .value("normal"),
            permissionModeOptions: ["normal"], effortOptions: ["low", "medium", "high"], effortOptionsSource: "catalog")
        let (setup, reader) = try await Self.opened(reported: narrowed)
        #expect(setup.model.controls.effortOptions == ["low", "medium", "high"])
        #expect(!setup.model.controls.effortOptionsAreDefault)

        await reader.setAgentControls(.claude())
        await setup.model.refreshControls()
        #expect(setup.model.controls.effortOptions == ["low", "medium", "high", "xhigh", "max"])
        #expect(setup.model.controls.effortOptionsAreDefault)
    }

    @Test("主機沒給 effort 選項:沒有選項,不退回面板滑桿的層級")
    func noHostEffortOptionsMeansNoChoices() async throws {
        let none = ReportedAgentControls(
            model: .value("claude-opus-5-5"), effort: .value("medium"), permissionMode: .value("normal"),
            permissionModeOptions: ["normal"], effortOptions: [])
        let (setup, _) = try await Self.opened(reported: none)

        #expect(setup.model.effortChoices.isEmpty)
        #expect(setup.model.currentEffortChoice == "medium", "目前值取自主機回報")
    }

    // MARK: - 可選項與切不到

    @Test("選項取自主機回報,app 不過濾也不補:主機多回 auto 就列 auto")
    func optionsComeFromHost() async throws {
        let (setup, reader) = try await Self.opened(reported: .claude(mode: "plan"))
        #expect(setup.model.permissionModeOptions == [.normal, .acceptEdits, .plan])

        await reader.setAgentControls(.claude(mode: "plan", options: ["normal", "acceptEdits", "plan", "auto"]))
        await setup.model.refreshControls()

        #expect(setup.model.permissionModeOptions == [.normal, .acceptEdits, .plan, .auto])
    }

    @Test("目前是 dontAsk:清單多一列顯示它,但選不到也切不過去")
    func dontAskIsDisplayedNotSwitchable() async throws {
        let (setup, _) = try await Self.opened(reported: .claude(mode: "dontAsk"))
        #expect(setup.model.permissionModeOptions == [.normal, .acceptEdits, .plan, .dontAsk])

        await setup.model.setPermissionMode(.dontAsk)

        #expect(await setup.host.agentControlSwitches.isEmpty)
        #expect(setup.model.controlSwitchFailure == nil)
    }

    // MARK: - 主機服務太舊與讀取失敗(#1406)

    @Test("主機沒宣告 agent_controls:顯示需要更新主機服務,不退回讀畫面或對話紀錄")
    func hostWithoutCapabilityDoesNotFallBack() async throws {
        let (setup, _) = try await Self.opened(reply: .updateRequired)

        #expect(setup.model.controlsNeedHostUpdate)
        #expect(setup.model.permissionMode == nil)
        #expect(setup.model.modelName == nil)
        #expect(setup.model.permissionModeLock == .hostServiceOutdated)
        #expect(setup.model.modelChoiceLock == .hostServiceOutdated)
        #expect(!setup.model.canSwitchPermissionMode)
        #expect(await ConversationAnswerTests.paneReads(setup) == 0)
    }

    @Test("讀取失敗(連線、Pane 不見):沿用上次的值,不顯示需要更新")
    func readFailureKeepsLastValues() async throws {
        let (setup, reader) = try await Self.opened(reported: .claude(mode: "plan"))

        await reader.setAgentControls(.failure)
        await setup.model.refreshControls()

        #expect(setup.model.permissionMode == .plan)
        #expect(!setup.model.controlsNeedHostUpdate)
    }

    @Test("主機升級後重讀:更新提示消失、值出現")
    func upgradeClearsUpdateHint() async throws {
        let (setup, reader) = try await Self.opened(reply: .updateRequired)
        #expect(setup.model.controlsNeedHostUpdate)

        await reader.setAgentControls(.claude(mode: "plan"))
        await setup.model.refreshControls()

        #expect(!setup.model.controlsNeedHostUpdate)
        #expect(setup.model.permissionMode == .plan)
    }
}
