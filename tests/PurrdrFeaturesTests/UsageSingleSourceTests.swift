import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 用量單一來源(#1147、ADR-0028):「已用／剩餘」偏好只在所有主機用量頁,詞彙分「開啟用量讀取」與「用量顯示」,
/// 週期名稱一組,今日推播上限只在帳號頁。守畫面接線與詞彙,規則本身由 `UsageSectionModelTests` 等守。
@MainActor
@Suite("用量單一來源")
struct UsageSingleSourceTests {
    @Test("設定 > 聊天與輸入不再有已用／剩餘,SettingsModel 也不再持有它")
    func settingsNoLongerOwnsDisplay() throws {
        let page = try SourceScan.file("GeneralSettingsPages.swift")
        #expect(!page.contains("planUsageDisplay"))
        #expect(!page.contains(#"Picker("Usage Display""#))
        let model = try SourceScan.file("SettingsModel.swift")
        #expect(!model.contains("planUsageDisplay"))
    }

    @Test("所有主機用量頁頂有已用／剩餘選擇,直接寫共用設定")
    func crossHostUsageOwnsDisplay() throws {
        let view = try SourceScan.file("CrossHostUsageView.swift")
        #expect(view.contains(#""crossHostUsage.display""#))
        #expect(view.contains("display.display = $0"))
    }

    @Test("聊天列上沒有用量環與百分比(#1255);用量只在聊天頂端的環與面板")
    func chatRowHasNoContextMeter() throws {
        let row = try SourceScan.file("ChatRowView.swift")
        #expect(!row.contains("ContextMeter"))
        #expect(!row.contains("contextPercent"))
        let progress = try SourceScan.file("AgentProgressViews.swift")
        #expect(!progress.contains("struct ContextMeter"))
    }

    @Test("「用量顯示」只指已用／剩餘;同意讀取叫「開啟用量讀取」")
    func vocabularySplit() throws {
        let section = try SourceScan.file("ConversationUsageViews.swift")
        #expect(section.contains(#""Turn On Usage Reading""#))
        #expect(!section.contains(#""Turn On Usage Display""#))
        #expect(!section.contains(#""*turn on usage display*""#))
    }

    @Test("週期名稱只有一組:頂列環與圓環卡相同")
    func periodNamesUnified() {
        #expect(UsageSummary.Source.weekly.name == String(localized: PlanUsage.Period.Kind.week.name))
        #expect(UsageSummary.Source.currentSession.name == String(localized: PlanUsage.Period.Kind.fiveHour.name))
    }

    @Test("今日推播上限只在帳號頁一處,不在每台主機的通知區")
    func dailyLimitShownOnce() throws {
        let host = try SourceScan.file("HostHomeSections.swift")
        #expect(!host.contains("PushUsageRow"))
        let account = try SourceScan.file("MemberView.swift")
        #expect(account.contains("PushUsageRow"))
    }

    @Test("所有主機用量頁的空狀態給下一步")
    func emptyStateHasNextStep() throws {
        let view = try SourceScan.file("CrossHostUsageView.swift")
        #expect(view.contains("UsageSetupGuide"))
        #expect(view.contains(#""crossHostUsage.setup.\(id.uuidString)""#))
        #expect(view.contains(#""crossHostUsage.addHost""#))
    }

    @Test("主機頁沒有用量區與圓環卡(#1267);用量只有設定的一頁")
    func hostPageHasNoUsage() throws {
        let overview = try SourceScan.file("HostOverviewView.swift")
        #expect(!overview.contains("HostUsageSection"))
        #expect(!overview.contains("UsageRingCard"))
        #expect(!SourceScan.files(.features).contains { $0.name == "HostUsageSection.swift" })
    }

    @Test("設定根頁的用量入口一律在(空狀態在頁內導向 Agent),不再依有沒有來源出現")
    func rootUsageRowAlwaysListed() throws {
        let tab = try SourceScan.file("SettingsTab.swift")
        #expect(tab.contains(#"accessibilityIdentifier("hosts.allUsage")"#))
        #expect(!tab.contains("hasAnyPlanUsageSource"))
    }

    @Test("主機頁用量區留下的死碼不殘留(#1267)")
    func noDeadHostUsageCode() throws {
        for file in SourceScan.files(.features) {
            #expect(!file.contains("hasAnyPlanUsageSource"), "\(file.name) 還有已沒人用的 hasAnyPlanUsageSource")
            #expect(!file.contains("showsAgentPicker"), "\(file.name) 還有已沒人用的 showsAgentPicker")
            #expect(!file.contains("UsageRefreshHandle"), "\(file.name) 還有已沒人用的 UsageRefreshHandle")
        }
    }

    @Test("聊天用量面板「開啟用量讀取」是可點的連結,不是死路文字(#1267)")
    func chatPanelLinksToAgentSettings() throws {
        let panel = try SourceScan.file("ConversationUsageViews.swift")
        #expect(panel.contains("openAgentSettings"))
        #expect(panel.contains(#""usage.sheet.openAgents""#))
    }
}
