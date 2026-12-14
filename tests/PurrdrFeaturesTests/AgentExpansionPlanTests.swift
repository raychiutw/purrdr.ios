#if os(macOS)
import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// Agent 頁就地展開的編排(#1265):依序「常用」「用量讀取」「進階」,低頻收進進階,唯讀停用並說明。
@Suite("Agent 展開編排")
struct AgentExpansionPlanTests {
    @Test("開關打開就展開、關閉就收合(#1353)")
    func toggleDrivesExpansion() {
        #expect(AgentExpansionPlan.expandedAfterToggle(isEnabled: true))
        #expect(!AgentExpansionPlan.expandedAfterToggle(isEnabled: false))
    }

    static func plan(
        _ agent: AgentID, enabled: Bool = true, missing: Bool = false, integration: Bool = false, readOnly: Bool = false) -> AgentExpansionPlan {
        .make(agent: agent, isEnabled: enabled, detectionMissing: missing, showsIntegration: integration, isReadOnly: readOnly)
    }

    @Test("Claude Code:常用有偵測、整合與手機核准 hook,用量不需開關,沒有進階")
    func claude() {
        let plan = Self.plan(.claude, integration: true)
        #expect(plan.common == [.integration, .claudeHook])
        #expect(plan.usageReading == .alwaysOn)
        #expect(plan.advanced.isEmpty)
        #expect(plan.groups == [.common, .usageReading])
    }

    @Test("Codex:標題設定與啟動器是低頻項目,收在進階;用量不需開關")
    func codex() {
        let plan = Self.plan(.codex)
        #expect(plan.common.isEmpty)
        #expect(plan.usageReading == .alwaysOn)
        #expect(plan.advanced == [.codexTitle, .codexLauncher])
        #expect(plan.groups == [.usageReading, .advanced], "常用是空的就不顯示組別")
    }

    @Test("Antigravity:手機核准在常用,讀用量是開關(要同意)")
    func antigravity() {
        let plan = Self.plan(.agy)
        #expect(plan.common == [.antigravityHook])
        #expect(plan.usageReading == .toggle)
        #expect(plan.advanced.isEmpty)
    }

    @Test("偵測結果只在沒找到時列出(列上的狀態已說在主機上找到,不重複)")
    func detectionOnlyWhenMissing() {
        #expect(!Self.plan(.claude).common.contains(.detection))
        #expect(Self.plan(.claude, missing: true).common.first == .detection)
    }

    @Test("沒有用量也沒有設定、又找到了的 Agent:展開沒有內容")
    func other() {
        let plan = Self.plan(AgentID(herdrName: "gemini"))
        #expect(plan.usageReading == .none)
        #expect(plan.groups.isEmpty)
        #expect(plan.isEmpty)
        #expect(Self.plan(AgentID(herdrName: "gemini"), missing: true).groups == [.common])
    }

    @Test("整合列只在需要時出現,而且排在手機核准之前")
    func integrationOrder() {
        #expect(!Self.plan(.claude, integration: false).common.contains(.integration))
        let common = Self.plan(.claude, missing: true, integration: true).common
        #expect(common == [.detection, .integration, .claudeHook])
    }

    @Test("唯讀裝置:用量開關停用、有說明;沒有可改的項目時不多說")
    func readOnly() {
        let agy = Self.plan(.agy, readOnly: true)
        #expect(agy.usageIsDisabled)
        #expect(agy.readOnlyNote)
        #expect(Self.plan(.agy, readOnly: false).usageIsDisabled == false)
        #expect(Self.plan(.agy, readOnly: false).readOnlyNote == false)
        #expect(Self.plan(AgentID(herdrName: "gemini"), readOnly: true).readOnlyNote == false)
        let claude = Self.plan(.claude, readOnly: true)
        #expect(claude.readOnlyNote, "Claude 的手機核准 hook 會寫主機,唯讀要說明")
        #expect(Self.plan(.claude, enabled: false, readOnly: true).readOnlyNote == false)
    }

    @Test("沒啟用的 Agent:只留偵測結果,請先開啟;不顯示設定項目")
    func disabled() {
        let plan = Self.plan(.codex, enabled: false, missing: true, integration: true)
        #expect(plan.needsEnable)
        #expect(plan.common == [.detection])
        #expect(Self.plan(.codex, enabled: false).groups == [.common], "沒找到以外也要說先開啟")
        #expect(plan.usageReading == .none)
        #expect(plan.advanced.isEmpty)
    }
}
#endif
