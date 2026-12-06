import XCTest

/// 新裝置核准的核准端畫面(#904):`-demoDeviceApproval` 讓 Demo 主機有一支叫「Ray 的 iPad」的新裝置在等核准,
/// 驗證碼 482913 只顯示在新裝置上,核准的人要輸入它。允許(含輸入錯一次)的主流程併在 `DailySmokeUITests`;
/// 這裡是完整組:拒絕、稍後、錯太多次被作廢、唯讀沒有動作。
final class DeviceApprovalUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 等核准畫面出現,回傳它的輸入框。
    @MainActor
    static func openSheet(_ app: XCUIApplication) -> XCUIElement {
        let field = app.textFields["deviceApproval.code"]
        XCTAssertTrue(field.waitUntilExists(timeout: 30), "沒有出現新裝置核准畫面")
        XCTAssertTrue(app.staticTexts["“Ray 的 iPad” wants to use Demo."].exists || app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'Ray 的 iPad'")).firstMatch.exists, "核准畫面沒有說是哪支裝置")
        return field
    }

    /// 拒絕:不用輸入驗證碼,畫面收起來,不會再跳出。
    @MainActor
    func testDenyNeedsNoCodeAndClosesTheSheet() {
        let app = XCUIApplication.launchUITesting(flags: [.demoDeviceApproval])
        _ = Self.openSheet(app)
        XCTAssertFalse(app.buttons["deviceApproval.allow"].isEnabled, "還沒輸入驗證碼就能允許")

        app.buttons["deviceApproval.deny"].tap()
        XCTAssertTrue(app.buttons["deviceApproval.deny"].waitUntilGone(timeout: 10), "拒絕後畫面沒有收起來")
        XCTAssertFalse(app.textFields["deviceApproval.code"].exists)
    }

    /// 稍後:畫面收起來、請求仍在等(不是拒絕);這次不會自己再跳出來。
    @MainActor
    func testLaterClosesTheSheetWithoutAnswering() {
        let app = XCUIApplication.launchUITesting(flags: [.demoDeviceApproval])
        _ = Self.openSheet(app)

        app.buttons["deviceApproval.later"].tap()
        XCTAssertTrue(app.buttons["deviceApproval.later"].waitUntilGone(timeout: 10), "稍後沒有收起畫面")
        // 稍後不是拒絕:等一會兒不會再自己跳出來,聊天列表還在。
        XCTAssertFalse(app.textFields["deviceApproval.code"].waitUntilExists(timeout: 3), "按稍後後又自己跳出來")
        XCTAssertTrue(app.buttons["toolbar.newChat"].firstMatch.waitUntilExists(timeout: 10))
    }

    /// 輸入 6 位數:不足 6 位不能允許;輸入錯誤的數字說明不符、清空可再輸入;錯滿 5 次主機作廢,顯示白話說明。
    @MainActor
    func testWrongNumbersThenTurnedAwayExplainsWhy() {
        let app = XCUIApplication.launchUITesting(flags: [.demoDeviceApproval])
        let field = Self.openSheet(app)
        let allow = app.buttons["deviceApproval.allow"]

        field.typeText("12345")
        XCTAssertFalse(allow.isEnabled, "只有 5 位數就能允許")
        field.typeText("6")

        for attempt in 1...5 {
            XCTAssertTrue(UITestWait.until(timeout: 5) { allow.isEnabled },
                          "第 \(attempt) 次:6 位數輸入完成後不能允許(欄位內容:\(String(describing: field.value)))")
            allow.tap()
            if attempt < 5 {
                XCTAssertTrue(app.descendants(matching: .any)["deviceApproval.notice"].waitUntilExists(timeout: 10), "輸入錯了沒有說明")
                // 錯的數字被清空,重新輸入另一組錯的。
                XCTAssertTrue(UITestWait.until(timeout: 5) { (field.value as? String)?.contains("6-digit") == true || (field.value as? String)?.isEmpty == true },
                              "輸入錯之後欄位沒有清空:\(String(describing: field.value))")
                field.tap()
                field.typeText("00000\(attempt)")
            }
        }
        // 第 5 次:主機把請求作廢 -> 畫面收起,出現白話說明。
        let ended = app.descendants(matching: .any)["deviceApproval.ended"].firstMatch
        XCTAssertTrue(ended.waitUntilExists(timeout: 10), "錯太多次沒有說明")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Too many wrong numbers'")).firstMatch.exists)
        app.buttons["deviceApproval.ended.ok"].tap()
        XCTAssertTrue(app.buttons["deviceApproval.ended.ok"].waitUntilGone(timeout: 10))
        XCTAssertFalse(app.textFields["deviceApproval.code"].exists)
    }

    /// 唯讀裝置沒有核准動作:不出現核准畫面。
    @MainActor
    func testReadOnlyDeviceHasNoApprovalActions() {
        let app = XCUIApplication.launchUITesting(flags: [.demoDeviceApprovalReadOnly])
        XCTAssertTrue(app.buttons["toolbar.newChat"].firstMatch.waitUntilExists(timeout: 30), "沒有進到聊天列表")
        XCTAssertFalse(app.textFields["deviceApproval.code"].waitUntilExists(timeout: 5), "唯讀裝置出現了核准畫面")
        XCTAssertFalse(app.buttons["deviceApproval.allow"].exists)
        XCTAssertFalse(app.buttons["deviceApproval.deny"].exists)
    }
}
