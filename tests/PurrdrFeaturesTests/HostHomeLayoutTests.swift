import Foundation
import PurrdrCore
import Testing
@testable import PurrdrFeatures

/// 主機首頁的區塊順序、頁面階數與需要登入帳號的判斷(#742,方案 B)。
@Suite("主機首頁")
struct HostHomeLayoutTests {
    static func overview(
        status: HostOverview.Status = .online, connection: HostConfiguration.ConnectionMethod? = .tailscaleSSH,
        showsHostService: Bool = false, showsLoginShell: Bool = true, canShare: Bool = true, isSaved: Bool = true,
        hasHostSettings: Bool = true
    ) -> HostOverview {
        HostOverview(
            host: .host(UUID()), name: "Studio Mac", icon: .default, status: status, connection: connection, herdrVersion: "0.9.6",
            address: nil, showsHostService: showsHostService, showsLoginShell: showsLoginShell, canShare: canShare,
            hasHostSettings: hasHostSettings, isSaved: isSaved)
    }

    @Test("已連線的 SSH 主機:區塊由常用到低頻,移除主機在最底")
    func sshHostOrder() {
        #expect(
            HostHomeLayout.sections(for: Self.overview())
                == [.status, .ade, .connection, .notifications, .agents, .tools, .host, .remove])
    }

    @Test("已配對的 HTTPS 主機多一個主機服務區,在工具與主機之間;沒有登入 Shell")
    func httpsHostOrder() {
        let https = Self.overview(connection: .https, showsHostService: true, showsLoginShell: false)
        #expect(HostHomeLayout.sections(for: https) == [.status, .ade, .connection, .notifications, .agents, .tools, .hostService, .host, .remove])
    }

    @Test("連線方式區塊緊接在狀態之後;範例主機沒有(#1354)")
    func connectionSectionFollowsStatus() {
        #expect(HostHomeLayout.sections(for: Self.overview()).prefix(3) == [.status, .ade, .connection])
        let demo = Self.overview(status: .demo, connection: nil, canShare: false, isSaved: false)
        #expect(!HostHomeLayout.sections(for: demo).contains(.connection))
    }

    @Test("沒有登入 Shell 也不能分享時整個工具區不出現")
    func toolsHiddenWhenEmpty() {
        let none = Self.overview(showsLoginShell: false, canShare: false, isSaved: false)
        #expect(!HostHomeLayout.sections(for: none).contains(.tools))
    }

    @Test("已存且連得上的主機:沒有登入 Shell 也不能分享時,工具區仍因檔案管理開關出現(#1136)")
    func toolsKeptForFileManagement() {
        let saved = Self.overview(showsLoginShell: false, canShare: false)
        #expect(HostHomeLayout.sections(for: saved).contains(.tools))
        let unpaired = Self.overview(status: .needsPairing, connection: .https, showsLoginShell: false, canShare: false)
        #expect(!HostHomeLayout.sections(for: unpaired).contains(.tools))
    }

    @Test("連不上的主機:沿用現有規則,Agent 設定不出現、通知與工具仍在")
    func offlineHost() {
        let offline = Self.overview(status: .offline(message: "x", lastConnected: nil))
        let sections = HostHomeLayout.sections(for: offline)
        #expect(!sections.contains(.agents))
        #expect(sections.contains(.notifications))
        #expect(sections.contains(.remove))
    }

    @Test("還沒配對:沒有通知、Agent 與工具,仍能移除")
    func needsPairingHost() {
        let sections = HostHomeLayout.sections(for: Self.overview(status: .needsPairing, connection: .https, canShare: false))
        #expect(!sections.contains(.notifications))
        #expect(!sections.contains(.agents))
        #expect(sections.contains(.remove))
    }

    @Test("範例主機(Demo 模式的退出在別處,#741):只有狀態與登入 Shell")
    func demoHost() {
        let demo = Self.overview(status: .demo, connection: nil, canShare: false, isSaved: false)
        #expect(HostHomeLayout.sections(for: demo) == [.status, .tools])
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
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: true, hasUpdateInstructions: true) == .install)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: true, hasUpdateInstructions: false) == .install)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: false, hasUpdateInstructions: true) == .updateInstructions)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: false, hasUpdateInstructions: false) == nil)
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
