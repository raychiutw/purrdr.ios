import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// Claude 權限模式膠囊(#306、#1406):目前模式與可選項來自主機的 `agent.controls`(結構化欄位,不讀畫面);
/// 切換仍是 Shift+Tab 加讀畫面驗證(切換程序,#1407 才改)。**不對任何真實 agent 送按鍵。**
@MainActor
@Suite("Claude 權限模式")
struct ConversationPermissionModeTests {
    static let bridge = HerdrCommand.bridge()

    static func screen(_ mode: AgentPermissionMode) -> FakeReply {
        let footer = switch mode {
        case .normal: "? for shortcuts"
        case .acceptEdits: "⏵⏵ accept edits on (shift+tab to cycle)"
        case .plan: "⏸ plan mode on (shift+tab to cycle)"
        case .bypassPermissions: "⏵⏵ bypass permissions on (shift+tab to cycle)"
        case .auto: "⏵⏵ auto mode on (shift+tab to cycle)"
        case .dontAsk: "⏵⏵ don't ask on (shift+tab to cycle)"
        }
        return PaneScreens.read(text: "│ > ▌ │\n  \(footer)\n")
    }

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

    static func shiftTabCount(_ setup: ConversationAnswerTests.Setup) async -> Int {
        await ConversationAnswerTests.keyRequests(setup).filter { $0 == ConversationAnswerTests.keys(["shift+tab"]) }.count
    }

    @Test("目前模式取自主機回報,不讀畫面")
    func readsCurrentModeFromHost() async throws {
        let (setup, _) = try await Self.opened(reported: .claude(mode: "acceptEdits"))

        #expect(setup.model.permissionMode == .acceptEdits)
        #expect(await ConversationAnswerTests.paneReads(setup) == 0)
    }

    @Test("切到目標:每按一次 Shift+Tab 就讀畫面對照,到了就停")
    func switchesUntilTargetShown() async throws {
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.acceptEdits))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.plan))

        await setup.model.setPermissionMode(.plan)

        #expect(await Self.shiftTabCount(setup) == 2)
        #expect(setup.model.permissionMode == .plan)
        #expect(setup.model.notice == nil)
        #expect(!setup.model.isSwitchingPermissionMode)
    }

    @Test("已經是目標模式不送任何按鍵")
    func alreadyThere() async throws {
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.plan))

        await setup.model.setPermissionMode(.plan)

        #expect(await Self.shiftTabCount(setup) == 0)
    }

    @Test("畫面一直對不上:試滿次數後說明「試了 N 次」,保留實際模式,可再試")
    func failureExplainsAndAllowsRetry() async throws {
        // 目標是 Plan:畫面一直停在 Normal(沒有切換成功),不是輪替一圈。
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        for _ in 0..<AgentPermissionMode.maximumSwitchAttempts {
            await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
            await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        }

        await setup.model.setPermissionMode(.plan)

        #expect(await Self.shiftTabCount(setup) == AgentPermissionMode.maximumSwitchAttempts)
        #expect(setup.model.permissionModeFailure == .notReached(attempts: AgentPermissionMode.maximumSwitchAttempts, target: .plan))
        #expect(setup.model.permissionMode == .normal)
        #expect(!setup.model.isSwitchingPermissionMode)
        #expect(setup.model.canSwitchPermissionMode)
    }

    @Test("按鍵送不出去:提示並可再試")
    func keysFailure() async throws {
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        await setup.host.bridge.expect(Self.bridge, reply: FakeReply(stdout: Data(), exitCode: 1))

        await setup.model.setPermissionMode(.plan)

        #expect(setup.model.permissionModeFailure == .keysFailed(target: .plan))
        #expect(!setup.model.isSwitchingPermissionMode)
    }

    @Test("只有 Claude Code 有權限模式")
    func onlyClaude() async throws {
        let setup = try ConversationAnswerTests.setup()
        await setup.host.bridge.expect(Self.bridge, reply: ConversationAnswerTests.snapshot(status: "idle", kind: "codex"))
        await setup.model.poll()

        #expect(!setup.model.supportsPermissionMode)
    }

    @Test("主機沒開略過權限:輪替一圈回到起點就停,說明主機沒開、不連按")
    func bypassUnavailableStopsAfterOneCycle() async throws {
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        for shown in [AgentPermissionMode.acceptEdits, .plan, .normal] {
            await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
            await setup.host.bridge.expect(Self.bridge, reply: Self.screen(shown))
        }

        await setup.model.setPermissionMode(.bypassPermissions)

        #expect(await Self.shiftTabCount(setup) == 3)
        #expect(setup.model.permissionModeFailure == .modeUnavailable(.bypassPermissions))
        #expect(setup.model.permissionMode == .normal)
        #expect(setup.model.canSwitchPermissionMode)
    }

    @Test("再試一次:對上次失敗的目標重來,成功後清掉失敗")
    func retryRepeatsFailedTarget() async throws {
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        await setup.host.bridge.expect(Self.bridge, reply: FakeReply(stdout: Data(), exitCode: 1))
        await setup.model.setPermissionMode(.acceptEdits)
        #expect(setup.model.permissionModeFailure == .keysFailed(target: .acceptEdits))
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.acceptEdits))

        await setup.model.retryPermissionMode()

        #expect(setup.model.permissionMode == .acceptEdits)
        #expect(setup.model.permissionModeFailure == nil)
    }

    @Test("切換中離開聊天(取消):不再讀畫面、不當成失敗")
    func cancellationStopsSwitching() async throws {
        let sleeper = RecordingSleeper()
        let setup = try ConversationAnswerTests.setup(sleeper: sleeper)
        await setup.host.setAgentControls(.claude())
        await setup.host.bridge.expect(Self.bridge, reply: ConversationAnswerTests.snapshot(status: "idle"))
        await setup.model.poll()
        await setup.model.refreshControls()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
        let task = Task { await setup.model.setPermissionMode(.plan) }
        while await !sleeper.requested.contains(.milliseconds(300)) { await Task.yield() }

        task.cancel()
        await task.value

        #expect(await Self.shiftTabCount(setup) == 1)
        #expect(setup.model.permissionModeFailure == nil)
        #expect(!setup.model.isSwitchingPermissionMode)
    }

    // MARK: - 以主機回報為準(#1406)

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

    @Test("剛切換、主機回報還沒跟上:先顯示切到的模式;主機的值一變就以主機為準")
    func switchedModeHoldsUntilHostCatchesUp() async throws {
        let (setup, reader) = try await Self.opened(reported: .claude(mode: "normal"))
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.acceptEdits))

        await setup.model.setPermissionMode(.acceptEdits)
        #expect(setup.model.permissionMode == .acceptEdits, "主機還回報 normal,先顯示切到的")

        await setup.model.refreshControls()
        #expect(setup.model.permissionMode == .acceptEdits, "主機的值沒變,仍顯示切到的")

        await reader.setAgentControls(.claude(mode: "plan"))
        await setup.model.refreshControls()
        #expect(setup.model.permissionMode == .plan, "電腦端又改了,以主機為準")
    }

    @Test("切換沒反映出來:主機連續讀到舊值 N 次就作廢、改顯示主機的值,並記一筆 unknown 診斷")
    func switchedModeExpiresWhenHostNeverCatchesUp() async throws {
        let recorded = Mutex<[DiagnosticEvent]>([])
        let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { event in recorded.withLock { $0.append(event) } })
        let (setup, _) = try await Self.opened(reported: .claude(mode: "normal"), links: .init(diagnosticEvents: events))
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.acceptEdits))
        await setup.model.setPermissionMode(.acceptEdits)

        for _ in 1..<AgentControls.SwitchedMode.maximumReads {
            await setup.model.refreshControls()
            #expect(setup.model.permissionMode == .acceptEdits, "還沒到上限,仍顯示切到的")
        }
        await setup.model.refreshControls()
        await events.flush()

        #expect(setup.model.permissionMode == .normal, "到上限:不再顯示切到的,以主機的值為準")
        let kinds = recorded.withLock { $0 }.compactMap { event -> String? in
            if case .interpretationUnknown(let kind, _) = event { kind } else { nil }
        }
        #expect(kinds == ["permission_mode_switch"])
    }

    @Test("主機的值在上限內跟上:作廢但不記診斷")
    func switchedModeCaughtUpIsNotReported() async throws {
        let recorded = Mutex<[DiagnosticEvent]>([])
        let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { event in recorded.withLock { $0.append(event) } })
        let (setup, reader) = try await Self.opened(reported: .claude(mode: "normal"), links: .init(diagnosticEvents: events))
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.acceptEdits))
        await setup.model.setPermissionMode(.acceptEdits)

        await reader.setAgentControls(.claude(mode: "acceptEdits"))
        await setup.model.refreshControls()
        await reader.setAgentControls(.claude(mode: "plan"))
        await setup.model.refreshControls()
        await events.flush()

        #expect(setup.model.permissionMode == .plan)
        #expect(recorded.withLock { $0 }.isEmpty)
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

        #expect(await Self.shiftTabCount(setup) == 0)
        #expect(setup.model.permissionModeFailure == nil)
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

    @Test("沒開 auto:輪替一圈沒出現就停,說明切不到、不連按")
    func autoUnavailableStopsAfterOneCycle() async throws {
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.normal))
        for shown in [AgentPermissionMode.acceptEdits, .plan, .normal] {
            await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
            await setup.host.bridge.expect(Self.bridge, reply: Self.screen(shown))
        }

        await setup.model.setPermissionMode(.auto)

        #expect(await Self.shiftTabCount(setup) == 3)
        #expect(setup.model.permissionModeFailure == .modeUnavailable(.auto))
        #expect(setup.model.permissionModeFailure?.target == nil, "再試沒有意義")
    }

    @Test("畫面上出現 auto 就算可用:輪替到 auto 切換成功並加入清單")
    func autoSeenOnScreenBecomesAvailable() async throws {
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.plan))
        await setup.host.bridge.expect(Self.bridge, reply: PromptReplies.keysAccepted)
        await setup.host.bridge.expect(Self.bridge, reply: Self.screen(.auto))

        await setup.model.setPermissionMode(.auto)

        #expect(setup.model.permissionMode == .auto)
        #expect(setup.model.permissionModeFailure == nil)
    }

    @Test("Agent 在等使用者:不送 Shift+Tab(避免變成核准)")
    func blockedSendsNoKeys() async throws {
        let (setup, _) = try await Self.opened()
        await setup.host.bridge.expect(Self.bridge, reply: ConversationAnswerTests.snapshot(status: "blocked"))
        await setup.host.bridge.expect(Self.bridge, reply: PaneScreens.read("claude-bash"))
        await setup.model.poll()
        #expect(setup.model.permissionModeLock == .waitingForYou)

        await setup.model.setPermissionMode(.plan)

        #expect(await Self.shiftTabCount(setup) == 0)
    }

    // MARK: - Codex 只顯示核准政策(#383)

}
