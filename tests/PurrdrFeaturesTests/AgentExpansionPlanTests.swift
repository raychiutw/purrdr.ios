#if os(macOS)
import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// Agent 頁就地列出的項目(#1484):沒有組別小標題、沒有「自動讀取」說明、沒有「進階」,項目直接依序列出;唯讀停用並說明。
@Suite("Agent 項目編排")
struct AgentExpansionPlanTests {
    static func plan(
        _ agent: AgentID, enabled: Bool = true, integration: Bool = false, readOnly: Bool = false) -> AgentExpansionPlan {
        .make(agent: agent, isEnabled: enabled, showsIntegration: integration, isReadOnly: readOnly)
    }

    @Test("Claude Code:整合(需要時)與手機核准 hook;沒有用量開關")
    func claude() {
        #expect(Self.plan(.claude, integration: true).items == [.integration, .claudeHook])
        #expect(Self.plan(.claude).items == [.claudeHook])
    }

    @Test("Codex:標題設定直接列出,不收進進階;啟動器已移除")
    func codex() {
        #expect(Self.plan(.codex).items == [.codexTitle])
    }

    @Test("Antigravity:手機核准、讀用量的開關(要同意)")
    func antigravity() {
        let plan = Self.plan(.agy)
        #expect(plan.items == [.antigravityHook, .antigravityUsage])
        #expect(!plan.usageIsDisabled)
    }

    @Test("整合列只在需要時出現,而且排在最前面")
    func integrationOrder() {
        #expect(!Self.plan(.claude, integration: false).items.contains(.integration))
        #expect(Self.plan(.agy, integration: true).items.first == .integration)
    }

    @Test("沒有設定項目、又找到了的 Agent:沒有內容")
    func other() {
        let plan = Self.plan(AgentID(herdrName: "gemini"))
        #expect(plan.items.isEmpty)
        #expect(plan.isEmpty)
        #expect(!plan.showsInline)
    }

    @Test("唯讀裝置:用量開關停用、有說明;沒有可改的項目時不多說")
    func readOnly() {
        let agy = Self.plan(.agy, readOnly: true)
        #expect(agy.usageIsDisabled)
        #expect(agy.readOnlyNote)
        #expect(Self.plan(.agy).readOnlyNote == false)
        #expect(Self.plan(AgentID(herdrName: "gemini"), readOnly: true).readOnlyNote == false)
        #expect(Self.plan(.claude, readOnly: true).readOnlyNote, "Claude 的手機核准 hook 會寫主機,唯讀要說明")
        #expect(Self.plan(.claude, enabled: false, readOnly: true).readOnlyNote == false)
    }

    @Test("沒啟用的 Agent:不顯示設定項目")
    func disabled() {
        let plan = Self.plan(.codex, enabled: false, integration: true)
        #expect(plan.needsEnable)
        #expect(plan.items.isEmpty)
        #expect(!plan.showsInline)
    }
}
#endif
