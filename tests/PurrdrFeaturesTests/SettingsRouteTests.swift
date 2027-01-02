import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 設定 tab 的單一路徑模型(#851、ADR-0025):返回由 path 決定(沒有 parent／title),沒有任何設定路由隱藏 tab bar(登入 Shell 是全螢幕呈現,不在路徑上,#1266)。
@Suite("設定路徑模型")
struct SettingsRouteTests {
    static let hostID = UUID(uuidString: "6F1C2B3A-0000-4000-8000-000000000002")!
    static let importURL = URL(string: "purrdr://host?d=abc")!

    /// 每種路由各一個樣本(新增路由時要同步加,下面的守門測試會擋)。
    static var samples: [String: SettingsRoute] {
        let id = hostID
        return [
            "host": .host(.host(id)),
            "addHost": .addHost,
            "importGuide": .importGuide(importURL),
            "relayImport": .relayImport(importURL),
            "importFailed": .importFailed,
            "connectionMethods": .connectionMethods(id),
            "connectionEdit": .connectionEdit(id, ConnectionID(UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!)),
            "allUsage": .allUsage,
            "account": .account,
            "plus": .plus,
            "pushDevices": .pushDevices,
            "signInAndDevices": .signInAndDevices,
            "notifications": .notifications(.host(id)),
            "hostService": .hostService(id),
            "nameAndAppearance": .nameAndAppearance(id),
            "herdrUpdate": .herdrUpdate(id),
            "ade": .ade(.host(id), "nimbus"),
            "liveActivity": .liveActivity,
            "relayServices": .relayServices,
            "offlineContent": .offlineContent,
            "relayUsage": .relayUsage(id),
            "demoMode": .demoMode,
            "support": .support,
            "about": .about,
            "licenses": .licenses,
        ]
    }

    @Test("樣本涵蓋 SettingsRoute 宣告的每一種路由")
    func samplesCoverEveryCase() throws {
        let route = try #require(try SourceScan.file("SettingsRoute.swift").declaration("enum", "SettingsRoute"))
        let declared = route.tokens.indices.dropLast().compactMap { index -> String? in
            let token = route.tokens[index]
            let next = route.tokens[index + 1]
            return token.kind == .identifier && token.text == "case" && next.kind == .identifier ? next.text : nil
        }
        #expect(Set(declared) == Set(Self.samples.keys), "SettingsRoute 的路由與測試樣本不一致")
    }

    @MainActor
    @Test("返回的唯一真相是 path:每條路徑逐層 removeLast 都會走回設定根頁(#1145)")
    func backWalksPathToRoot() {
        let host = HostSelection.host(Self.hostID)
        let paths: [[SettingsRoute]] = [
            [.host(host), .notifications(host)],
            [.host(host), .hostService(Self.hostID)],
            [.account, .pushDevices],
        ]
        for path in paths {
            let flow = SettingsFlow()
            flow.path = path
            for expected in (0..<path.count).reversed() {
                flow.path.removeLast()
                #expect(flow.path == Array(path.prefix(expected)))
            }
        }
    }

    @Test("一般設定各頁、帳號頁、用量與新增主機不帶主機(#853、#852)")
    func rootChildrenCarryNoHost() {
        for route in [
            SettingsRoute.liveActivity, .demoMode, .support, .about,
            .allUsage, .addHost, .importGuide(Self.importURL), .relayImport(Self.importURL), .importFailed,
        ] {
            #expect(route.hostID == nil)
            #expect(route.hostSelection == nil)
        }
    }

    @Test("主機服務頁屬於那台主機;安裝、更新說明、已配對裝置不是路由(P12:sheet 與就地展開)")
    func hostServicePageCarriesHost() {
        #expect(SettingsRoute.hostService(Self.hostID).hostID == Self.hostID)
    }

    @MainActor
    @Test("安裝主機服務是 sheet:開啟不動 path,關閉回原頁(P12、#1264)")
    func hostServiceInstallIsASheet() {
        let flow = SettingsFlow()
        flow.path = [.host(.host(Self.hostID)), .hostService(Self.hostID)]
        flow.presentHostServiceInstall(of: Self.hostID, canInstall: true)
        #expect(flow.hostServiceInstallHost == Self.hostID)
        #expect(flow.path == [.host(.host(Self.hostID)), .hostService(Self.hostID)])
        flow.hostServiceInstallHost = nil
        #expect(flow.path.count == 2)
    }

    @MainActor
    @Test("沒有安裝器就不開安裝 sheet(不留空白 sheet)")
    func noInstallerNoSheet() {
        let flow = SettingsFlow()
        flow.presentHostServiceInstall(of: Self.hostID, canInstall: false)
        #expect(flow.hostServiceInstallHost == nil)
    }

    @MainActor
    @Test("舊主機自動詢問分流:SSH 送出打斷(由最上層出口開安裝 sheet)、path 不動;HTTPS 到主機服務頁並只展開一次「怎麼更新」")
    func upgradePromptRouting() {
        let ssh = SettingsFlow()
        ssh.path = [.host(.host(Self.hostID))]
        ssh.openUpgradePrompt(.install, hostID: Self.hostID)
        #expect(ssh.upgradePromptHost == Self.hostID)
        #expect(ssh.hostServiceInstallHost == nil, "自動詢問不自己掛 sheet")
        #expect(ssh.path == [.host(.host(Self.hostID))])
        #expect(!ssh.consumeUpdateInstructionsExpansion(for: Self.hostID))

        let https = SettingsFlow()
        https.path = [.host(.host(Self.hostID))]
        https.openUpgradePrompt(.updateInstructions, hostID: Self.hostID)
        #expect(https.hostServiceInstallHost == nil)
        #expect(https.path == [.host(.host(Self.hostID)), .hostService(Self.hostID)])
        #expect(https.consumeUpdateInstructionsExpansion(for: Self.hostID), "第一次進頁展開")
        #expect(!https.consumeUpdateInstructionsExpansion(for: Self.hostID), "再回來不重展開")

        let inApp = SettingsFlow()
        inApp.path = [.host(.host(Self.hostID))]
        inApp.openUpgradePrompt(.updateInApp, hostID: Self.hostID)
        #expect(inApp.path == [.host(.host(Self.hostID)), .hostService(Self.hostID)])
        #expect(!inApp.consumeUpdateInstructionsExpansion(for: Self.hostID), "有更新鈕就不展開手動指令")
    }

    @MainActor
    @Test("外部導覽收掉所有 sheet:安裝主機服務與登入也收(P12、P10)")
    func closeModalsClosesEverySheet() {
        let flow = SettingsFlow()
        flow.hostServiceInstallHost = Self.hostID
        flow.isSignInPresented = true
        flow.pairingHost = Self.hostID
        flow.closeModals()
        #expect(flow.hostServiceInstallHost == nil)
        #expect(!flow.isSignInPresented)
        #expect(flow.pairingHost == nil)
    }

    @Test("帳號相關路由不帶主機(在設定瀏覽主機不受影響)")
    func accountRoutesCarryNoHost() {
        for route in [SettingsRoute.account, .plus, .pushDevices, .signInAndDevices] {
            #expect(route.hostID == nil)
            #expect(route.hostSelection == nil)
        }
    }

    @Test("沒有任何設定路由隱藏 tab bar:登入 Shell 改全螢幕呈現,例外已取消(#1266)")
    func noSettingsRouteHidesTabBar() throws {
        let route = try SourceScan.file("SettingsRoute.swift")
        #expect(!route.contains("HidesTabBarOnPush"), "SettingsRoute 不再有隱藏 tab bar 的例外")
        #expect(!route.contains("case loginShell"), "登入 Shell 不是路徑上的一頁")
        #expect(!(try SourceScan.file("SettingsTab.swift")).contains("tabBarHidden"), "設定堆疊不再隱藏 tab bar")
    }

    @Test("路由帶的主機 id")
    func hostIDs() {
        #expect(SettingsRoute.host(.host(Self.hostID)).hostID == Self.hostID)
        #expect(SettingsRoute.connectionMethods(Self.hostID).hostID == Self.hostID)
        #expect(SettingsRoute.notifications(.host(Self.hostID)).hostID == Self.hostID)
        #expect(SettingsRoute.notifications(.demo).hostID == nil)
        #expect(SettingsRoute.host(.demo).hostID == nil)
        #expect(SettingsRoute.addHost.hostID == nil)
    }

    @MainActor
    @Test("編輯單組連線屬於那台主機;返回一層回連線方式頁,連線被移除時退回(#1375)")
    func connectionEditRoute() {
        let connection = ConnectionID(UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!)
        let host = HostSelection.host(Self.hostID)
        let route = SettingsRoute.connectionEdit(Self.hostID, connection)
        #expect(route.hostID == Self.hostID)

        let flow = SettingsFlow()
        flow.path = [.host(host), .connectionMethods(Self.hostID), route]
        flow.finish(route)
        #expect(flow.path == [.host(host), .connectionMethods(Self.hostID)])

        // 那一組還在:不動。
        flow.path = [.host(host), .connectionMethods(Self.hostID), route]
        flow.pruneMissingConnections(existing: [Self.hostID: [connection]])
        #expect(flow.path.count == 3)
        // 那一組不在了:退回連線方式頁。
        flow.pruneMissingConnections(existing: [Self.hostID: []])
        #expect(flow.path == [.host(host), .connectionMethods(Self.hostID)])
        // 刪除連線時移除已先把這一頁退回,刪除按鈕接著說「做完了」:不再多退一層。
        flow.finish(route)
        #expect(flow.path == [.host(host), .connectionMethods(Self.hostID)])
        // 主機不在了:整條退回。
        flow.path = [.host(host), .connectionMethods(Self.hostID), route]
        flow.pruneMissingHosts(existing: [])
        #expect(flow.path.isEmpty)
    }
}
