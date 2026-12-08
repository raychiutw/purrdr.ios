import Foundation
import PurrdrAgentFeatures
import PurrdrFeatures
import Testing

/// 「用量顯示改成剩餘」的切換接線守門(#667):規則本身由 `UsageSectionModelTests`、`SettingsModelTests` 守,
/// 這裡只守「所有主機用量頁的選擇 → 全 app 共用的同一份設定 → 各個用量畫面」沒有斷線。
/// 取代不穩定的 UI 測試(切換後要等多個畫面重新載入,時序不確定)。
@MainActor
@Suite("用量顯示切換接線")
struct UsageDisplayToggleWiringTests {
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

    @Test("共用設定改成剩餘後,換算出的百分比是剩餘,且存進 UserDefaults")
    func toggleChangesShownPercent() {
        let defaults = UserDefaults(suiteName: "usage-toggle-\(UUID().uuidString)")!
        let shared = UsageDisplaySetting(defaults: defaults)
        #expect(shared.shownPercent(forUsed: 28) == 28)

        shared.display = .remaining

        #expect(shared.shownPercent(forUsed: 28) == 72)
        #expect(UsageDisplaySetting(defaults: defaults).shownPercent(forUsed: 28) == 72)
    }
}
