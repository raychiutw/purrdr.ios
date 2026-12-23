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

    private static func opened(reported: ReportedAgentControls = .claude()) async throws -> (setup: ConversationSetup.Setup, host: RoutingHost) {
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
        #expect(await ConversationSetup.paneReads(setup) == 0)
        #expect(await ConversationSetup.keyRequests(setup).isEmpty)
        #expect(setup.haptics.played.contains(.selection))
    }

    @Test("effort 切換成功:以結果內嵌的 controls 更新目前層級")
    func effortSwitched() async throws {
        let (setup, host) = try await Self.opened()
        await host.setAgentControlsSwitch(.result(.result(.effort, requested: "high", .switched, controls: .claude(effort: "high"))))

        await setup.model.chooseEffort(named: "high")

        #expect(await host.agentControlSwitches.map(\.control) == [.effort])
        #expect(setup.model.currentEffortChoice == "high")
        #expect(await ConversationSetup.keyRequests(setup).isEmpty)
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
        #expect(await ConversationSetup.keyRequests(setup).isEmpty)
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
        #expect(await ConversationSetup.keyRequests(setup).isEmpty)
        #expect(await ConversationSetup.paneReads(setup) == 0)
    }

    private static func working(advertised: Bool?) async throws -> (setup: ConversationSetup.Setup, host: RoutingHost) {
        let (setup, host) = try await Self.opened(reported: .claude(model: "claude-opus-5-5"))
        await host.agentControlsStub.setAdvertisesSwitchWorking(advertised)
        await setup.model.refreshControls()
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationSetup.snapshot(status: "working"))
        await setup.host.screenStateStub.set(.claude())
        await setup.model.poll()
        return (setup, host)
    }

    @Test("主機宣告工作中可切:Agent 工作中也能換模型,請求送到主機")
    func switchesModelWhileWorking() async throws {
        let (setup, host) = try await Self.working(advertised: true)
        await host.setAgentControlsSwitch(.result(.result(.model, requested: "Sonnet 5.5", .switched, controls: .claude(model: "claude-sonnet-5-5"))))

        #expect(setup.model.modelChoiceLock == nil)
        await setup.model.chooseModel(try #require(ModelCatalog.builtIn.entry(id: "claude-sonnet-5-5")))

        #expect(await host.agentControlSwitches.map(\.control) == [.model])
    }

    @Test("主機沒宣告(或還不知道):工作中維持停用,一個請求都不送", arguments: [false, nil] as [Bool?])
    func keepsLockedWhileWorking(advertised: Bool?) async throws {
        let (setup, host) = try await Self.working(advertised: advertised)

        #expect(setup.model.modelChoiceLock == .working)
        await setup.model.chooseModel(try #require(ModelCatalog.builtIn.entry(id: "claude-sonnet-5-5")))

        #expect(await host.agentControlSwitches.isEmpty)
    }

    @Test("電腦輸入框有草稿(input_not_empty):有白話說明,可以再試一次")
    func inputNotEmptyIsRetryable() async throws {
        let (setup, host) = try await Self.opened(reported: .claude())
        await host.setAgentControlsSwitch(.result(.result(.effort, requested: "high", .notApplied, reason: .inputNotEmpty, controls: .claude())))

        await setup.model.chooseEffort(named: "high")

        #expect(setup.model.controlSwitchFailure?.kind == .inputNotEmpty)
        #expect(setup.model.controlSwitchFailure?.canRetry == true)
        await setup.model.retryControlSwitch()
        #expect(await host.agentControlSwitches.count == 2)
    }

    @Test("只能存成預設值(confirm_not_session_only):什麼都沒改,再試也一樣,所以不給再試一次")
    func confirmNotSessionOnlyIsNotRetryable() async throws {
        let (setup, host) = try await Self.opened(reported: .claude())
        await host.setAgentControlsSwitch(.result(.result(.effort, requested: "max", .notApplied, reason: .confirmNotSessionOnly, controls: .claude())))

        await setup.model.chooseEffort(named: "max")

        #expect(setup.model.controlSwitchFailure?.kind == .confirmNotSessionOnly)
        #expect(setup.model.controlSwitchFailure?.canRetry == false)
    }

    @Test("Agent 在等使用者:切換停用、不送請求(原因是等你回覆)")
    func waitingForYouLocksBeforeSending() async throws {
        let (setup, host) = try await Self.opened()
        await setup.host.bridge.expect(HerdrCommand.bridge(), reply: ConversationSetup.snapshot(status: "blocked"))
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
            .modeNotInCycle, .notApplied, .paneChanged, .readOnlyDevice, .hostServiceOutdated, .requestFailed, .inputNotEmpty, .confirmNotSessionOnly,
        ]
        let texts = kinds.map { ControlSwitchFailure(control: .permissionMode, target: "plan", kind: $0).text }
        #expect(texts.allSatisfy { !$0.isEmpty })
        #expect(Set(texts).count == kinds.count)
    }

    // MARK: - 切換之後較舊的重讀不蓋回(依請求順序,不用計時器)

    private static func openedOnFake() async -> (FakeHostConnection, ConversationModel) {
        let (connection, model) = await ConversationSendExpectationTests.opened()
        await model.poll()
        await connection.stub(.agentControls, ReportedAgentControls.claude(mode: "normal"))
        await model.refreshControls()
        return (connection, model)
    }

    @Test("切換成功後,切換之前發出、之後才回來的較舊重讀不會蓋回舊值;下一份讀取才算數")
    func olderReadDoesNotOverwriteSwitchedControls() async throws {
        let (connection, model) = await Self.openedOnFake()
        // 一份重讀在途(還沒回)。
        await connection.stub(.agentControls, ReportedAgentControls.claude(mode: "normal"))
        await connection.hold(FakeHostConnection.Operation.agentControls.rawValue)
        let staleRead = Task { await model.refreshControls() }
        while await connection.heldCount < 1 { await Task.yield() }
        // 途中切換成功。
        await connection.setAgentControlsSwitch(.result(.result(.permissionMode, requested: "plan", .switched, controls: .claude(mode: "plan"))))
        await model.setPermissionMode(.plan)
        #expect(model.permissionMode == .plan)

        await connection.releaseHeld()
        await staleRead.value

        #expect(model.permissionMode == .plan, "較舊的讀取不能把切換後的值蓋回去")

        // 主機下一份(切換之後發出的)讀取照常套用。
        await connection.stub(.agentControls, ReportedAgentControls.claude(mode: "acceptEdits"))
        await model.refreshControls()
        #expect(model.permissionMode == .acceptEdits)
    }

    @Test("沒有切換:在途的讀取照常套用(順序判斷只擋切換之前發出的讀取)")
    func readWithoutSwitchStillApplies() async throws {
        let (connection, model) = await Self.openedOnFake()
        await connection.stub(.agentControls, ReportedAgentControls.claude(mode: "plan"))
        await connection.hold(FakeHostConnection.Operation.agentControls.rawValue)
        let read = Task { await model.refreshControls() }
        while await connection.heldCount < 1 { await Task.yield() }
        await connection.releaseHeld()
        await read.value

        #expect(model.permissionMode == .plan)
    }

    // MARK: - 能力判斷:三態

    @Test("還不知道主機有沒有宣告(nil):不顯示需要更新主機服務,也不擋切換")
    func unknownAdvertisementDoesNotPromptUpdate() async throws {
        let (connection, model) = await Self.openedOnFake()
        await connection.setAdvertisedFeatures(nil)
        await connection.stub(.agentControls, ReportedAgentControls.claude())
        await model.refreshControls()

        #expect(!model.controlSwitchNeedsHostUpdate)
        #expect(model.permissionModeLock == nil)
    }

    @Test("主機明確沒宣告(false)才提示更新;之後宣告了就恢復")
    func explicitlyNotAdvertisedPromptsUpdate() async throws {
        let (connection, model) = await Self.openedOnFake()
        await connection.setAdvertisedFeatures([.agentControls])
        await connection.stub(.agentControls, ReportedAgentControls.claude())
        await model.refreshControls()
        #expect(model.controlSwitchNeedsHostUpdate)
        #expect(model.permissionModeLock == .hostServiceOutdated)

        await connection.setAdvertisedFeatures([.agentControls, .agentControlsSwitch])
        await connection.stub(.agentControls, ReportedAgentControls.claude())
        await model.refreshControls()
        #expect(!model.controlSwitchNeedsHostUpdate)
    }
}
