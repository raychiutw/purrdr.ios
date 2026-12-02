import Foundation
import PurrdrCore
import Testing

/// 既有使用者更新後,每台舊主機只自動問一次,可自行再開(#779)。
@MainActor
@Suite("舊主機更新詢問")
struct HostServiceUpgradePromptsTests {
    let hostA = UUID()
    let hostB = UUID()

    @Test("還沒問過、主機服務太舊:自動詢問")
    func asksOldHostOnce() {
        let prompts = HostServiceUpgradePrompts(store: InMemoryHostServiceUpgradePromptStore())

        #expect(prompts.shouldAutoPrompt(host: hostA, needsUpgrade: true))
    }

    @Test("問過一次(不論按了什麼)就不再自動詢問")
    func doesNotAskAgainAfterPrompted() {
        let prompts = HostServiceUpgradePrompts(store: InMemoryHostServiceUpgradePromptStore())

        prompts.markPrompted(hostA)

        #expect(!prompts.shouldAutoPrompt(host: hostA, needsUpgrade: true))
    }

    @Test("每台主機各問一次:問過 A 不影響 B")
    func promptsAreTrackedPerHost() {
        let prompts = HostServiceUpgradePrompts(store: InMemoryHostServiceUpgradePromptStore())

        prompts.markPrompted(hostA)

        #expect(prompts.shouldAutoPrompt(host: hostB, needsUpgrade: true))
    }

    @Test("主機服務夠新不問")
    func upToDateHostIsNotAsked() {
        let prompts = HostServiceUpgradePrompts(store: InMemoryHostServiceUpgradePromptStore())

        #expect(!prompts.shouldAutoPrompt(host: hostA, needsUpgrade: false))
    }

    @Test("問過的紀錄存在 store:重建後仍不再問")
    func promptedStateSurvivesRecreation() {
        let store = InMemoryHostServiceUpgradePromptStore()
        HostServiceUpgradePrompts(store: store).markPrompted(hostA)

        let recreated = HostServiceUpgradePrompts(store: store)

        #expect(!recreated.shouldAutoPrompt(host: hostA, needsUpgrade: true))
        #expect(recreated.shouldAutoPrompt(host: hostB, needsUpgrade: true))
    }

    @Test("刪除主機後忘記紀錄:同一個 id 之後可再問")
    func forgettingAHostResetsIt() {
        let prompts = HostServiceUpgradePrompts(store: InMemoryHostServiceUpgradePromptStore())
        prompts.markPrompted(hostA)

        prompts.forget(hostA)

        #expect(prompts.shouldAutoPrompt(host: hostA, needsUpgrade: true))
    }

    @Test("UserDefaults 存放:換一個實例仍讀得到")
    func userDefaultsStorePersists() throws {
        let suite = "purrdr.upgrade.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        UserDefaultsHostServiceUpgradePromptStore(defaults: defaults).setPromptedHosts([hostA])

        let reread = UserDefaultsHostServiceUpgradePromptStore(defaults: defaults).promptedHosts()

        #expect(reread == [hostA])
    }
}

/// 更新前告知有 Agent 在工作(#779)。
@Suite("更新前的 Agent 告知")
struct HostServiceUpgradeNoticeTests {
    private func agent(_ pane: String, _ status: AgentStatus) -> Agent {
        Agent(paneID: pane, workspaceID: "w1", kind: "claude", status: status)
    }

    @Test("只算工作中的 Agent")
    func countsOnlyWorkingAgents() {
        let agents = [agent("w1:a", .working), agent("w1:b", .idle), agent("w1:c", .working), agent("w1:d", .done), agent("w1:e", .blocked)]

        #expect(HostServiceUpgradeNotice.workingAgentCount(in: agents) == 2)
    }

    @Test("沒有 Agent 在工作是 0")
    func noneWorking() {
        #expect(HostServiceUpgradeNotice.workingAgentCount(in: [agent("w1:a", .idle)]) == 0)
        #expect(HostServiceUpgradeNotice.workingAgentCount(in: []) == 0)
    }
}
