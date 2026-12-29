import Foundation
@testable import PurrdrFeatures
import Testing

/// 設定頁面樹快照守門(spec #1260、票 #1272):列出所有可到達的設定頁與深度(設定根頁 = 第 1 層)。
///
/// 新增、搬動或刪除路由而沒更新這份快照就紅燈——頁面數與層級的改動要有人明確確認,不會悄悄長出新的一層。
/// 資料來源是 `SettingsRouteDepthTests.all`(靜態推入鏈加實際驅動 `SettingsFlow` 的入口)。
@Suite("設定頁面樹快照守門")
struct SettingsPageTreeSnapshotTests {
    /// 第 2 層:設定根頁直接推入的頁面。
    static let layer2: [String] = [
        "about", "account", "addHost", "allUsage", "demoMode", "host", "importFailed",
        "importGuide", "liveActivity", "offlineContent", "relayImport", "relayServices", "support",
    ]

    /// 第 3 層:最深一層(`.viaXxx`、`.fromXxx` 是同一頁的另一個入口,不另算一頁)。
    static let layer3: [String] = [
        "ade", "connectionMethods", "herdrUpdate", "host.fromUsage", "hostService", "licenses", "nameAndAppearance",
        "notifications", "notifications.viaOpenPairing", "notifications.viaRequestSignIn", "plus",
        "plus.viaOpenPlus", "pushDevices", "relayUsage", "signInAndDevices",
    ]

    /// 第 4 層(ADR-0025 補遺,#1375):連線方式頁推入的單組連線編輯。
    static let layer4: [String] = ["connectionEdit"]

    @MainActor
    static func names(atDepth depth: Int) -> [String] {
        SettingsRouteDepthTests.all.filter { SettingsRouteDepthTests.depth($0.path) == depth }.map(\.name).sorted()
    }

    @MainActor
    @Test("第 2 層頁面與快照一致")
    func layer2MatchesSnapshot() {
        #expect(Self.names(atDepth: 2) == Self.layer2)
    }

    @MainActor
    @Test("第 3 層頁面與快照一致")
    func layer3MatchesSnapshot() {
        #expect(Self.names(atDepth: 3) == Self.layer3)
    }

    @MainActor
    @Test("第 4 層頁面與快照一致")
    func layer4MatchesSnapshot() {
        #expect(Self.names(atDepth: 4) == Self.layer4)
    }

    @MainActor
    @Test("快照沒有孤兒、可到達表沒有漏列")
    func snapshotCoversEveryReachableEntry() {
        let snapshot = Set(Self.layer2 + Self.layer3 + Self.layer4)
        let actual = Set(SettingsRouteDepthTests.all.map(\.name))
        #expect(snapshot == actual)
    }
}
