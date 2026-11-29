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
            address: nil, showsUsage: true, showsHostService: showsHostService, showsLoginShell: showsLoginShell, canShare: canShare,
            hasHostSettings: hasHostSettings, isSaved: isSaved)
    }

    @Test("已連線的 SSH 主機:區塊由常用到低頻,移除主機在最底")
    func sshHostOrder() {
        #expect(
            HostHomeLayout.sections(for: Self.overview(), hasSync: true)
                == [.status, .usage, .notifications, .agents, .tools, .host, .sync, .remove])
    }

    @Test("已配對的 HTTPS 主機多一個主機服務區,在工具與主機之間;沒有登入 Shell")
    func httpsHostOrder() {
        let https = Self.overview(connection: .https, showsHostService: true, showsLoginShell: false)
        #expect(HostHomeLayout.sections(for: https) == [.status, .usage, .notifications, .agents, .tools, .hostService, .host, .remove])
    }

    @Test("沒有登入 Shell 也不能分享時整個工具區不出現")
    func toolsHiddenWhenEmpty() {
        let none = Self.overview(showsLoginShell: false, canShare: false)
        #expect(!HostHomeLayout.sections(for: none).contains(.tools))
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

    @Test("範例主機:只有狀態、用量、登入 Shell、加入自己的主機與移除範例")
    func demoHost() {
        let demo = Self.overview(status: .demo, connection: nil, canShare: false, isSaved: false)
        #expect(HostHomeLayout.sections(for: demo) == [.status, .usage, .tools, .demoAdd, .demoRemove])
    }

    @Test("最深 2 階:首頁是第 1 階,所有子頁都是第 2 階")
    func deepestPageIsSecondLevel() {
        #expect(HostPageKind.home.depth == 1)
        #expect(HostPageKind.allCases.map(\.depth).max() == 2)
        for kind in HostPageKind.allCases where kind != .home {
            #expect(kind.depth == 2, "\(kind) 不是第 2 階")
        }
    }

    @Test("每個路由都對應一種頁面,連線設定是第 2 階")
    func routesMapToPages() {
        let id = UUID()
        #expect(HostRoute.connectionSettings(id).page == .connectionSettings)
        #expect(HostRoute.loginShell.page == .loginShell)
        #expect(HostRoute.share(id).page == .share)
        #expect(HostRoute.hostServiceUpdate(id).page == .hostServiceUpdate)
        #expect(HostRoute.add.page == .addGuide)
        #expect(HostRoute.connectionSettings(id).page.depth == 2)
    }

    @Test("通知與主機同步:只有明確沒登入才要求登入帳號(讀取中、已登入都不要求)")
    func accountRequirement() {
        for feature in [HostAccountFeature.notifications, .hostSync] {
            #expect(HostAccountRequirement.needsSignIn(feature, phase: .signedOut))
            #expect(!HostAccountRequirement.needsSignIn(feature, phase: .unknown))
            #expect(!HostAccountRequirement.needsSignIn(feature, phase: .signedIn(Self.member)))
        }
    }

    static let member = Member(id: "m1", identities: [])
}
