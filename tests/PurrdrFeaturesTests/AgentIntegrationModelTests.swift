import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Synchronization
import Testing

/// Agent 設定狀態機(#828、#1487):沒有同意畫面;狀態讀主機的啟用狀態,「再試一次」= 再送一次啟用,鎖住重試沒用,唯讀只看。
@MainActor
@Suite("Agent 設定:啟用與再試一次")
struct AgentIntegrationModelTests {
    private static func model(provider: ScriptedIntegration = ScriptedIntegration(), readOnly: Bool = false) -> AgentIntegrationModel {
        AgentIntegrationModel.scripted(provider, readOnly: readOnly)
    }

    @Test("查狀態:沒啟用與沒裝好的 Agent 需要處理,已是最新的不用")
    func refreshFindsAgentsNeedingInstall() async {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude), .ready(.codex), .itemMissing(.agy)])
        let model = Self.model(provider: provider)

        await model.refresh()

        #expect(model.needsInstall(.claude))
        #expect(model.needsInstall(.agy))
        #expect(!model.needsInstall(.codex))
    }

    @Test("讀狀態失敗要看得見(#949):留下原因、hasLoaded 仍為 false;重試成功就清掉")
    func refreshFailureIsRecordedAndRetryClearsIt() async {
        let cases: [(any Error, AgentIntegrationModel.ReadFailure)] = [
            (HostServiceError.hostServiceUpdateRequired(.agentActivation, installedVersion: nil), .hostServiceOutdated),
            (HostServiceError.readOnlyDevice, .readOnly),
            (HostServiceError.connectionLost, .unreachable),
        ]
        for (error, expected) in cases {
            let provider = ScriptedIntegration(status: [.notEnabled(.claude)])
            provider.failStatus(with: error)
            let model = Self.model(provider: provider)

            await model.refresh()

            #expect(model.readFailure == expected)
            #expect(!model.hasLoaded)
            #expect(model.status(for: .claude) == .unknown)

            provider.recoverStatus()
            await model.refresh()

            #expect(model.readFailure == nil)
            #expect(model.hasLoaded)
            #expect(model.status(for: .claude) == .needsInstall)
        }
    }

    @Test("主機沒宣告啟用能力:不送,說明要更新主機服務")
    func outdatedHostDoesNotAsk() async {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)])
        let model = AgentIntegrationModel(activation: provider, advertises: { false })

        await model.refresh()

        #expect(model.readFailure == .hostServiceOutdated)
        #expect(provider.calls.isEmpty)
    }

    @Test("沒有同意畫面:啟用直接送出,成功後提示重開 Agent")
    func enableSendsWithoutConsent() async {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)])
        let model = Self.model(provider: provider)
        await model.refresh()

        await model.enable(.claude)

        #expect(provider.installed == [.claude])
        #expect(model.status(for: .claude) == .installed(restartRequired: true))
        #expect(!model.needsInstall(.claude))
    }

    @Test("自動啟用:每個 Agent 只自動送一次;之後靠「再試一次」")
    func autoEnableOnlyOnce() async {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)], installFailures: [ScriptedIntegration.agentNotFoundCode])
        let model = Self.model(provider: provider)
        await model.refresh()

        await model.enableIfNeeded(.claude)
        await model.enableIfNeeded(.claude)

        #expect(provider.installed.isEmpty, "第一次失敗了;第二次不再自動送")
        #expect(provider.enableCalls == 1)
    }

    @Test("唯讀裝置:不送")
    func readOnlyCannotEnable() async {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)])
        let model = Self.model(provider: provider, readOnly: true)
        await model.refresh()

        await model.enable(.claude)
        await model.enableIfNeeded(.claude)

        #expect(!model.canInstall)
        #expect(provider.enableCalls == 0)
    }

    @Test("失敗:留下原因與可拷貝的手動指令,再試一次可成功")
    func failureKeepsReasonAndAllowsRetry() async {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)], installFailures: [ScriptedIntegration.agentNotFoundCode])
        let model = Self.model(provider: provider)
        await model.refresh()

        await model.enable(.claude)

        guard case .failed(let failure) = model.status(for: .claude) else {
            Issue.record("應該是失敗")
            return
        }
        #expect(failure.reason == .agentNotFound)
        #expect(failure.canRetry)
        #expect(failure.manualCommand == "herdr integration install claude")
        #expect(model.needsInstall(.claude))

        await model.enable(.claude)

        #expect(model.status(for: .claude) == .installed(restartRequired: true))
    }

    @Test("送出啟用失敗後重讀狀態:本機的失敗不被主機回報蓋成「需要安裝」,直到使用者再試")
    func failedEnableSurvivesRefresh() async {
        let provider = ScriptedIntegration(status: [.notEnabled(.claude)])
        let model = Self.model(provider: provider)
        await model.refresh()
        provider.failEnable(with: HostServiceError.unreachable)

        await model.enableIfNeeded(.claude)
        guard case .failed = model.status(for: .claude) else {
            Issue.record("應該是失敗")
            return
        }

        await model.refresh()

        guard case .failed = model.status(for: .claude) else {
            Issue.record("重讀不該把失敗蓋掉:\(model.status(for: .claude))")
            return
        }
        #expect(model.needsInstall(.claude))
    }

    @Test("被主機設定鎖住:說明原因、重試沒用(只看每項的 state,不看原因碼分類)")
    func lockedHasNoRetry() async {
        let locked = AgentActivation(
            agent: .claude, isEnabled: true, deviceCount: 1,
            items: [.init(kind: .claudeHook, state: .locked, reason: "claude_settings_locked")])
        let provider = ScriptedIntegration(activations: [locked])
        let model = Self.model(provider: provider)

        await model.refresh()

        guard case .failed(let failure) = model.status(for: .claude) else {
            Issue.record("應該是鎖住")
            return
        }
        #expect(failure.reason == .locked(.claudeSettingsLocked))
        #expect(!failure.canRetry)
        #expect(!model.needsInstall(.claude))
        #expect(failure.message.contains("Claude Code"))
    }

    @Test("認不得的原因碼:通用說明並記診斷")
    func unknownReasonIsReported() async {
        let reported = Mutex<Set<InterpretationKind>>([])
        let locked = AgentActivation(
            agent: .claude, isEnabled: true, deviceCount: 1, items: [.init(kind: .claudeHook, state: .locked, reason: "something_new")])
        let model = AgentIntegrationModel(
            activation: ScriptedIntegration(activations: [locked]), reportUnknown: { kinds in reported.withLock { $0.formUnion(kinds) } })

        await model.refresh()

        guard case .failed(let failure) = model.status(for: .claude) else {
            Issue.record("應該是鎖住")
            return
        }
        #expect(failure.reason == .locked(.unrecognized))
        #expect(reported.withLock { $0 } == [.agentActivation])
    }

    @Test("安裝中的項目:顯示正在設定")
    func installingItem() async {
        let busy = AgentActivation(agent: .claude, isEnabled: true, deviceCount: 1, items: [.init(kind: .agentIntegration, state: .installing)])
        let model = Self.model(provider: ScriptedIntegration(activations: [busy]))

        await model.refresh()

        #expect(model.status(for: .claude) == .installing)
    }
}

extension AgentIntegrationModel {
    /// 測試用:接上腳本化的主機啟用登記(主機服務有宣告能力)。
    static func scripted(_ provider: ScriptedIntegration, readOnly: Bool = false) -> AgentIntegrationModel {
        AgentIntegrationModel(activation: provider, advertises: { true }, isReadOnly: { readOnly })
    }
}

/// 可編排回應的主機啟用登記(`agent_activation.*`):`enable` 依序消耗 `installFailures`(原因碼),用完才成功。
final class ScriptedIntegration: AgentActivationManaging, @unchecked Sendable {
    static let agentNotFoundCode = "agent_integration_agent_not_found"
    static let permissionDeniedCode = "agent_integration_permission_denied"

    private let state = Mutex<(activations: [AgentActivation], failures: [String], installed: [AgentID], enableCalls: Int, calls: [String])>(([], [], [], 0, []))

    init(status: [AgentActivation] = [], installFailures: [String] = []) {
        state.withLock { $0 = (status, installFailures, [], 0, []) }
    }

    init(activations: [AgentActivation]) {
        state.withLock { $0 = (activations, [], [], 0, []) }
    }

    var installed: [AgentID] { state.withLock { $0.installed } }
    var enableCalls: Int { state.withLock { $0.enableCalls } }
    var calls: [String] { state.withLock { $0.calls } }

    private let statusFails = Mutex(false)
    private let statusError = Mutex<(any Error)?>(nil)
    private let enableError = Mutex<(any Error)?>(nil)

    /// 之後送啟用都丟這個錯(連線在送出途中斷了)。
    func failEnable(with error: any Error) { enableError.withLock { $0 = error } }

    /// 之後讀狀態都失敗(主機服務太舊、連不上)。
    func failStatus() { statusFails.withLock { $0 = true } }
    func recoverStatus() { statusFails.withLock { $0 = false } }
    /// 之後讀狀態丟這個錯。
    func failStatus(with error: any Error) {
        statusError.withLock { $0 = error }
        failStatus()
    }

    func agentActivations() async throws -> [AgentActivation] {
        state.withLock { $0.calls.append("status") }
        if statusFails.withLock({ $0 }) {
            throw statusError.withLock { $0 } ?? HostServiceError.hostServiceUpdateRequired(.agentActivation, installedVersion: nil)
        }
        return state.withLock { $0.activations }
    }

    func enableAgent(_ agent: AgentID) async throws -> [AgentActivation] {
        if let error = enableError.withLock({ $0 }) { throw error }
        return state.withLock { state in
            state.calls.append("enable")
            state.enableCalls += 1
            if !state.failures.isEmpty {
                let code = state.failures.removeFirst()
                state.activations = state.activations.map {
                    $0.agent == agent
                        ? AgentActivation(agent: agent, isEnabled: true, deviceCount: 1, items: [.init(kind: .agentIntegration, state: .failed, reason: code)])
                        : $0
                }
            } else {
                state.installed.append(agent)
                state.activations = state.activations.map {
                    $0.agent == agent
                        ? AgentActivation(agent: agent, isEnabled: true, deviceCount: 1, items: [.init(kind: .agentIntegration, state: .installed)], restartRequired: true)
                        : $0
                }
            }
            return state.activations
        }
    }

    func disableAgent(_ agent: AgentID) async throws -> [AgentActivation] { state.withLock { $0.activations } }
    func registerAgents(_ agents: [AgentID]) async throws -> [AgentActivation] { state.withLock { $0.activations } }
}

extension AgentActivation {
    /// 還沒在這支裝置啟用,整合也沒裝。
    static func notEnabled(_ agent: AgentID) -> AgentActivation {
        AgentActivation(agent: agent, isEnabled: false, deviceCount: 0, items: [.init(kind: .agentIntegration, state: .notInstalled)])
    }

    /// 已啟用但整合沒裝好。
    static func itemMissing(_ agent: AgentID) -> AgentActivation {
        AgentActivation(agent: agent, isEnabled: true, deviceCount: 1, items: [.init(kind: .agentIntegration, state: .notInstalled)])
    }

    /// 已啟用且裝好。
    static func ready(_ agent: AgentID) -> AgentActivation {
        AgentActivation(agent: agent, isEnabled: true, deviceCount: 1, items: [.init(kind: .agentIntegration, state: .installed)])
    }
}
