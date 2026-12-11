import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Synchronization
import Testing

/// Agent 整合的同意與安裝狀態機(#828):每台主機同意一次、同意前不寫主機、「之後再說」被記住、唯讀只顯示說明、失敗有原因與手動指令。
@MainActor
@Suite("Agent 整合:同意與安裝", .timeLimit(.minutes(1)))
struct AgentIntegrationModelTests {
    private static func entries(_ pairs: [(AgentID, AgentIntegrationEntry.State)]) -> [AgentIntegrationEntry] {
        pairs.map { AgentIntegrationEntry(agent: $0.0, state: $0.1) }
    }

    private static func model(
        provider: ScriptedIntegration = ScriptedIntegration(),
        consent: InMemoryAgentIntegrationConsent = InMemoryAgentIntegrationConsent(),
        readOnly: Bool = false
    ) -> AgentIntegrationModel {
        AgentIntegrationModel(provider: provider, consent: consent, hostKey: "host-a", isReadOnly: { readOnly })
    }

    @Test("查狀態:沒裝與太舊的 Agent 需要安裝,已是最新與不支援的不用")
    func refreshFindsAgentsNeedingInstall() async {
        let provider = ScriptedIntegration(
            status: Self.entries([(.claude, .notInstalled), (.codex, .current), (.agy, .outdated), (.grok, .unsupported)]))
        let model = Self.model(provider: provider)

        await model.refresh()

        #expect(model.needsInstall(.claude))
        #expect(model.needsInstall(.agy))
        #expect(!model.needsInstall(.codex))
        #expect(!model.needsInstall(.grok))
        #expect(!model.needsInstall(.gemini))
    }

    @Test("讀狀態失敗要看得見(#949):留下原因、hasLoaded 仍為 false;重試成功就清掉")
    func refreshFailureIsRecordedAndRetryClearsIt() async {
        let cases: [(any Error, AgentIntegrationModel.ReadFailure)] = [
            (HostServiceError.hostServiceUpdateRequired(.agentIntegration, installedVersion: nil), .hostServiceOutdated),
            (HostServiceError.readOnlyDevice, .readOnly),
            (HostServiceError.connectionLost, .unreachable),
        ]
        for (error, expected) in cases {
            let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled)]))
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

    @Test("同意前不寫主機:要求安裝只進入等同意,沒有送出安裝")
    func installWaitsForConsent() async {
        let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled)]))
        let model = Self.model(provider: provider)
        await model.refresh()

        await model.requestInstall(.claude)

        #expect(model.pendingConsent == .claude)
        #expect(provider.installed.isEmpty)
    }

    @Test("同意後安裝,同一台主機再裝別的 Agent 不再問")
    func consentIsPerHostOnce() async {
        let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled), (.codex, .notInstalled)]))
        let consent = InMemoryAgentIntegrationConsent()
        let model = Self.model(provider: provider, consent: consent)
        await model.refresh()
        await model.requestInstall(.claude)

        await model.confirmConsent()
        await model.requestInstall(.codex)

        #expect(provider.installed == [.claude, .codex])
        #expect(model.pendingConsent == nil)
        #expect(consent.hasConsent(hostKey: "host-a"))
        #expect(!consent.hasConsent(hostKey: "host-b"))
        #expect(model.status(for: .claude) == .installed(restartRequired: true))
    }

    @Test("acceptConsent 同步取走確認狀態(#1002):回傳前 pendingConsent 已清、同意已記,安裝在回傳的 Task 裡")
    func acceptConsentTakesStateSynchronously() async {
        let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled)]))
        let consent = InMemoryAgentIntegrationConsent()
        let model = Self.model(provider: provider, consent: consent)
        await model.refresh()
        await model.requestInstall(.claude)

        let task = model.acceptConsent()

        #expect(model.pendingConsent == nil)
        #expect(consent.hasConsent(hostKey: "host-a"))
        await task?.value
        #expect(provider.installed == [.claude])
        #expect(model.acceptConsent() == nil, "沒有待確認的就什麼都不做")
    }

    @Test("安裝成功後該 Agent 不再需要安裝")
    func installedAgentNoLongerNeedsInstall() async {
        let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled)]))
        let model = Self.model(provider: provider, consent: InMemoryAgentIntegrationConsent(consented: ["host-a"]))
        await model.refresh()

        await model.requestInstall(.claude)

        #expect(!model.needsInstall(.claude))
    }

    @Test("「之後再說」被記住:不再主動詢問,但設定列仍看得到需要安裝")
    func laterIsRemembered() async {
        let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled)]))
        let consent = InMemoryAgentIntegrationConsent()
        let model = Self.model(provider: provider, consent: consent)
        await model.refresh()
        #expect(model.shouldAskProactively)

        model.deferForLater()

        #expect(!model.shouldAskProactively)
        #expect(model.needsInstall(.claude))
        #expect(consent.isDeferred(hostKey: "host-a"))
        #expect(provider.installed.isEmpty)
    }

    @Test("已同意過的主機不再主動詢問")
    func consentedHostDoesNotAskProactively() async {
        let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled)]))
        let model = Self.model(provider: provider, consent: InMemoryAgentIntegrationConsent(consented: ["host-a"]))
        await model.refresh()

        #expect(!model.shouldAskProactively)
    }

    @Test("唯讀裝置:不能安裝,也不進入同意")
    func readOnlyCannotInstall() async {
        let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled)]))
        let model = Self.model(provider: provider, readOnly: true)
        await model.refresh()

        await model.requestInstall(.claude)

        #expect(!model.canInstall)
        #expect(model.pendingConsent == nil)
        #expect(provider.installed.isEmpty)
        #expect(!model.shouldAskProactively)
    }

    @Test("失敗:留下原因與可拷貝的手動指令,再試一次可成功")
    func failureKeepsReasonAndAllowsRetry() async {
        let provider = ScriptedIntegration(status: Self.entries([(.claude, .notInstalled)]), installFailures: [.agentNotFound])
        let model = Self.model(provider: provider, consent: InMemoryAgentIntegrationConsent(consented: ["host-a"]))
        await model.refresh()

        await model.requestInstall(.claude)

        guard case .failed(let failure) = model.status(for: .claude) else {
            Issue.record("應該是失敗")
            return
        }
        #expect(failure.reason == .agentNotFound)
        #expect(failure.manualCommand == "herdr integration install claude")
        #expect(model.needsInstall(.claude))

        await model.requestInstall(.claude)

        #expect(model.status(for: .claude) == .installed(restartRequired: true))
    }

    @Test("同意畫面照主機端實測列出會改的檔案")
    func consentListsHostFiles() {
        let claude = AgentIntegrationCatalog.touchedFiles(for: .claude).map(\.path)
        #expect(claude == ["~/.claude/hooks/herdr-agent-state.sh", "~/.claude/settings.json"])
        #expect(AgentIntegrationCatalog.touchedFiles(for: .claude).map(\.isNew) == [true, false])
        #expect(AgentIntegrationCatalog.touchedFiles(for: .codex).map(\.path).contains("~/.codex/config.toml"))
        #expect(AgentIntegrationCatalog.touchedFiles(for: .agy).map(\.path).contains("~/.gemini/config/hooks.json"))
    }
}

/// 可編排回應的整合主機端。
final class ScriptedIntegration: AgentIntegrationProviding, @unchecked Sendable {
    private let state = Mutex<(status: [AgentIntegrationEntry], failures: [AgentIntegrationError], installed: [AgentID])>(([], [], []))

    init(status: [AgentIntegrationEntry] = [], installFailures: [AgentIntegrationError] = []) {
        state.withLock { $0 = (status, installFailures, []) }
    }

    var installed: [AgentID] { state.withLock { $0.installed } }

    private let statusFails = Mutex(false)

    /// 之後讀狀態都失敗(主機服務太舊、連不上)。
    func failStatus() { statusFails.withLock { $0 = true } }
    func recoverStatus() { statusFails.withLock { $0 = false } }
    /// 之後讀狀態丟這個錯。
    func failStatus(with error: any Error) {
        statusError.withLock { $0 = error }
        failStatus()
    }
    private let statusError = Mutex<(any Error)?>(nil)

    func status() async throws -> [AgentIntegrationEntry] {
        if statusFails.withLock({ $0 }) {
            throw statusError.withLock { $0 } ?? HostServiceError.hostServiceUpdateRequired(.agentIntegration, installedVersion: nil)
        }
        return state.withLock { $0.status }
    }

    func install(_ agent: AgentID) async throws -> AgentIntegrationInstallOutcome {
        try state.withLock { state in
            if !state.failures.isEmpty { throw state.failures.removeFirst() }
            state.installed.append(agent)
            state.status = state.status.map { $0.agent == agent ? AgentIntegrationEntry(agent: agent, state: .current, installedByPurrdr: true) : $0 }
            return AgentIntegrationInstallOutcome(
                entry: AgentIntegrationEntry(agent: agent, state: .current, installedByPurrdr: true), restartRequired: true)
        }
    }

    func restore(_ agent: AgentID) async throws -> Bool { true }
}
