import Foundation
import PurrdrCore
import Testing

/// Agent 進度(#307):context 與待辦由主機服務從對話紀錄算好(ADR-0024),app 只換成顯示用的值。
/// 解析規則(sidechain、1M 視窗、Codex 計畫…)的一致性由主機端與 `ConversationSharedCasesTests` 的共用案例保證。
@Suite("Agent 進度")
struct AgentProgressTests {
    @Test("context:主機給的上限算百分比;沒有上限不猜百分比、只留 token 數")
    func contextPercentUsesHostLimit() {
        let withLimit = AgentProgress(host: .init(context: .init(tokens: 50_000, limit: 200_000)))
        let withoutLimit = AgentProgress(host: .init(context: .init(tokens: 50_000)))

        #expect(withLimit.contextPercent == 25)
        #expect(withLimit.contextLimit == 200_000)
        #expect(withoutLimit.contextPercent == nil)
        #expect(withoutLimit.contextTokens == 50_000)
    }

    @Test("context 百分比夾在 0 到 100")
    func contextPercentIsClamped() {
        #expect(AgentProgress(host: .init(context: .init(tokens: 1_200_000, limit: 1_000_000))).contextPercent == 100)
        #expect(AgentProgress(host: .init(context: .init(tokens: 0, limit: 200_000))).contextPercent == 0)
    }

    @Test("待辦:completed、in_progress 以外是待處理;沒有文字的略過,順序照主機給的")
    func todosFollowHostOrderAndStatus() {
        let progress = AgentProgress(host: .init(todos: [
            .init(text: "寫測試", status: "completed"), .init(text: "改實作", status: "in_progress"),
            .init(text: "收尾", status: "pending"), .init(text: "", status: "completed"), .init(text: "不明", status: "future"),
        ]))

        #expect(progress.todos.map(\.text) == ["寫測試", "改實作", "收尾", "不明"])
        #expect(progress.todos.map(\.status) == [.completed, .inProgress, .pending, .pending])
        #expect(progress.todoDone == 1)
        #expect(progress.todoTotal == 4)
    }

    @Test("70% 起橙、85% 起紅")
    func contextLevels() {
        #expect(AgentProgress(contextPercent: 69).contextLevel == .normal)
        #expect(AgentProgress(contextPercent: 70).contextLevel == .warning)
        #expect(AgentProgress(contextPercent: 84).contextLevel == .warning)
        #expect(AgentProgress(contextPercent: 85).contextLevel == .critical)
        #expect(AgentProgress().contextLevel == .normal)
    }

    @Test("什麼都沒有時是空的")
    func emptyWhenNothingKnown() {
        #expect(AgentProgress().isEmpty)
        #expect(AgentProgress(host: .init()).isEmpty)
        #expect(!AgentProgress(contextPercent: 1).isEmpty)
    }

    @Test("以較新的讀取為主,缺的欄位沿用較舊的(列表預覽每次只讀一部分)")
    func mergingKeepsOlderValues() {
        let older = AgentProgress(contextPercent: 10, todos: [.init(text: "A", status: .pending)])
        let newer = AgentProgress(contextPercent: 50)

        let merged = newer.merging(over: older)

        #expect(merged.contextPercent == 50)
        #expect(merged.todos.map(\.text) == ["A"])
    }
}
