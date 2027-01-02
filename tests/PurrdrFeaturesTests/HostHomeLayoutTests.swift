import Foundation
import PurrdrCore
import Testing
@testable import PurrdrFeatures

/// 主機首頁的區塊順序、頁面階數與需要登入帳號的判斷(#742,方案 B)。
@Suite("主機首頁")
struct HostHomeLayoutTests {
    static func overview(
        status: HostOverview.Status = .online, connection: HostConfiguration.ConnectionMethod? = .tailscaleSSH,
        showsHostService: Bool = false, showsLoginShell: Bool = true, isSaved: Bool = true,
        hasHostSettings: Bool = true
    ) -> HostOverview {
        HostOverview(
            host: .host(UUID()), name: "Studio Mac", icon: .default, status: status, isReadOnlyDevice: status == .readOnly, connection: connection, herdrVersion: "0.9.6",
            address: nil, showsHostService: showsHostService, showsLoginShell: showsLoginShell,
            hasHostSettings: hasHostSettings, isSaved: isSaved)
    }

    @Test("已連線的 SSH 主機:狀態 → 合併區塊 → Agent → 移除主機")
    func sshHostOrder() {
        #expect(HostHomeLayout.sections(for: Self.overview(), content: .all) == [.status, .settings, .agents, .remove])
    }

    @Test("合併區塊的列依序:ADE、連線方式、主機通知、檔案管理、登入 Shell、(分享)、主機服務、名稱與外觀")
    func mergedRowsOrder() {
        let https = Self.overview(connection: .https, showsHostService: true, showsLoginShell: true)
        #expect(
            HostHomeLayout.settingsRows(for: https, content: .all)
                == [.ade, .connection, .notifications, .fileManagement, .loginShell, .hostService, .nameAndAppearance])
    }

    @Test("區塊只有五種:狀態、ADE、合併區塊、Agent、移除主機(沒有「工具」「主機」小標題的區塊)")
    func onlyFiveSections() {
        #expect(HostHomeSection.allCases == [.status, .ades, .settings, .agents, .remove])
    }

    @Test("畫面層才知道的條件由純值輸入:沒有通知入口、沒有主機服務 model 時,對應的列不出現")
    func rowsFollowContentInputs() {
        let https = Self.overview(connection: .https, showsHostService: true)
        let none = HostHomeContent(notificationsEntry: false, hostServiceModel: false, agentSettingsModel: false)
        let rows = HostHomeLayout.settingsRows(for: https, content: none)
        #expect(!rows.contains(.notifications))
        #expect(!rows.contains(.hostService))
        #expect(rows.contains(.connection))
        #expect(!HostHomeLayout.sections(for: https, content: none).contains(.agents))
    }

    @Test("合併區塊只剩畫面不畫的列時整個區塊不出現")
    func mergedSectionHiddenWhenNothingDraws() {
        let unreachable = Self.overview(
            status: .offline(message: "x", lastConnected: nil), connection: .https, showsLoginShell: false, isSaved: false)
        let none = HostHomeContent(notificationsEntry: false, hostServiceModel: false, agentSettingsModel: false)
        #expect(HostHomeLayout.settingsRows(for: unreachable, content: none).isEmpty)
        #expect(!HostHomeLayout.sections(for: unreachable, content: none).contains(.settings))
    }

    @Test("沒登入或有推播資料才有通知入口(純值規則)")
    func notificationsEntryRule() {
        #expect(HostHomeContent.notificationsEntry(needsSignIn: true, hasPushState: false))
        #expect(HostHomeContent.notificationsEntry(needsSignIn: false, hasPushState: true))
        #expect(!HostHomeContent.notificationsEntry(needsSignIn: false, hasPushState: false))
    }

    @Test("連線方式列在狀態之後的合併區塊內,範例主機沒有(#1354)")
    func connectionRowInMergedSection() {
        #expect(HostHomeLayout.settingsRows(for: Self.overview(), content: .all).prefix(2) == [.ade, .connection])
        let demo = Self.overview(status: .demo, connection: nil, isSaved: false)
        #expect(!HostHomeLayout.settingsRows(for: demo, content: .all).contains(.connection))
    }

    @Test("沒有任何列時整個合併區塊不出現")
    func mergedSectionHiddenWhenEmpty() {
        let none = Self.overview(status: .needsPairing, connection: nil, showsLoginShell: false, isSaved: false)
        #expect(HostHomeLayout.settingsRows(for: none, content: .all).isEmpty)
        #expect(!HostHomeLayout.sections(for: none, content: .all).contains(.settings))
    }

    @Test("已存且連得上的主機:沒有登入 Shell 也不能分享時,檔案管理仍在(#1136)")
    func fileManagementKept() {
        let saved = Self.overview(showsLoginShell: false)
        #expect(HostHomeLayout.settingsRows(for: saved, content: .all).contains(.fileManagement))
        let unpaired = Self.overview(status: .needsPairing, connection: .https, showsLoginShell: false)
        #expect(!HostHomeLayout.settingsRows(for: unpaired, content: .all).contains(.fileManagement))
    }

    @Test("連不上的主機:沿用現有規則,Agent 不出現、通知與檔案管理仍在")
    func offlineHost() {
        let offline = Self.overview(status: .offline(message: "x", lastConnected: nil))
        let sections = HostHomeLayout.sections(for: offline, content: .all)
        #expect(!sections.contains(.agents))
        #expect(HostHomeLayout.settingsRows(for: offline, content: .all).contains(.notifications))
        #expect(sections.contains(.remove))
    }

    @Test("還沒配對:沒有通知、Agent 與檔案管理,仍能移除")
    func needsPairingHost() {
        let host = Self.overview(status: .needsPairing, connection: .https)
        let sections = HostHomeLayout.sections(for: host, content: .all)
        let rows = HostHomeLayout.settingsRows(for: host, content: .all)
        #expect(!rows.contains(.notifications))
        #expect(!rows.contains(.fileManagement))
        #expect(!sections.contains(.agents))
        #expect(sections.contains(.remove))
    }

    @Test("範例主機(Demo 模式的退出在別處,#741):只有狀態與登入 Shell")
    func demoHost() {
        let demo = Self.overview(status: .demo, connection: nil, isSaved: false)
        #expect(HostHomeLayout.sections(for: demo, content: .all) == [.status, .settings])
        #expect(HostHomeLayout.settingsRows(for: demo, content: .all) == [.loginShell])
    }

    @Test("通知:只有明確沒登入才要求登入帳號(讀取中、已登入都不要求);主機同步已搬到帳號頁(#853)")
    func accountRequirement() {
        #expect(HostAccountRequirement.needsSignIn(.notifications, phase: .signedOut))
        #expect(!HostAccountRequirement.needsSignIn(.notifications, phase: .unknown))
        #expect(!HostAccountRequirement.needsSignIn(.notifications, phase: .signedIn(Self.member)))
    }

    @Test("主機頁的區塊不再有主機同步(#853)")
    func hostHomeHasNoSyncSection() throws {
        let layout = try SourceScan.file("HostHomeLayout.swift")
        #expect(!layout.contains("hasSync"))
        #expect(!layout.contains("case status, usage, notifications, agents, tools, hostService, host, sync, remove"))
    }

    static let member = Member(id: "m1", identities: [])

    @Test("維護區(還原筆記):有 model 而且已同意才出現(P12)")
    func maintenanceVisibility() {
        #expect(HostHomeLayout.showsMaintenance(hasNotesModel: true, isGranted: true))
        #expect(!HostHomeLayout.showsMaintenance(hasNotesModel: true, isGranted: false))
        #expect(!HostHomeLayout.showsMaintenance(hasNotesModel: false, isGranted: true))
    }

    @Test("舊主機自動詢問的去向:有安裝器開安裝,否則有更新指令到說明,都沒有就不問(P12)")
    func upgradePromptDestinations() {
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: true, updatesInApp: false, hasUpdateInstructions: true) == .install)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: true, updatesInApp: false, hasUpdateInstructions: false) == .install)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: false, updatesInApp: false, hasUpdateInstructions: true) == .updateInstructions)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: false, updatesInApp: false, hasUpdateInstructions: false) == nil)
    }

    @Test("舊主機可以從 app 更新:沒有安裝器時到主機服務頁直接更新,不必先有手動指令;SSH 照舊開安裝")
    func upgradePromptPrefersUpdatingInApp() {
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: false, updatesInApp: true, hasUpdateInstructions: true) == .updateInApp)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: false, updatesInApp: true, hasUpdateInstructions: false) == .updateInApp)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: true, updatesInApp: true, hasUpdateInstructions: false) == .install)
    }

    @Test("還原筆記在主機服務頁的維護區,不在別處;主機服務頁就地列出已配對裝置、怎麼更新是頁內展開(P12)")
    func hostServicePageOwnsMaintenanceAndDevices() throws {
        let subpages = try SourceScan.file("HostSubpages.swift")
        let page = try #require(subpages.declaration("struct", "HostServicePage"))
        #expect(page.contains("YouShouldKnowRows("), "還原筆記要在主機服務頁")
        #expect(page.contains("PairedDevicesRows("), "已配對裝置就地列出")
        #expect(page.contains("DisclosureGroup(isExpanded"), "怎麼更新是頁內展開")
        #expect(page.contains("flow.consumeUpdateInstructionsExpansion"), "只在自動詢問帶來時展開")
        #expect(!subpages.contains("HostAdvancedPage"))
        let sections = try SourceScan.file("HostHomeSections.swift")
        let overview = try SourceScan.file("HostOverviewView.swift")
        #expect(!sections.contains("SettingsRoute.advanced"))
        #expect(!overview.contains("SettingsRoute.hostService"), "分流在 SettingsFlow,畫面不自己決定")
    }
}
