import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 設定 tab 的單一路徑模型(#851、ADR-0025):返回由 path 決定(沒有 parent／title),只有登入 Shell 隱藏 tab bar。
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
            "pairGuide": .pairGuide(id),
            "connectionMethods": .connectionMethods(id),
            "share": .share(id),
            "loginShell": .loginShell(.host(id)),
            "allUsage": .allUsage,
            "account": .account,
            "plus": .plus,
            "pushDevices": .pushDevices,
            "signInMethods": .signInMethods,
            "signInDevices": .signInDevices,
            "notifications": .notifications(.host(id)),
            "agents": .agents(.host(id)),
            "hostService": .hostService(id),
            "hostName": .hostName(id),
            "appearance": .appearance(id),
            "advanced": .advanced(id),
            "generalNotifications": .generalNotifications,
            "liveActivity": .liveActivity,
            "generalAppearance": .generalAppearance,
            "chatAndInput": .chatAndInput,
            "appLock": .appLock,
            "demoMode": .demoMode,
            "support": .support,
            "about": .about,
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
            [.host(host), .agents(host)],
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
            SettingsRoute.generalNotifications, .liveActivity, .generalAppearance, .chatAndInput, .appLock, .demoMode, .support, .about,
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
        flow.presentHostServiceInstall(of: Self.hostID)
        #expect(flow.hostServiceInstallHost == Self.hostID)
        #expect(flow.path == [.host(.host(Self.hostID)), .hostService(Self.hostID)])
        flow.hostServiceInstallHost = nil
        #expect(flow.path.count == 2)
    }

    @Test("帳號相關路由不帶主機(在設定瀏覽主機不受影響)")
    func accountRoutesCarryNoHost() {
        for route in [SettingsRoute.account, .plus, .pushDevices, .signInMethods, .signInDevices] {
            #expect(route.hostID == nil)
            #expect(route.hostSelection == nil)
        }
    }

    @Test("只有登入 Shell 隱藏 tab bar")
    func onlyLoginShellHidesTabBar() {
        for (name, route) in Self.samples {
            #expect(route.hidesTabBar == (name == "loginShell"), "\(name)")
        }
        #expect([SettingsRoute.loginShell(.host(Self.hostID))].hidesTabBar)
        #expect(![SettingsRoute.host(.host(Self.hostID)), .share(Self.hostID), .addHost].hidesTabBar)
    }

    @Test("路由帶的主機 id")
    func hostIDs() {
        #expect(SettingsRoute.host(.host(Self.hostID)).hostID == Self.hostID)
        #expect(SettingsRoute.connectionMethods(Self.hostID).hostID == Self.hostID)
        #expect(SettingsRoute.loginShell(.host(Self.hostID)).hostID == Self.hostID)
        #expect(SettingsRoute.notifications(.host(Self.hostID)).hostID == Self.hostID)
        #expect(SettingsRoute.agents(.host(Self.hostID)).hostID == Self.hostID)
        #expect(SettingsRoute.agents(.demo).hostID == nil)
        #expect(SettingsRoute.host(.demo).hostID == nil)
        #expect(SettingsRoute.loginShell(.demo).hostID == nil)
        #expect(SettingsRoute.addHost.hostID == nil)
    }
}
