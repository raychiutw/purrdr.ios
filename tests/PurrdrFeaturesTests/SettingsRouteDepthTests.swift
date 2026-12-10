import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 設定 tab 深度守門(spec #1260、票 #1261、ADR-0025 修訂):設定根頁是第 1 層,任何可到達的頁面深度 ≤ 3。
///
/// 做法:`reachable` 列出每個路由「實際最深的 push 鏈」(與 `NavigationLink(value:)` 的來源一致),
/// 深度 = path 長度 + 1。目前還有超過 3 層的路由,先登記在 `pendingMigration`(標註由哪張票移除);
/// 新增路由超過 3 層、或清單裡的路由已經 ≤ 3 層卻沒從清單拿掉,都會紅燈。
///
/// **限制**:`reachable` 的靜態鏈是手寫的(對照 `NavigationLink(value:)` 的來源),看不到「在當前 path 後面 append」的入口;
/// 那類入口(`requestSignIn()`、`openPlus` 的 append)改由 `SettingsFlow` 實際驅動後取得路徑(`driven`),比手寫貼近實際。
/// 新增入口時兩邊都要想:靜態鏈漏了就守不到。
@Suite("設定路徑深度守門")
struct SettingsRouteDepthTests {
    static let maxDepth = 3
    static let id = SettingsRouteTests.hostID
    static var host: HostSelection { .host(id) }

    /// 名稱的第一段必須是 `SettingsRoute` 的 case 名(`everyRouteHasReachablePath` 對照),後面是同一個 case 的不同鏈。
    static var reachable: [(name: String, path: [SettingsRoute])] {
        let h = host
        return [
            ("host", [.host(h)]),
            ("addHost", [.addHost]),
            ("importGuide", [.importGuide(SettingsRouteTests.importURL)]),
            ("relayImport", [.relayImport(SettingsRouteTests.importURL)]),
            ("importFailed", [.importFailed]),
            ("pairGuide", [.host(h), .pairGuide(id)]),
            ("connectionSettings", [.host(h), .connectionSettings(id)]),
            ("share", [.host(h), .share(id)]),
            ("hostServiceUpdate", [.host(h), .hostService(id), .hostServiceUpdate(id)]),
            ("hostServiceInstall", [.host(h), .hostService(id), .hostServiceInstall(id)]),
            ("loginShell", [.host(h), .loginShell(h)]),
            ("allUsage", [.allUsage]),
            ("account", [.account]),
            ("plus", [.account, .plus]),
            ("pushDevices", [.account, .pushDevices]),
            ("signInMethods", [.account, .signInMethods]),
            ("signInDevices", [.account, .signInDevices]),
            ("accountEntry.signIn", [.account, .accountEntry(.signIn)]),
            ("accountEntry.join", [.account, .accountEntry(.join)]),
            ("accountEntry.joinStep.activatePlus", [.account, .accountEntry(.join), .accountEntry(.joinStep(.activatePlus))]),
            (
                "accountEntry.joinStep.turnOnNotifications",
                [.account, .accountEntry(.join), .accountEntry(.joinStep(.activatePlus)), .accountEntry(.joinStep(.turnOnNotifications))]
            ),
            (
                "accountEntry.joinStep.finished",
                [
                    .account, .accountEntry(.join), .accountEntry(.joinStep(.activatePlus)),
                    .accountEntry(.joinStep(.turnOnNotifications)), .accountEntry(.joinStep(.finished)),
                ]
            ),
            ("notifications", [.host(h), .notifications(h)]),
            ("agents", [.host(h), .agents(h)]),
            ("agent", [.host(h), .agents(h), .agent(h, .codex)]),
            ("hostService", [.host(h), .hostService(id)]),
            ("pairedDevices", [.host(h), .hostService(id), .pairedDevices(id)]),
            ("hostName", [.host(h), .hostName(id)]),
            ("appearance", [.host(h), .appearance(id)]),
            ("advanced", [.host(h), .advanced(id)]),
            ("generalNotifications", [.generalNotifications]),
            ("liveActivity", [.liveActivity]),
            ("generalAppearance", [.generalAppearance]),
            ("chatAndInput", [.chatAndInput]),
            ("appLock", [.appLock]),
            ("demoMode", [.demoMode]),
            ("support", [.support]),
            ("about", [.about]),
        ]
    }

    /// 待遷移允許清單:現況超過 3 層的路由 → 由哪張後續票移除。移除時整列刪掉;清單只減不增。
    /// P18(通知收斂)目前沒有超過 3 層的路由,只是移除重複入口;若它之後改了路徑也在這裡登記。
    /// 另:`SettingsRouteTests.onlyLoginShellHidesTabBar`(斷言只有登入 Shell 隱藏 tab bar)隨「登入 Shell 全螢幕」改,歸 **P18(#1266)**,
    /// 與登入方式／已登入裝置併頁同一張票;它不影響深度,所以不在這份清單。
    static let pendingMigration: [String: String] = [
        // P10(#1263):登入／加入改 sheet,加入流程各步驟不再是 push;requestSignIn 的 append 型入口也一併消失。
        "account.viaRequestSignIn": "P10",
        "accountEntry.viaRequestSignIn.signIn": "P10",
        "plus.viaRequestSignIn": "P10",
        "accountEntry.joinStep.activatePlus": "P10",
        "accountEntry.joinStep.turnOnNotifications": "P10",
        "accountEntry.joinStep.finished": "P10",
        // P11(#1265):Agent 詳細頁併進 Agent 頁(就地展開)。
        "agent": "P11",
        // P12(#1264):主機服務頁重整(更新說明、安裝改 sheet,已配對裝置併進主機服務頁)。
        "hostServiceUpdate": "P12",
        "hostServiceInstall": "P12",
        "pairedDevices": "P12",
    ]

    /// 直接驅動 `SettingsFlow` 得到的路徑(從主機通知子頁要求登入、再開 Plus 等 append 型入口)。
    @MainActor
    static var driven: [(name: String, path: [SettingsRoute])] {
        let h = host
        let signIn = SettingsFlow()
        signIn.path = [.host(h), .notifications(h)]
        signIn.requestSignIn()
        var plus = signIn.path
        plus.append(.plus)  // SettingsTab 的 openPlus: flow.path.append(.plus)
        return [
            ("account.viaRequestSignIn", signIn.path),
            ("accountEntry.viaRequestSignIn.signIn", signIn.path + [.accountEntry(.signIn)]),
            ("plus.viaRequestSignIn", plus),
        ]
    }

    @MainActor
    static var all: [(name: String, path: [SettingsRoute])] { reachable + driven }

    static func depth(_ path: [SettingsRoute]) -> Int { path.count + 1 }

    @Test("每個路由都有登記可到達的路徑(新增路由要同步加)")
    func everyRouteHasReachablePath() {
        let covered = Set(Self.reachable.map { $0.name.split(separator: ".").first.map(String.init) ?? $0.name })
        #expect(covered == Set(SettingsRouteTests.samples.keys), "SettingsRoute 的路由與深度表不一致")
    }

    @MainActor
    @Test("登記的路徑不為空、名稱不重複")
    func reachableEntriesAreWellFormed() {
        let names = Self.all.map(\.name)
        #expect(Set(names).count == names.count)
        for entry in Self.all { #expect(!entry.path.isEmpty, "\(entry.name)") }
    }

    @MainActor
    @Test("設定深度 ≤ 3(待遷移清單以外一律不得超過)")
    func depthAtMostThree() {
        for entry in Self.all where Self.pendingMigration[entry.name] == nil {
            #expect(Self.depth(entry.path) <= Self.maxDepth, "\(entry.name) 深度 \(Self.depth(entry.path)) 超過 \(Self.maxDepth)")
        }
    }

    @MainActor
    @Test("待遷移清單只列真的超過 3 層的路由(遷移完成後要從清單移除)")
    func pendingMigrationIsNotStale() {
        let byName = Dictionary(uniqueKeysWithValues: Self.all.map { ($0.name, $0.path) })
        for (name, ticket) in Self.pendingMigration {
            guard let path = byName[name] else {
                Issue.record("待遷移清單的 \(name)(\(ticket))不在可到達路徑表")
                continue
            }
            #expect(Self.depth(path) > Self.maxDepth, "\(name) 已經 ≤ \(Self.maxDepth) 層,請從待遷移清單移除(\(ticket))")
        }
    }
}
