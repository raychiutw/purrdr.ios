import XCTest

/// 已配對裝置清單頁(#291、#855):HTTPS 主機的「主機服務 › 已配對裝置」。UI 測試替身:這支 iPhone 與另一支唯讀的 iPad。
/// (原本與 Send When Done 併在同一個測試;做完再送的入口已從「⋯」選單移除,#1193,所以只留已配對裝置的部分。)
final class PairedDevicesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testPairedDevicesRevokeOtherDeviceAndNoRemoveHost() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost])
        // 主機頁 › 主機服務 › 已配對裝置清單頁:
        // 滑動別支裝置「撤銷」→ 確認後從列表消失;這支裝置沒有撤銷動作,也沒有移除主機。
        openPairedDevices(app)

        let otherDevice = app.descendants(matching: .any)["pairedDevices.row.ui-testing-ipad"].firstMatch
        XCTAssertTrue(app.scrollIntoView(otherDevice, timeout: 10), "沒有另一支裝置")
        let thisDevice = app.descendants(matching: .any)["pairedDevices.row.ui-testing"].firstMatch
        XCTAssertTrue(thisDevice.label.contains("This Device"), thisDevice.label)

        thisDevice.swipeLeft()
        XCTAssertFalse(app.buttons["Revoke"].waitUntilExists(timeout: 2), "這支裝置不該能在列表撤銷")

        otherDevice.swipeLeft()
        let revoke = app.buttons["Revoke"]
        XCTAssertTrue(revoke.waitUntilExists(timeout: 5), "沒有撤銷鈕")
        revoke.tap()
        let confirm = app.buttons["pairedDevices.confirmRevoke"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "沒有確認對話框")
        XCTAssertTrue(otherDevice.exists, "確認前就撤銷了")
        confirm.tap()

        XCTAssertTrue(otherDevice.waitUntilGone(timeout: 10), "撤銷後還在列表")

        // 移除主機只剩首頁最底的一個入口(#742):這支裝置那一列滑動沒有「移除主機」。
        XCTAssertTrue(app.scrollIntoView(thisDevice, timeout: 10), "撤銷後找不到這支裝置")
        thisDevice.swipeLeft()
        XCTAssertFalse(app.buttons["pairedDevices.removeHost"].waitUntilExists(timeout: 2), "已配對裝置不該再有移除主機")
    }

    @MainActor
    private func openPairedDevices(_ app: XCUIApplication) {
        app.openHostDetail()
        // 主機頁 › 主機服務 › 已配對裝置(#855):兩層子頁,不再用展開列。
        let service = app.element("hosts.hostService")
        XCTAssertTrue(app.scrollIntoView(service, search: .down, limit: 12, timeout: 10), "主機頁沒有主機服務")
        service.tap()
        let link = app.element("hosts.pairedDevices")
        XCTAssertTrue(link.waitUntilExists(timeout: 10), "主機服務頁沒有已配對裝置")
        link.tap()
        XCTAssertTrue(app.element("hosts.pairedDevices.page").waitUntilExists(timeout: 10), "沒有開出已配對裝置清單頁")
    }

}
