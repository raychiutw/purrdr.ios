import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// HTTPS 主機服務回的方案用量錯誤(核心的 `PlanUsageError`)要和 SSH 的錯誤顯示同樣的說明，
/// 不能落進「連不上這台主機」:主機服務明明連得上，只是 Codex 沒裝、沒登入或 Claude 設定有問題。
@MainActor
@Suite("主機服務的方案用量錯誤")
struct HostServicePlanUsageErrorTests {
    @Test("Codex 的錯誤對應到各自的說明", arguments: [
        (PlanUsageError.codexNotFound, PlanUsageFailure.codexNotFound),
        (PlanUsageError.codexNotSignedIn, PlanUsageFailure.codexNotSignedIn),
        (PlanUsageError.codexFailed("app-server exited"), PlanUsageFailure.codexRequestFailed("app-server exited")),
    ])
    func codexErrors(error: PlanUsageError, expected: PlanUsageFailure) {
        #expect(PlanUsageFailure(error, agent: .codex) == expected)
    }

    @Test("主機 tab 的用量區：主機上沒有 Codex 時顯示找不到 Codex,不是連不上主機")
    func usageSectionShowsCodexNotFound() async {
        let source = PlanUsageSource(cost: .free) { throw PlanUsageError.codexNotFound }
        let model = UsageSectionModel(
            hostName: "Ray PC", agents: [.codex], display: UsageDisplaySetting(), now: Date.init,
            sleep: { _ in try await suspendUntilCancelled() }
        ) { $0 == .codex ? source : nil }

        model.appeared()
        await model.untilIdle()
        model.disappeared()

        #expect(model.entries.first?.state == .failed(.codexNotFound))
    }

    @Test("安裝 Claude 用量擷取的錯誤對應到各自的說明", arguments: [
        (PlanUsageError.claudeNotFound, "Claude Code isn’t set up on this host. Set it up there first."),
        (PlanUsageError.claudeSettingsNotJSON,
         "Claude Code’s settings on this host are damaged, so Purrdr left them unchanged. Fix them there and try again."),
    ])
    func claudeInstallErrors(error: PlanUsageError, expected: String) {
        #expect(PlanUsageModel.describe(error, agent: .claude).text == expected)
    }

    @Test("主機服務無法安全修改設定檔時，說明與 SSH 的不安全修改相同")
    func hostWriteFailed() {
        #expect(PlanUsageModel.describe(PlanUsageError.hostWriteFailed("journal is damaged"), agent: .claude).text
            == AgentID.claude.planUsageCopy.unsafeToChangeMessage())
    }

    @Test("設定檔太大:Claude 與 Antigravity 都說「太大,不會修改」,不是「不安全」", arguments: [
        (AgentID.claude, "Claude Code’s settings on this host are too large, so Purrdr won’t change them."),
        (AgentID.agy, "Antigravity’s settings on this host are too large, so Purrdr won’t change them."),
    ])
    func settingsTooLarge(agent: AgentID, expected: String) {
        #expect(PlanUsageModel.describe(HostFilesError.contentTooLarge, agent: agent).text == expected)
        #expect(PlanUsageModel.describe(HostFilesError.contentTooLarge, agent: agent).text != agent.planUsageCopy.unsafeToChangeMessage())
    }

    @Test("Antigravity 主機回 unsupported:說明不寫死 Windows,照主機回報顯示")
    func antigravityUnsupportedDoesNotMentionPlatform() {
        let text = PlanUsageModel.describe(PlanUsageError.antigravityUnsupported, agent: .agy).text
        #expect(text == "This host can’t show Antigravity plan usage.")
        #expect(!text.contains("Windows"))
    }
}
