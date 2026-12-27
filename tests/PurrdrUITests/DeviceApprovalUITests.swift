import XCTest

/// 新裝置核准的核准端畫面(#904):`-demoDeviceApproval` 讓 Demo 主機有一支叫「示範 iPad」的新裝置在等核准,
/// 驗證碼 482913 只顯示在新裝置上,核准的人要輸入它。允許(含輸入錯一次)的主流程併在 `DailySmokeUITests`;
/// 這裡是完整組:拒絕、稍後(`-demoDeviceApprovalMany` 兩支新裝置,併成一次啟動,#1117)。輸入錯誤與錯滿被作廢、唯讀沒有動作的規則由 `DeviceApprovalsModelTests` 守住(#1076)。
final class DeviceApprovalUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 等核准畫面出現,回傳它的輸入框;`device` 是畫面上說的那支新裝置。
    @MainActor
    static func openSheet(_ app: XCUIApplication, device: String = "示範 iPad") -> XCUIElement {
        let field = app.textFields["deviceApproval.code"]
        XCTAssertTrue(field.waitUntilExists(timeout: 30), "沒有出現新裝置核准畫面")
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", device)).firstMatch.exists, "核准畫面沒有說是哪支裝置:\(device)")
        return field
    }

    /// 兩支新裝置在等:先拒絕第一支(不用輸入驗證碼,輪到第二支)、第二支按稍後(畫面收起來、請求仍在等,這次不會再跳出)。
    @MainActor
    func testDenyThenLaterWithTwoPendingDevices() {
        let app = XCUIApplication.launchUITesting(flags: [.demoDeviceApprovalMany])

        // 拒絕:不用輸入驗證碼。
        _ = Self.openSheet(app)
        XCTAssertFalse(app.buttons["deviceApproval.allow"].isEnabled, "還沒輸入驗證碼就能允許")
        app.buttons["deviceApproval.deny"].tap()
        // 第一支處理完,輪到第二支(畫面換成「示範 iPhone」,不是原本那張還留著)。
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "示範 iPhone")).firstMatch
            .waitUntilExists(timeout: 10), "拒絕後沒有輪到第二支新裝置")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "示範 iPad")).firstMatch.exists,
                       "拒絕後第一支的畫面還在")
        _ = Self.openSheet(app, device: "示範 iPhone")

        // 稍後:畫面收起來,不是拒絕;這次不會再跳出(兩支都不會)。
        app.buttons["deviceApproval.later"].tap()
        XCTAssertTrue(app.buttons["deviceApproval.later"].waitUntilGone(timeout: 10), "稍後沒有收起畫面")
        XCTAssertFalse(app.buttons["deviceApproval.deny"].exists)
        XCTAssertTrue(app.buttons["toolbar.newChat"].firstMatch.waitUntilExists(timeout: 10))
        // 之後不會自己再跳出來由 `InterruptionArbiterTests`(稍後的打斷只有 recall 讓它回來)守。
        XCTAssertFalse(app.textFields["deviceApproval.code"].exists, "收起後又自己跳出來")
    }

    @MainActor
    func testApprovalArrivingWhileAddConnectionSheetIsOpenKeepsTheSheet() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .demoDeviceApprovalLater])
        app.openHostDetail()
        app.overviewRow("hosts.connection").tap()
        app.buttons["connections.add"].tapWhenReady()
        let sheetBar = app.navigationBars["Add Connection Method"]
        XCTAssertTrue(sheetBar.waitUntilExists(timeout: 10), "沒有開出新增連線方式 sheet")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "app 沒有進背景")
        app.activate()
        XCTAssertTrue(sheetBar.waitUntilExists(timeout: 10), "回到前景後新增連線方式 sheet 不見了")

        let card = app.buttons["interruptions.waitingCard"]
        let field = app.textFields["deviceApproval.code"]
        XCTAssertTrue(UITestWait.until(timeout: 30) { card.exists || field.exists || !sheetBar.exists }, "核准請求一直沒有到")
        XCTAssertTrue(sheetBar.exists, "核准請求到達後,新增連線方式 sheet 被收掉了")
        XCTAssertFalse(field.exists, "新增連線方式期間核准提示直接擋住畫面")
        XCTAssertTrue(card.exists, "新增連線方式期間沒有出現「有事等你」卡片")
        XCTAssertTrue(card.label.contains("示範 iPad"), "卡片沒有說是哪支裝置:\(card.label)")

        card.tap()
        _ = Self.openSheet(app)
        app.buttons["deviceApproval.later"].tap()
        XCTAssertTrue(app.buttons["deviceApproval.later"].waitUntilGone(timeout: 10), "稍後沒有收起核准畫面")
        XCTAssertTrue(sheetBar.exists, "處理完核准提示後,新增連線方式 sheet 不見了")
        XCTAssertFalse(card.exists, "按稍後之後卡片還在")
    }
}
