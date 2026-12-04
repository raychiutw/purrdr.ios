import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 設定 tab 的單一路徑模型(#851、ADR-0025):每個路由有標題與父路由,只有登入 Shell 隱藏 tab bar。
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
            "importFailed": .importFailed,
            "pairGuide": .pairGuide(id),
            "connectionSettings": .connectionSettings(id),
            "share": .share(id),
            "hostServiceUpdate": .hostServiceUpdate(id),
            "hostServiceInstall": .hostServiceInstall(id),
            "loginShell": .loginShell(.host(id)),
            "allUsage": .allUsage,
            "notifications": .notifications(.host(id)),
            "agents": .agents(.host(id)),
            "agent": .agent(.host(id), .codex),
            "hostService": .hostService(id),
            "pairedDevices": .pairedDevices(id),
            "hostName": .hostName(id),
            "appearance": .appearance(id),
            "advanced": .advanced(id),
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

    @Test("每個路由都有標題,而且沿著父路由一定走回設定根頁")
    func everyRouteHasTitleAndReachesRoot() {
        for (name, route) in Self.samples {
            switch route.title {
            case .text(let text): #expect(!text.isEmpty, "\(name) 沒有標題")
            case .hostName, .agentName: break
            }
            var cursor: SettingsRoute? = route
            var steps = 0
            while let current = cursor, steps < 10 {
                cursor = current.parent
                steps += 1
            }
            #expect(cursor == nil, "\(name) 的父路由沒有走回根頁")
        }
    }

    @Test("主機詳細頁的標題是主機名稱,父頁是設定根頁")
    func hostDetailTitleIsHostName() {
        let route = SettingsRoute.host(.host(Self.hostID))
        #expect(route.title == .hostName(.host(Self.hostID)))
        #expect(route.parent == nil)
    }

    @Test("子頁標題等於父頁那一列的文字")
    func titleMatchesParentRow() {
        let expected: [(SettingsRoute, String)] = [
            (.connectionSettings(Self.hostID), "Connection Settings"),
            (.share(Self.hostID), "Share…"),
            (.loginShell(.host(Self.hostID)), "Login Shell"),
            (.hostServiceUpdate(Self.hostID), "How to Update the Host Service"),
            (.hostServiceInstall(Self.hostID), "Install or Update the Host Service"),
            (.allUsage, "Usage on All Hosts"),
            (.addHost, "Add Host"),
            (.notifications(.host(Self.hostID)), "Notifications"),
            (.agents(.host(Self.hostID)), "Agent"),
            (.hostService(Self.hostID), "Host Service"),
            (.pairedDevices(Self.hostID), "Paired Devices"),
            (.hostName(Self.hostID), "Name"),
            (.appearance(Self.hostID), "Appearance"),
            (.advanced(Self.hostID), "Advanced"),
        ]
        for (route, text) in expected {
            #expect(route.title == .text(text))
        }
    }

    @Test("Agent 頁的標題是 Agent 名稱,父頁是 Agent 列表")
    func agentTitleIsAgentName() {
        let route = SettingsRoute.agent(.host(Self.hostID), .codex)
        #expect(route.title == .agentName(.codex))
        #expect(route.parent == .agents(.host(Self.hostID)))
    }

    @Test("設定 › 主機 › Agent › 某種 Agent 是四層,返回逐層走回根頁")
    func agentIsFourLevelsDeep() {
        var depth = 0
        var cursor: SettingsRoute? = .agent(.host(Self.hostID), .codex)
        var chain: [SettingsRoute] = []
        while let current = cursor {
            chain.append(current)
            depth += 1
            cursor = current.parent
        }
        #expect(chain == [.agent(.host(Self.hostID), .codex), .agents(.host(Self.hostID)), .host(.host(Self.hostID))])
        #expect(depth + 1 == 4)
    }

    @Test("主機的子頁父頁是那台主機的詳細頁;用量與新增主機直接在設定底下")
    func parents() {
        let host = SettingsRoute.host(.host(Self.hostID))
        for route in [
            SettingsRoute.connectionSettings(Self.hostID), .share(Self.hostID), .loginShell(.host(Self.hostID)),
            .hostServiceUpdate(Self.hostID), .hostServiceInstall(Self.hostID), .pairGuide(Self.hostID),
            .notifications(.host(Self.hostID)), .agents(.host(Self.hostID)), .hostService(Self.hostID),
            .hostName(Self.hostID), .appearance(Self.hostID), .advanced(Self.hostID),
        ] {
            #expect(route.parent == host)
        }
        for route in [SettingsRoute.allUsage, .addHost, .importGuide(Self.importURL), .importFailed] {
            #expect(route.parent == nil)
        }
    }

    @Test("已配對裝置是主機服務底下的下一層清單頁")
    func pairedDevicesIsChildOfHostService() {
        let route = SettingsRoute.pairedDevices(Self.hostID)
        #expect(route.parent == .hostService(Self.hostID))
        #expect(route.hostID == Self.hostID)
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
        #expect(SettingsRoute.connectionSettings(Self.hostID).hostID == Self.hostID)
        #expect(SettingsRoute.loginShell(.host(Self.hostID)).hostID == Self.hostID)
        #expect(SettingsRoute.notifications(.host(Self.hostID)).hostID == Self.hostID)
        #expect(SettingsRoute.agent(.host(Self.hostID), .codex).hostID == Self.hostID)
        #expect(SettingsRoute.agents(.demo).hostID == nil)
        #expect(SettingsRoute.host(.demo).hostID == nil)
        #expect(SettingsRoute.loginShell(.demo).hostID == nil)
        #expect(SettingsRoute.addHost.hostID == nil)
    }
}
