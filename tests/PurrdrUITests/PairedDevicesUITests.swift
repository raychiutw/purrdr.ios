import XCTest

/// 已配對裝置清單頁(#291、#855):HTTPS 主機的「主機服務 › 已配對裝置」。UI 測試替身:這支 iPhone、唯讀的 iPad、從未連線的舊 iPhone 與正在連線的測試版。
/// (原本與 Send When Done 併在同一個測試;做完再送的入口已從「⋯」選單移除,#1193,所以只留已配對裝置的部分。)
final class PairedDevicesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testClearOneBySwipingThenSeveralBySelecting() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost])
        // 主機頁 › 主機服務 › 已配對裝置清單頁:
        // 滑動別支裝置「清除授權」→ 確認後從列表消失;這支裝置沒有清除動作,也沒有移除主機。
        openPairedDevices(app)

        XCTAssertTrue(
            app.scrollIntoView(app.element("pairedDevices.clear"), search: .down, limit: 14, timeout: 10), "沒有清除裝置授權的入口")
        let otherDevice = app.descendants(matching: .any)["pairedDevices.row.ui-testing-ipad"].firstMatch
        XCTAssertTrue(app.scrollIntoView(otherDevice, search: .down, limit: 14, timeout: 10), "沒有另一支裝置")
        let thisDevice = app.descendants(matching: .any)["pairedDevices.row.ui-testing"].firstMatch
        XCTAssertTrue(thisDevice.label.contains("This Device"), thisDevice.label)
        XCTAssertTrue(thisDevice.label.contains("Connected now: HTTPS"), thisDevice.label)
        XCTAssertTrue(otherDevice.label.contains("Authorized using Relay Mode"), otherDevice.label)
        XCTAssertTrue(otherDevice.label.contains("Last connected"), otherDevice.label)

        thisDevice.swipeLeft()
        XCTAssertFalse(app.buttons["Clear Authorization"].waitUntilExists(timeout: 2), "這支裝置不該能在列表清除")

        otherDevice.swipeLeft()
        let revoke = app.buttons["Clear Authorization"]
        XCTAssertTrue(revoke.waitUntilExists(timeout: 5), "沒有清除鈕")
        revoke.tap()
        let confirm = app.buttons["pairedDevices.confirmRevoke"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "沒有確認對話框")
        XCTAssertTrue(otherDevice.exists, "確認前就清除了")
        confirm.tap()

        XCTAssertTrue(otherDevice.waitUntilGone(timeout: 10), "清除後還在列表")

        // 移除主機只剩首頁最底的一個入口(#742):這支裝置那一列滑動沒有「移除主機」。
        XCTAssertTrue(app.scrollIntoView(thisDevice, timeout: 10), "清除後找不到這支裝置")
        thisDevice.swipeLeft()
        XCTAssertFalse(app.buttons["pairedDevices.removeHost"].waitUntilExists(timeout: 2), "已配對裝置不該再有移除主機")

        clearSelected(["ui-testing-old", "ui-testing-connected"], in: app)

        XCTAssertTrue(app.element("pairedDevices.clearing").waitUntilGone(timeout: 10), "全部清除後勾選畫面還開著")
        XCTAssertTrue(thisDevice.waitUntilExists(timeout: 5), "這支裝置不見了")
        for id in ["ui-testing-old", "ui-testing-connected"] {
            XCTAssertFalse(app.element("pairedDevices.row.\(id)").exists, "\(id) 清除後還在列表")
        }
        XCTAssertFalse(app.element("pairedDevices.clear").exists, "沒有別支裝置時不該有清除入口")
    }

    @MainActor
    func testClearSeveralAtAccessibilitySize() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost], contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        openPairedDevices(app)

        clearSelected(["ui-testing-old"], in: app)

        XCTAssertTrue(app.element("pairedDevices.clearing").waitUntilGone(timeout: 10), "清除後勾選畫面還開著")
    }

    @MainActor
    private func clearSelected(_ ids: [String], in app: XCUIApplication) {
        let entry = app.element("pairedDevices.clear")
        XCTAssertTrue(app.scrollIntoView(entry, search: .down, limit: 20, timeout: 10), "沒有清除裝置授權的入口")
        entry.tap()
        XCTAssertTrue(app.element("pairedDevices.clearing").waitUntilExists(timeout: 5), "沒有開出勾選畫面")
        XCTAssertFalse(app.element("pairedDevices.choice.ui-testing").isEnabled, "這支裝置不該能勾選")

        for id in ids {
            let choice = app.element("pairedDevices.choice.\(id)")
            XCTAssertTrue(app.scrollIntoView(choice, search: .down, limit: 12, timeout: 10), "勾選畫面沒有 \(id)")
            XCTAssertFalse(choice.isSelected, "\(id) 不該預先勾選")
            choice.tap()
            XCTAssertTrue(choice.isSelected, "\(id) 沒有勾起來")
        }
        let clear = app.element("pairedDevices.clearing.confirm")
        XCTAssertTrue(app.scrollIntoView(clear, search: .down, limit: 12, timeout: 10), "找不到清除鈕")
        clear.tap()
        let confirm = app.buttons["pairedDevices.confirmRevoke"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "沒有確認對話框")
        confirm.tap()
    }

    @MainActor
    private func openPairedDevices(_ app: XCUIApplication) {
        app.openHostDetail()
        // 主機頁 › 主機服務(P12、#1264):已配對裝置就地列在主機服務頁,不再有第 4 層。
        let service = app.element("hosts.hostService")
        XCTAssertTrue(app.scrollIntoView(service, search: .down, limit: 12, timeout: 10), "主機頁沒有主機服務")
        service.tap()
        XCTAssertTrue(app.element("hosts.hostService.page").waitUntilExists(timeout: 10), "沒有開出主機服務頁")
        XCTAssertFalse(app.element("hosts.pairedDevices.page").exists, "已配對裝置不該再是獨立的一頁")
    }

}
