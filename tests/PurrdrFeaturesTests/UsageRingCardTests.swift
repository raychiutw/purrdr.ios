import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 用量圓環卡(#743):全 app 唯一的用量格式。呈現規則(週期排序、已用／剩餘、顏色門檻、VoiceOver 句子)
/// 與主機頁用量區的狀態(多 Agent 選擇、讀取中、讀不到)。
@MainActor
@Suite("用量圓環卡")
struct UsageRingCardTests {
    static let now = Date(timeIntervalSince1970: 1_738_400_000)
    static let host = HostSelection.host(UUID(uuidString: "6F1C2A4E-0B7D-4C1E-9A55-0D2C8E1F3A10")!)

    static func usage(_ periods: [PlanUsage.Period]) -> PlanUsage {
        PlanUsage(periods: periods, capturedAt: now)
    }

    static func period(_ kind: PlanUsage.Period.Kind, _ group: PlanUsage.Group = .general, used: Double) -> PlanUsage.Period {
        .init(kind: kind, group: group, usedPercentage: used, resetsAt: now.addingTimeInterval(3_600))
    }

    static func defaults(_ display: PlanUsageModel.Display) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "ring-card-\(UUID().uuidString)")!
        display.store(in: defaults)
        return defaults
    }

    /// 單一來源、固定回傳 `result` 的 model;`agents` 是這台主機啟用的 Agent。
    static func model(
        agents: Set<AgentID> = [.claude], display: PlanUsageModel.Display = .used, result: Result<PlanUsage?, any Error>
    ) -> PlanUsageModel {
        PlanUsageModel(
            hosts: [HostOption(id: host, name: "Mac")], fallback: host, store: InMemoryPlanUsageSelectionStore(), now: { now },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, defaults: defaults(display), enabledAgents: { _ in agents }
        ) { _, _ in
            PlanUsageSource(cost: .transfer) { try result.get() }
        }
    }

    @Test("週期順序固定:5 小時在前、7 天在後,來源回報的順序不影響")
    func periodsHaveFixedOrder() {
        let reversed = Self.usage([Self.period(.week, used: 61), Self.period(.fiveHour, used: 38)])
        let rows = PlanUsagePresentation.rows(for: reversed, showing: .used, now: Self.now)
        #expect(rows.map(\.period) == [.fiveHour, .week])
    }

    @Test("Antigravity 的模型群組:同一群組的週期排在一起,群組順序固定(Gemini 先)")
    func groupsHaveFixedOrder() {
        let usage = Self.usage([
            Self.period(.week, .thirdParty, used: 4), Self.period(.fiveHour, .thirdParty, used: 3),
            Self.period(.week, .gemini, used: 2), Self.period(.fiveHour, .gemini, used: 1),
        ])
        let rows = PlanUsagePresentation.rows(for: usage, showing: .used, now: Self.now, allGroups: true)
        #expect(rows.map(\.group) == [.gemini, .gemini, .thirdParty, .thirdParty])
        #expect(rows.map(\.period) == [.fiveHour, .week, .fiveHour, .week])
    }

    @Test("卡片文字依「已用／剩餘」設定:28% 已用 = 72% 剩餘;顏色門檻照已用比例")
    func cardFollowsDisplay() async {
        let usage = Self.usage([Self.period(.week, used: 28), Self.period(.fiveHour, used: 85)])
        for (display, percents) in [(PlanUsageModel.Display.used, [85, 28]), (.remaining, [15, 72])] {
            let model = Self.model(display: display, result: .success(usage))
            model.appeared()
            await model.untilIdle()
            #expect(model.cards.map(\.row.percent) == percents)
            #expect(model.cards.map(\.row.level) == [.depleted, .ample])
            model.disappeared()
        }
    }

    @Test("每張卡有 Agent 名稱;一個週期一張,順序固定")
    func oneCardPerPeriod() async {
        let model = Self.model(result: .success(Self.usage([Self.period(.week, used: 28), Self.period(.fiveHour, used: 10)])))
        model.appeared()
        await model.untilIdle()
        #expect(model.cards.map(\.agentName) == ["Claude Code", "Claude Code"])
        #expect(model.cards.map(\.row.period) == [.fiveHour, .week])
        model.disappeared()
    }

    @Test("VoiceOver 讀成一句完整的話:Agent、週期、比例、重置時間")
    func accessibilitySentence() {
        let row = PlanUsageRow(period: .week, percent: 28, fraction: 0.28, resetsAt: nil, level: .ample)
        #expect(UsageRingCardContent(agentName: "Claude Code", row: row, display: .used).accessibilityText == "Claude Code, Weekly, 28% used")
        #expect(UsageRingCardContent(agentName: "Codex", row: row, display: .remaining).accessibilityText == "Codex, Weekly, 28% left")
        var withReset = row
        withReset.resetsAt = Date.now.addingTimeInterval(3 * 86_400)
        let text = UsageRingCardContent(agentName: "Claude Code", row: withReset, display: .used).accessibilityText
        #expect(text.hasPrefix("Claude Code, Weekly, 28% used, Resets "))
    }

    @Test("模型群組帶進 VoiceOver 句子")
    func groupInSentence() {
        let row = PlanUsageRow(period: .fiveHour, group: .gemini, percent: 10, fraction: 0.1, resetsAt: nil, level: .ample)
        #expect(
            UsageRingCardContent(agentName: "Antigravity", row: row, display: .used).accessibilityText
                == "Antigravity, Gemini Models, 5 Hours, 10% used")
    }

    @Test("Agent 選擇只在這台主機有多個 Agent 時出現")
    func agentPickerOnlyWithSeveralAgents() {
        #expect(!Self.model(agents: [.claude], result: .success(nil)).showsAgentPicker)
        #expect(Self.model(agents: [.claude, .codex], result: .success(nil)).showsAgentPicker)
        #expect(!Self.model(agents: [], result: .success(nil)).showsAgentPicker)
    }

    @Test("讀取中:沒有卡片;讀到後出現")
    func loadingThenCards() async {
        let model = Self.model(result: .success(Self.usage([Self.period(.fiveHour, used: 38)])))
        model.appeared()
        #expect(model.state == .loading)
        #expect(model.cards.isEmpty)
        await model.untilIdle()
        #expect(model.cards.count == 1)
        model.disappeared()
    }

    @Test("讀不到:失敗狀態、沒有卡片")
    func failureHasNoCards() async {
        struct Down: Error {}
        let failing = Self.model(result: .failure(Down()))
        failing.appeared()
        await failing.untilIdle()
        guard case .failed = failing.state else {
            Issue.record("應為失敗狀態:\(failing.state)")
            return
        }
        #expect(failing.cards.isEmpty)
        failing.disappeared()
    }
}
