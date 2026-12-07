import XCTest

/// 新裝置核准的核准端畫面(#904):`-demoDeviceApproval` 讓 Demo 主機有一支叫「Ray 的 iPad」的新裝置在等核准,
/// 驗證碼 482913 只顯示在新裝置上,核准的人要輸入它。允許(含輸入錯一次)的主流程併在 `DailySmokeUITests`;
/// 這裡是完整組:拒絕、稍後。輸入錯誤與錯滿被作廢、唯讀沒有動作的規則由 `DeviceApprovalsModelTests` 守住(#1076)。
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
}
