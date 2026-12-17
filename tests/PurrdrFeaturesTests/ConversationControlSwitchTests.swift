import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 模型、effort、權限模式的切換由主機執行(#1407、ADR-0037):app 只送 `agent.controls.switch`,
/// 依主機回報的 outcome / reason 與內嵌的 controls 更新畫面;**不送 Shift+Tab、不送 /model、/effort、不讀畫面確認**。
/// 主機以結構化結果回應(假主機扮演),測試不含任何 Agent 原始畫面文字。
@MainActor
@Suite("主機執行的控制切換")
struct ConversationControlSwitchTests {
    typealias Result = AgentControlSwitchResult

    private static func opened(reported: ReportedAgentControls = .claude()) async throws -> (setup: ConversationAnswerTests.Setup, host: RoutingHost) {
        let (setup, reader) = try await ConversationPermissionModeTests.opened(reported: reported)
        return (setup, reader)
    }

    @Test("權限模式切換成功:請求帶 pane、控制種類、目標與 session;結果內嵌的 controls 直接生效,不讀畫面、不送按鍵")
    func permissionModeSwitched() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(.result(.result(.permissionMode, requested: "plan", .switched, controls: .claude(mode: "plan"))))

        await setup.model.setPermissionMode(.plan)

        let calls = await host.agentControlSwitches
        #expect(calls.map(\.control) == [.permissionMode] && calls.map(\.value) == ["plan"])
        #expect(calls.first?.session == ConversationModelTests.sessionID)
        #expect(setup.model.permissionMode == .plan)
        #expect(setup.model.controlSwitchFailure == nil)
        #expect(await ConversationAnswerTests.paneReads(setup) == 0)
        #expect(await ConversationAnswerTests.keyRequests(setup).isEmpty)
        #expect(setup.haptics.played.contains(.selection))
    }

    @Test("effort 切換成功:以結果內嵌的 controls 更新目前層級")
    func effortSwitched() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(.result(.result(.effort, requested: "high", .switched, controls: .claude(effort: "high"))))

        await setup.model.chooseEffort(named: "high")

        #expect(await host.agentControlSwitches.map(\.control) == [.effort])
        #expect(setup.model.currentEffortChoice == "high")
        #expect(await ConversationAnswerTests.keyRequests(setup).isEmpty)
    }

    @Test("模型切換成功:送目錄名稱,以結果內嵌的 controls 更新目前模型")
    func modelSwitched() async throws {
        let (setup, host) = try await Self.opened(reported: .claude(model: "claude-opus-5-5"))
        let sonnet = try #require(ModelCatalog.builtIn.entry(id: "claude-sonnet-5-5"))
        await host.setAgentControlsSwitch(.result(.result(.model, requested: sonnet.name, .switched, controls: .claude(model: "claude-sonnet-5-5"))))

        #expect(setup.model.modelChoices.contains(sonnet))
        await setup.model.chooseModel(sonnet)

        #expect(await host.agentControlSwitches.map(\.value) == [sonnet.name])
        #expect(setup.model.controls.modelID == "claude-sonnet-5-5")
        #expect(setup.model.controlSwitchFailure == nil)
    }

    struct FailureRow: Sendable, CustomTestStringConvertible {
        var outcome: Result.Outcome
        var reason: Result.Reason?
        var kind: ControlSwitchFailure.Kind
        var testDescription: String { "\(outcome) \(reason.map { "\($0)" } ?? "-") → \(kind)" }
    }

    nonisolated static let failureRows: [FailureRow] = [
        FailureRow(outcome: .busy, reason: .working, kind: .working),
        FailureRow(outcome: .busy, reason: .waitingForAnswer, kind: .waitingForAnswer),
        FailureRow(outcome: .unsupported, reason: .agentUnsupported, kind: .agentUnsupported),
        FailureRow(outcome: .unsupported, reason: .valueNotOffered, kind: .valueNotOffered),
        FailureRow(outcome: .notApplied, reason: .screenUnreadable, kind: .screenUnreadable),
        FailureRow(outcome: .notApplied, reason: .panelNotFound, kind: .panelNotFound),
        FailureRow(outcome: .notApplied, reason: .notReached, kind: .notReached),
        FailureRow(outcome: .notApplied, reason: .modeNotInCycle, kind: .modeNotInCycle),
        FailureRow(outcome: .notApplied, reason: nil, kind: .notApplied),
        FailureRow(outcome: .busy, reason: nil, kind: .working),
        FailureRow(outcome: .unsupported, reason: nil, kind: .valueNotOffered),
    ]

    @Test("主機回報沒切成:每個 outcome / reason 都對到一種失敗,畫面顯示白話原因", arguments: failureRows)
    func hostOutcomeBecomesFailure(_ row: FailureRow) async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(
            .result(.result(.permissionMode, requested: "plan", row.outcome, reason: row.reason, controls: .claude(mode: "normal"))))

        await setup.model.setPermissionMode(.plan)

        let failure = try #require(setup.model.controlSwitchFailure)
        #expect(failure.kind == row.kind && failure.control == .permissionMode)
        #expect(!failure.text.isEmpty)
        #expect(setup.model.permissionMode == .normal)
        #expect(setup.haptics.played.contains(.error))
        #expect(await ConversationAnswerTests.keyRequests(setup).isEmpty)
    }

    @Test("失敗時主機內嵌的 controls 仍生效(主機看到的才是實際狀態)")
    func failureStillAppliesHostControls() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(
            .result(.result(.permissionMode, requested: "plan", .notApplied, reason: .notReached, controls: .claude(mode: "acceptEdits"))))

        await setup.model.setPermissionMode(.plan)

        #expect(setup.model.permissionMode == .acceptEdits)
        #expect(setup.model.controlSwitchFailure?.kind == .notReached)
    }

    @Test("再試一次:對同一個目標重送,成功後清掉失敗")
    func retryResends() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(
            .result(.result(.permissionMode, requested: "plan", .busy, reason: .working, controls: .claude(mode: "normal"))))
        await setup.model.setPermissionMode(.plan)
        #expect(setup.model.controlSwitchFailure?.canRetry == true)

        await host.setAgentControlsSwitch(.result(.result(.permissionMode, requested: "plan", .switched, controls: .claude(mode: "plan"))))
        await setup.model.retryControlSwitch()

        #expect(await host.agentControlSwitches.map(\.value) == ["plan", "plan"])
        #expect(setup.model.controlSwitchFailure == nil)
        #expect(setup.model.permissionMode == .plan)
    }

    @Test("模型切換主機回 agent_unsupported:鎖住模型切換並說明,之後不再送")
    func modelAgentUnsupportedLocks() async throws {
        let (setup, host) = try await Self.opened(reported: .claude(model: "claude-opus-5-5"))
        let sonnet = try #require(ModelCatalog.builtIn.entry(id: "claude-sonnet-5-5"))
        await host.setAgentControlsSwitch(
            .result(.result(.model, requested: sonnet.name, .unsupported, reason: .agentUnsupported, controls: .claude(model: "claude-opus-5-5"))))

        await setup.model.chooseModel(sonnet)
        #expect(setup.model.controlSwitchFailure?.kind == .agentUnsupported)
        #expect(setup.model.modelSwitchUnsupported)
        #expect(setup.model.modelChoiceLock == .agentLacksFeature)

        await setup.model.chooseModel(sonnet)
        #expect(await host.agentControlSwitches.count == 1)
    }

    @Test("主機沒宣告 agent_controls_switch:停用切換、原因是需要更新主機服務,不送任何請求也不退回按鍵")
    func notAdvertisedDisablesSwitching() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(.updateRequired)
        await setup.model.refreshControls()

        #expect(setup.model.controlSwitchNeedsHostUpdate)
        #expect(!setup.model.canSwitchPermissionMode)
        #expect(setup.model.permissionModeLock == .hostServiceOutdated)

        await setup.model.setPermissionMode(.plan)

        #expect(await host.agentControlSwitches.isEmpty)
        #expect(await ConversationAnswerTests.keyRequests(setup).isEmpty)
        #expect(await ConversationAnswerTests.paneReads(setup) == 0)
    }

    @Test("Agent 在等使用者:切換停用、不送請求(原因是等你回覆)")
    func waitingForYouLocksBeforeSending() async throws {
        let (setup, host) = try await Self.opened()
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationAnswerTests.snapshot(status: "blocked"))
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: PaneScreens.read("claude-bash"))
        await setup.model.poll()

        #expect(setup.model.permissionModeLock == .waitingForYou)
        await setup.model.setPermissionMode(.plan)
        #expect(await host.agentControlSwitches.isEmpty)
    }

    @Test("對話已換成別的(paneChanged):說明、可再試")
    func paneChanged() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(.failure(.paneChanged))

        await setup.model.setPermissionMode(.plan)

        #expect(setup.model.controlSwitchFailure?.kind == .paneChanged)
        #expect(setup.model.controlSwitchFailure?.canRetry == true)
    }

    @Test("唯讀裝置被主機拒絕:說明唯讀、不提供再試")
    func readOnlyDevice() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(.failure(.readOnlyDevice))

        await setup.model.setPermissionMode(.plan)

        #expect(setup.model.controlSwitchFailure?.kind == .readOnlyDevice)
        #expect(setup.model.controlSwitchFailure?.canRetry == false)
    }

    @Test("連線失敗:requestFailed,可再試")
    func requestFailed() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(.failure(.unsupported("agent.controls.switch")))

        await setup.model.setPermissionMode(.plan)

        #expect(setup.model.controlSwitchFailure?.kind == .requestFailed)
    }

    @Test("每一種失敗都有一句白話說明,而且彼此不同(使用者看得出差別)")
    func everyFailureHasDistinctPlainText() {
        let kinds: [ControlSwitchFailure.Kind] = [
            .working, .waitingForAnswer, .agentUnsupported, .valueNotOffered, .screenUnreadable, .panelNotFound, .notReached,
            .modeNotInCycle, .notApplied, .paneChanged, .readOnlyDevice, .hostServiceOutdated, .requestFailed,
        ]
        let texts = kinds.map { ControlSwitchFailure(control: .permissionMode, target: "plan", kind: $0).text }
        #expect(texts.allSatisfy { !$0.isEmpty })
        #expect(Set(texts).count == kinds.count)
    }
}
