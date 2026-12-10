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

        let note = app.staticTexts["hosts.status.failover"]
        XCTAssertTrue(note.waitUntilExists(timeout: 60), "第一組連不上,但狀態卡沒有說明已改用備援")
        XCTAssertTrue(note.label.contains("Using backup"), "狀態卡文字不對:\(note.label)")
        XCTAssertTrue(app.buttons["hosts.status.switchBack"].exists, "備援中沒有「切回」按鈕")
    }
}
