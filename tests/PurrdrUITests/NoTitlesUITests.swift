import XCTest

/// #739:聊天畫面頂端沒有標題。大標題收合後不留小標題:第一階 tab 在 `AgentListUITests`,其餘頁面由 `PageTitleUsageTests` 守;
/// 離線改用橫幅、沒有副標題在 `ConversationUITests`。
/// 一律在 XXXL 字級驗(使用者的字級);「導覽列裡沒有靜態文字」就是沒有標題與副標題。
final class NoTitlesUITests: XCTestCase {
    private static let xxxl = "UICTContentSizeCategoryXXXL"

    override func setUp() {
        continueAfterFailure = false
        // XCTest 在主執行緒呼叫 setUp。
        MainActor.assumeIsolated { XCUIDevice.shared.orientation = .portrait }
    }

    /// 導覽列內的靜態文字(標題、副標題、收合後的小標題)。
    @MainActor
    private func navigationTexts(_ app: XCUIApplication) -> [String] {
        app.navigationBars.staticTexts.allElementsBoundByIndex.map(\.label)
    }

    /// 開著動畫推入聊天:轉場中與停下後,頂端都沒有閃出標題(返回、從別頁進來也一樣是同一個頁面設定)。
    /// 停下後頂端只剩返回鈕與用量環,沒有標題膠囊、副標題或任何導覽列文字,連線正常也沒有橫幅。
    @MainActor
    func testNoTitleFlashesWhilePushingConversationWithAnimations() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingAnimations], contentSize: Self.xxxl)
        let row = app.element(chatRowID("w1:p1"))
        XCTAssertTrue(app.reveal(row), "沒有看到 w1:p1")
        row.tap()
        var seenTitle: [String] = []
        // 邊等轉場完成邊取樣。轉場完成的訊號:列表那一列離開畫面樹(UIKit 在轉場結束時才移除前一頁),
        // 而且聊天的內容與用量環都已經出現(標題若由資料帶出,這時也到了)。
        let settled = UITestWait.until(timeout: 15) {
            let ring = app.buttons["conversation.usage"].firstMatch
            guard ring.existsWithoutIdle else { return false }
            // 列表頁自己的「Chats」標題在轉場中仍可能短暫存在;只在聊天畫面的用量環出現後才算。
            seenTitle += navigationTexts(app).filter { $0 != "Chats" }
            return !row.existsWithoutIdle && app.element("conversation.agent").existsWithoutIdle
        }
        XCTAssertTrue(settled, "沒有開出聊天畫面")
        XCTAssertEqual(navigationTexts(app), [], "轉場結束後頂端還有標題")
        XCTAssertEqual(seenTitle, [], "推入聊天時頂端閃出標題")
        XCTAssertTrue(app.buttons["conversation.usage"].firstMatch.waitUntilExistsAndSettled(timeout: 15), "沒有用量環")
        XCTAssertTrue(app.navigationBars.buttons.element(boundBy: 0).exists, "沒有返回鈕")
        XCTAssertFalse(app.descendants(matching: .any)["conversation.title"].firstMatch.exists, "聊天頂端不該有標題膠囊")
        XCTAssertFalse(app.element("conversation.banner").exists, "連線正常不該有橫幅")
    }
}
