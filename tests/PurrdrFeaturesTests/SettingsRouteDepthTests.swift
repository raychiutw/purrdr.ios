import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 設定 tab 深度守門(spec #1260、票 #1261、ADR-0025 修訂):設定根頁是第 1 層,任何可到達的頁面深度 ≤ 4(ADR-0025 補遺:連線編輯頁放寬為第 4 層)。
///
/// 做法:`reachable` 列出每個路由「實際最深的 push 鏈」(與 `NavigationLink(value:)` 的來源一致),
/// 深度 = path 長度 + 1。目前還有超過 4 層的路由,先登記在 `pendingMigration`(標註由哪張票移除);
/// 新增路由超過 4 層、或清單裡的路由已經 ≤ 3 層卻沒從清單拿掉,都會紅燈。
///
/// **限制**:`reachable` 的靜態鏈是手寫的(對照 `NavigationLink(value:)` 的來源),看不到「在當前 path 後面 append」的入口;
/// 那類入口(`requestSignIn()`、`openPlus`、`openPairing`)改由 `SettingsFlow` 實際驅動後取得路徑(`driven`),比手寫貼近實際。
/// 新增入口時兩邊都要想:靜態鏈漏了就守不到。
@Suite("設定路徑深度守門")
struct SettingsRouteDepthTests {
    static let maxDepth = 4
    static let id = SettingsRouteTests.hostID
    static var host: HostSelection { .host(id) }
    static let connection = ConnectionID(UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!)

    /// 名稱的第一段必須是 `SettingsRoute` 的 case 名(`everyRouteHasReachablePath` 對照),後面是同一個 case 的不同鏈。
    static var reachable: [(name: String, path: [SettingsRoute])] {
        let h = host
        return [
            ("host", [.host(h)]),
            ("addHost", [.addHost]),
            ("importGuide", [.importGuide(SettingsRouteTests.importURL)]),
            ("relayImport", [.relayImport(SettingsRouteTests.importURL)]),
            ("importFailed", [.importFailed]),
            ("connectionMethods", [.host(h), .connectionMethods(id)]),
            ("connectionEdit", [.host(h), .connectionMethods(id), .connectionEdit(id, SettingsRouteDepthTests.connection)]),
            ("allUsage", [.allUsage]),
            ("host.fromUsage", [.allUsage, .host(h)]),
            ("account", [.account]),
            ("plus", [.account, .plus]),
            ("pushDevices", [.account, .pushDevices]),
            ("signInAndDevices", [.account, .signInAndDevices]),
            ("notifications", [.host(h), .notifications(h)]),
            ("hostService", [.host(h), .hostService(id)]),
            ("nameAndAppearance", [.host(h), .nameAndAppearance(id)]),
            ("herdrUpdate", [.host(h), .herdrUpdate(id)]),
            ("ade", [.host(h), .ade(h, "nimbus")]),
            ("liveActivity", [.liveActivity]),
            ("relayServices", [.relayServices]),
            ("offlineContent", [.offlineContent]),
            ("relayUsage", [.relayServices, .relayUsage(id)]),
            ("demoMode", [.demoMode]),
            ("support", [.support]),
            ("about", [.about]),
            ("licenses", [.about, .licenses]),
        ]
    }

    /// 待遷移允許清單:現況超過 4 層的路由 → 由哪張後續票移除。移除時整列刪掉;清單只減不增。
    /// P18(#1266)已完成:通知只剩主機頁入口、外觀與 App 鎖就地化、登入方式與裝置併頁、登入 Shell 全螢幕(不在路徑上)、
    /// 分享與配對引導改 sheet(不在路徑上)。它們本來就沒有超過 4 層的路由,所以沒有項目要從這份清單移除。
    /// 現況已清空(P19、#1272):`emptyPendingListStillGuards` 確認清單是空的,而且守門會真的擋住超過 4 層的路由。
    static let pendingMigration: [String: String] = [:]

    /// 直接驅動 `SettingsFlow` 得到的路徑(append 型入口):從主機通知子頁要求登入(開 sheet、路徑不動,#1263),
    /// 與 `purrdr://plus`(已登入 [帳號, Plus])。
    @MainActor
    static var driven: [(name: String, path: [SettingsRoute])] {
        let h = host
        let signIn = SettingsFlow()
        signIn.path = [.host(h), .notifications(h)]
        signIn.requestSignIn()
        let plus = SettingsFlow()
        plus.openPlus(signedOut: false)
        let pairing = SettingsFlow()
        pairing.path = [.host(h), .notifications(h)]
        pairing.openPairing(of: id)  // sheet:路徑不動
        return [
            ("notifications.viaRequestSignIn", signIn.path),
            ("plus.viaOpenPlus", plus.path),
            ("notifications.viaOpenPairing", pairing.path),
        ]
    }

    @MainActor
    static var all: [(name: String, path: [SettingsRoute])] { reachable + driven }

    /// 守門判斷:清單以外深度超過上限的路由名稱。
    static func violations(in entries: [(name: String, path: [SettingsRoute])]) -> [String] {
        entries.filter { pendingMigration[$0.name] == nil && depth($0.path) > maxDepth }.map(\.name)
    }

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
    @Test("設定深度 ≤ 4(待遷移清單以外一律不得超過)")
    func depthAtMostFour() {
        let bad = Self.violations(in: Self.all)
        #expect(bad.isEmpty, "超過 \(Self.maxDepth) 層的路由:\(bad)")
    }

    @MainActor
    @Test("待遷移清單已清空;任何超過 4 層的路徑都會被守門判為違規")
    func emptyPendingListStillGuards() {
        #expect(Self.pendingMigration.isEmpty, "待遷移清單只減不增,P19 起應為空:\(Self.pendingMigration.keys)")
        // 假想的第 5 層路由:守門(`violations`)必須認它違規,而且清單是空的所以沒有豁免。
        let fake: [(name: String, path: [SettingsRoute])] = [("fake.tooDeep", [.host(Self.host), .connectionMethods(Self.id), .about, .licenses, .about])]
        #expect(Self.violations(in: fake) == ["fake.tooDeep"])
    }

    @MainActor
    @Test("待遷移清單只列真的超過 4 層的路由(遷移完成後要從清單移除)")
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
