import XCTest

/// 自動備援(#1271、ADR-0033):`-demoFailover` 種一台兩組連線方式的主機——第一組(SSH)一律連不上、第二組(HTTPS)正常、
/// 自動備援開著且已記下主機身分。連續失敗後 app 改用第二組,主機詳細頁的狀態卡說明「已改用」並可切回。完整組跑(不進日常組)。
final class HostFailoverUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testFailsOverToBackupAndOffersSwitchBack() {
        let app = XCUIApplication.launchUITesting(flags: [.demoFailover])
        app.openHostDetail("Failover Box")

        // 備援說明與「切回」在連線方式頁(#1492),主機頁狀態只有名稱。
        let status = app.descendants(matching: .any)["hosts.status"].firstMatch
        XCTAssertTrue(status.waitUntilExists(timeout: 60))
        // 備援完成後主機頁狀態名稱是「Online · Failed Over」(#1497)。
        let failedOverTitle = status.staticTexts["Online · Failed Over"]
        XCTAssertTrue(failedOverTitle.waitUntilExists(timeout: 60), "備援中主機頁狀態沒有「Online · Failed Over」")
        let connection = app.overviewRow("hosts.connection")
        XCTAssertTrue(connection.waitUntilExists(timeout: 10))
        XCTAssertFalse(app.staticTexts["hosts.status.failover"].exists, "主機頁狀態不該有備援說明")
        connection.tap()
        let note = app.descendants(matching: .any)["connections.attention.failover"].firstMatch
        XCTAssertTrue(note.waitUntilExists(timeout: 60), "第一組連不上,但連線方式頁沒有說明已改用備援")
        XCTAssertTrue(note.label.contains("Using backup"), "說明文字不對:\(note.label)")
        XCTAssertTrue(app.buttons["connections.attention.switchBack"].exists, "備援中沒有「切回」按鈕")
    }
}
