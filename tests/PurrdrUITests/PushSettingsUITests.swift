import XCTest

/// 主機通知(#29、#246;#742 起只在主機 tab 的主機首頁,帳號與設定裡沒有)。UI 測試不連網路：`-uiTestingPlusMember` 以假後台的已開通會員啟動，
/// 通知權限當作已允許;`-seedHost` 的主機以 Demo 主機回應，外掛安裝只在記憶體。
/// 測試通知成功的結果在 `HostMenuUITests`,旗標 `-uiTestingPushTestFails` 的失敗結果在這裡。
final class PushSettingsUITests: XCTestCase {
    static let seededHost = "5EED0000-0000-4000-8000-000000000001"
    static let unreachableHost = "5EED0000-0000-4000-8000-000000000002"
    static let httpsHost = "5EED0000-0000-4000-8000-000000000003"

    override func setUp() {
        continueAfterFailure = false
    }

    /// 通知種類照後台的清單畫(ADR-0016、#705):名稱與說明來自後台,「每日上限已達」可以開關,
    /// 只給 HTTPS 的種類在 SSH 主機上停用並說明原因。種類是通知子頁裡的勾選列,不用展開。
    @MainActor
    func testKindSwitchesFollowBackendCatalog() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember, .seedHost])
        app.openHostDetail()
        app.openHostNotifications()

        let toggle = app.switches["hosts.notifications.toggle"]
        XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 10, timeout: 10), "通知子頁沒有主機通知開關")
        toggle.tapSwitchControl()
        let install = app.alerts.buttons["settings.push.install"].firstMatch
        XCTAssertTrue(install.waitUntilExists(timeout: 10), "沒有先確認安裝外掛")
        install.tap()
        toggle.expectValue("Notifications On")

        let kinds = app.element("hosts.notifications.kinds")
        XCTAssertTrue(app.scrollIntoView(kinds, search: .down, limit: 6, timeout: 5), "開啟後沒有通知種類")
        let daily = app.switches["hosts.push.\(Self.seededHost).kind.daily_limit_reached"]
        XCTAssertTrue(app.scrollIntoView(daily, search: .down, limit: 6, timeout: 10), "清單裡的「每日上限已達」沒有開關")
        XCTAssertTrue(daily.isEnabled)
        // 新配對預設收清單預設開、這台主機能用的種類
        daily.expectValue("1")
        let queue = app.switches["hosts.push.\(Self.seededHost).kind.queue_paused"]
        XCTAssertTrue(app.scrollIntoView(queue, search: .down, limit: 4, timeout: 5), "只給 HTTPS 的種類沒有列出")
        XCTAssertTrue(queue.isEnabled, "SSH 主機也經主機服務,只給 HTTPS 的種類應該可以開(#932)")
        XCTAssertFalse(app.element("hosts.push.\(Self.seededHost).kind.queue_paused.reason").exists, "可以開的種類不該有停用說明")

        // 列有多行文字:列本身的中心點到的是說明文字、不會切換。點列裡真正的開關元素(不用座標)。
        let control = daily.switches.firstMatch
        XCTAssertTrue(control.exists, "種類開關的列裡沒有開關元素")
        control.tap()
        daily.expectValue("0")
        XCTAssertTrue(app.switches["hosts.push.\(Self.seededHost).kind.blocked"].isEnabled)

        // 通知帶內容(#961):預設關;打開前先確認,取消維持關;確認後開,再關回去。
        let preview = app.switches["hosts.notifications.preview"]
        XCTAssertTrue(app.scrollIntoView(preview, search: .down, limit: 10, timeout: 10), "沒有「通知帶內容」開關")
        preview.expectValue("Message Preview Off")
        preview.tapSwitchControl()
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitUntilExists(timeout: 10), "打開通知帶內容前沒有確認")
        cancel.tap()
        preview.expectValue("Message Preview Off")
        preview.tapSwitchControl()
        let confirm = app.alerts.buttons["hosts.notifications.preview.confirm"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 10), "確認對話框沒有「Turn On」")
        confirm.tap()
        preview.expectValue("Message Preview On")
        preview.tapSwitchControl()
        preview.expectValue("Message Preview Off")
    }

    /// 測試通知失敗時,原因顯示在通知子頁的列上,不彈 alert。
    @MainActor
    func testTestNotificationFailureShowsOnPage() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember, .seedHost, .uiTestingPushTestFails])
        app.openHostDetail()
        app.openHostNotifications()
        let toggle = app.switches["hosts.notifications.toggle"]
        XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 10, timeout: 10), "通知子頁沒有主機通知開關")
        toggle.tapSwitchControl()
        let install = app.alerts.buttons["settings.push.install"].firstMatch
        XCTAssertTrue(install.waitUntilExists(timeout: 10), "沒有先確認安裝外掛")
        install.tap()
        toggle.expectValue("Notifications On")

        let test = app.buttons["hosts.push.\(Self.seededHost).test"].firstMatch
        XCTAssertTrue(app.scrollIntoView(test, search: .down, limit: 6, timeout: 10), "開啟後沒有「Send Test Notification」")
        test.tap()
        XCTAssertTrue(app.element("hosts.push.\(Self.seededHost).test.result").waitUntilExists(timeout: 10), "測試通知沒有頁內結果")
        XCTAssertFalse(app.alerts.firstMatch.exists, "測試通知結果不該彈 alert")
    }
}
