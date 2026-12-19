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
        let connection = app.overviewRow("hosts.connection")
        XCTAssertTrue(connection.waitUntilExists(timeout: 10))
        XCTAssertFalse(app.staticTexts["hosts.status.failover"].exists, "主機頁狀態不該有備援說明")
        // 先停在主機頁等換路完成(狀態變成線上),再進連線方式頁看說明。
        if !app.staticTexts["Online"].waitUntilExists(timeout: 60) { print("DEBUGTREE", app.debugDescription) }
        XCTAssertTrue(app.staticTexts["Online"].exists, "備援沒有讓主機上線")
        connection.tap()
        let note = app.descendants(matching: .any)["connections.attention.failover"].firstMatch
        XCTAssertTrue(note.waitUntilExists(timeout: 10), "第一組連不上,但連線方式頁沒有說明已改用備援")
        XCTAssertTrue(note.label.contains("Using backup"), "說明文字不對:\(note.label)")
        XCTAssertTrue(app.buttons["connections.attention.switchBack"].exists, "備援中沒有「切回」按鈕")
    }
}
