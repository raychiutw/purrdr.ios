import Foundation
import PurrdrAgentFeatures
import PurrdrFeatures
import Testing

/// 「用量顯示改成剩餘」的切換接線守門(#667):規則本身由 `UsageSectionModelTests`、`SettingsModelTests` 守,
/// 這裡只守「設定開關 → 全 app 共用的同一份設定 → 各個用量畫面」沒有斷線。
/// 取代不穩定的 UI 測試(切換後要等多個畫面重新載入,時序不確定)。
@MainActor
@Suite("用量顯示切換接線")
struct UsageDisplayToggleWiringTests {
    @Test("設定 tab 的開關有已用與剩餘兩個選項,綁在 SettingsModel.planUsageDisplay")
    func pickerOffersBothOptions() throws {
        let page = try SourceScan.file("GeneralSettingsPages.swift")
        #expect(page.contains("$model.planUsageDisplay"))
        #expect(page.contains("PlanUsageModel.Display.used"))
        #expect(page.contains("PlanUsageModel.Display.remaining"))
        #expect(page.contains(#""settings.planUsageDisplay""#))
    }

    @Test("app 組裝時設定與主機共用同一份用量顯示設定")
    func assemblyShareOneSetting() throws {
        let assembly = try SourceScan.file("AppAssembly.swift", in: .app)
        #expect(assembly.contains("usageDisplay: hosts.usageDisplay"))
        let production = try SourceScan.file("ProductionEnvironment.swift", in: .app)
        #expect(production.contains("usageDisplay: UsageDisplaySetting(defaults: .standard)"))
    }

    @Test("主機首頁用量區、聊天面板與跨主機用量都讀同一份設定")
    func screensReadSharedSetting() throws {
        let context = try SourceScan.file("UsageSectionContext.swift")
        #expect(context.contains("display: hosts.usageDisplay"))
        let screens = try SourceScan.file("HostMember+Screens.swift")
        #expect(screens.contains("display: environment.usageDisplay"))
        let list = try SourceScan.file("AgentListView.swift")
        #expect(list.contains("usageContext?.display.display"))
        let settingsTab = try SourceScan.file("SettingsTab.swift")
        #expect(settingsTab.contains("display: hosts.usageDisplay"))
        let crossHost = try SourceScan.file("CrossHostUsageView.swift")
        #expect(crossHost.contains("display: display.display"))
    }

    @Test("設定開關改成剩餘後,共用設定換算出的百分比是剩餘")
    func toggleChangesShownPercent() {
        let defaults = UserDefaults(suiteName: "usage-toggle-\(UUID().uuidString)")!
        let shared = UsageDisplaySetting(defaults: defaults)
        let settings = SettingsModelTests.model(defaults: defaults, usageDisplay: shared)
        #expect(shared.shownPercent(forUsed: 28) == 28)

        settings.planUsageDisplay = .remaining

        #expect(shared.shownPercent(forUsed: 28) == 72)
        #expect(UsageDisplaySetting(defaults: defaults).shownPercent(forUsed: 28) == 72)
    }
}
