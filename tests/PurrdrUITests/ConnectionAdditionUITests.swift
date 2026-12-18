import XCTest

final class ConnectionAdditionUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testClosingTheAddSheetKeepsTheRelayAdditionUntilCancelled() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .uiTestingRelayMode])
        app.openHostDetail()
        app.overviewRow("hosts.connection").tap()
        app.buttons["connections.add"].tapWhenReady()
        let relay = app.descendants(matching: .any)["hostEditor.method.relay"].firstMatch
        XCTAssertTrue(app.scrollIntoView(relay, timeout: 5), "新增連線方式沒有中繼模式\n\(app.debugDescription)")
        relay.tap()
        app.buttons["hostEditor.relay.continue"].tapWhenReady()
        app.buttons["account.relayBinding.use"].tapWhenReady()
        let code = app.element("relaySetup.code")
        XCTAssertTrue(code.waitUntilExists(timeout: 10), "選了中繼服務沒有顯示設定碼\n\(app.debugDescription)")
        let setupCode = code.label

        app.navigationBars["Relay Mode"].buttons["BackButton"].tap()
        app.buttons["hostEditor.close"].tapWhenReady()
        let discard = app.buttons["Discard Changes"]
        if discard.waitUntilExists(timeout: 2) { discard.tap() }

        let adding = app.buttons["connections.adding"]
        XCTAssertTrue(adding.waitUntilExists(timeout: 10), "關掉 sheet 後連線方式頁沒有「新增中」\n\(app.debugDescription)")
        adding.tap()
        XCTAssertTrue(code.waitUntilExists(timeout: 10), "點「新增中」沒有回到同一個流程\n\(app.debugDescription)")
        XCTAssertEqual(code.label, setupCode, "接回後設定碼變了,流程被重新開始")

        app.buttons["connectionAddition.cancel"].tap()
        XCTAssertTrue(code.waitUntilGone(timeout: 10), "按取消沒有關掉流程畫面")
        XCTAssertFalse(adding.waitUntilExists(timeout: 2), "取消後「新增中」還在")
    }
}
