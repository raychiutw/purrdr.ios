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
        app.buttons["relaySetup.installed"].tapWhenReady()
        let code = app.element("relaySetup.code")
        XCTAssertTrue(code.waitUntilExists(timeout: 10), "選了中繼服務沒有顯示設定碼\n\(app.debugDescription)")
        let setupCode = code.label

        app.navigationBars["Relay Mode"].buttons["BackButton"].tap()
        app.buttons["hostEditor.close"].tapWhenReady()
        let discard = app.buttons["Discard Changes"]
        // 放棄確認只在有輸入時出現:等確認或「新增中」其中一個。
        _ = UITestWait.until(timeout: 10) { discard.existsWithoutIdle || app.buttons["connections.adding"].existsWithoutIdle }
        if discard.exists { discard.tap() }

        let adding = app.buttons["connections.adding"]
        XCTAssertTrue(adding.waitUntilExists(timeout: 10), "關掉 sheet 後連線方式頁沒有「新增中」\n\(app.debugDescription)")
        adding.tap()
        XCTAssertTrue(code.waitUntilExists(timeout: 10), "點「新增中」沒有回到同一個流程\n\(app.debugDescription)")
        XCTAssertEqual(code.label, setupCode, "接回後設定碼變了,流程被重新開始")

        app.buttons["connectionAddition.cancel"].tap()
        XCTAssertTrue(code.waitUntilGone(timeout: 10), "按取消沒有關掉流程畫面")
        XCTAssertTrue(adding.waitUntilGone(timeout: 5), "取消後「新增中」還在")
    }

    /// 連線編輯頁最下方的「刪除連線」(#1493):確認後刪掉這一組並退回連線方式頁。
    @MainActor
    func testDeleteConnectionFromEditPage() {
        let app = XCUIApplication.launchUITesting(flags: [.demoFailover])
        app.openHostDetail("Failover Box")
        app.overviewRow("hosts.connection").tap()
        XCTAssertTrue(app.navigationBars["Connection Methods"].waitUntilExists(timeout: 5), "沒有開出連線方式頁")
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'connections.row.'"))
        XCTAssertEqual(rows.count, 2, "種子主機應該有兩組連線方式")
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["Connection Settings"].waitUntilExists(timeout: 5), "沒有推入連線設定頁")

        let delete = app.buttons["connections.edit.delete"]
        XCTAssertTrue(app.scrollIntoView(delete, search: .down, limit: 12, timeout: 5), "編輯頁最下方沒有「刪除連線」")
        delete.tap()
        app.buttons["connections.edit.delete.confirm"].firstMatch.tapWhenReady()
        XCTAssertTrue(app.navigationBars["Connection Methods"].waitUntilExists(timeout: 10), "刪除後沒有退回連線方式頁")
        XCTAssertEqual(rows.count, 1, "刪除後連線方式頁應該只剩一組")

        rows.firstMatch.swipeLeft()
        app.buttons["Remove"].firstMatch.tapWhenReady()
        let confirm = app.buttons["hosts.delete.confirm"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "左滑刪最後一組沒有問要不要移除主機\n\(app.debugDescription)")
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "only way to connect")).firstMatch.exists, "沒有說明主機也會移除")
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap() }
        XCTAssertTrue(confirm.waitUntilGone(timeout: 5), "取消後確認還在")
        XCTAssertEqual(rows.count, 1, "取消後連線方式不該變")

        rows.firstMatch.tap()
        XCTAssertTrue(app.scrollIntoView(delete, search: .down, limit: 12, timeout: 5), "只剩一組時編輯頁沒有刪除")
        delete.tap()
        confirm.tapWhenReady()
        XCTAssertTrue(app.buttons["hosts.add"].waitUntilExists(timeout: 10), "移除後沒有回到設定首頁")
        XCTAssertFalse(app.settingsHostRow("Failover Box").exists, "移除後主機還在")
    }

    @MainActor
    func testApprovalWaitsAsCardWhileAdditionContinuesAfterClosingTheSheet() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .uiTestingRelayMode, .demoDeviceApprovalLater])
        app.openHostDetail()
        app.overviewRow("hosts.connection").tap()
        app.buttons["connections.add"].tapWhenReady()
        XCTAssertTrue(app.navigationBars["Add Connection Method"].waitUntilExists(timeout: 10), "沒有開出新增連線方式 sheet")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "app 沒有進背景")
        app.activate()
        let card = app.buttons["interruptions.waitingCard"]
        let field = app.textFields["deviceApproval.code"]
        XCTAssertTrue(UITestWait.until(timeout: 30) { card.exists || field.exists }, "核准請求一直沒有到")
        XCTAssertFalse(field.exists, "新增連線方式期間核准提示直接擋住畫面")

        let relay = app.descendants(matching: .any)["hostEditor.method.relay"].firstMatch
        XCTAssertTrue(app.scrollIntoView(relay, timeout: 5), "新增連線方式沒有中繼模式\n\(app.debugDescription)")
        relay.tap()
        app.buttons["hostEditor.relay.continue"].tapWhenReady()
        app.buttons["account.relayBinding.use"].tapWhenReady()
        app.buttons["relaySetup.installed"].tapWhenReady()
        let code = app.element("relaySetup.code")
        XCTAssertTrue(code.waitUntilExists(timeout: 10), "選了中繼服務沒有顯示設定碼\n\(app.debugDescription)")
        let setupCode = code.label

        app.navigationBars["Relay Mode"].buttons["BackButton"].tap()
        app.buttons["hostEditor.close"].tapWhenReady()
        let discard = app.buttons["Discard Changes"]
        // 放棄確認只在有輸入時出現:等確認或「新增中」其中一個。
        _ = UITestWait.until(timeout: 10) { discard.existsWithoutIdle || app.buttons["connections.adding"].existsWithoutIdle }
        if discard.exists { discard.tap() }

        let adding = app.buttons["connections.adding"]
        XCTAssertTrue(adding.waitUntilExists(timeout: 10), "關掉 sheet 後連線方式頁沒有「新增中」\n\(app.debugDescription)")
        XCTAssertTrue(card.waitUntilExists(timeout: 5), "sheet 關掉、新增還在時沒有「有事等你」卡片")
        XCTAssertFalse(field.exists, "sheet 關掉、新增還在時核准提示直接擋住畫面")

        adding.tap()
        XCTAssertTrue(code.waitUntilExists(timeout: 10), "點「新增中」沒有回到同一個流程\n\(app.debugDescription)")
        XCTAssertEqual(code.label, setupCode, "接回後設定碼變了,流程被重新開始")

        app.buttons["connectionAddition.cancel"].tap()
        XCTAssertTrue(code.waitUntilGone(timeout: 10), "按取消沒有關掉流程畫面")
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "取消新增後等待中的核准請求沒有呈現")
    }
}
