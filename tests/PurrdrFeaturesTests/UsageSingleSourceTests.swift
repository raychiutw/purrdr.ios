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
        let section = try SourceScan.file("HostUsageSection.swift")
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
        #expect(view.contains(#""*Turn on usage reading*""#))
    }
}
