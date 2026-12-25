import XCTest

/// #739:聊天畫面頂端沒有標題;全 app 頁面往下捲動、大標題收合後不留小標題(第一階 tab 在頁面最上面時大標題照舊)。
/// 一律在 XXXL 字級驗(使用者的字級);「導覽列裡沒有靜態文字」就是沒有標題與副標題。
final class NoTitlesUITests: XCTestCase {
    private static let xxxl = "UICTContentSizeCategoryXXXL"
    /// 聊天列表是兩行式的列(#1224),Demo 只有三列,XXXL 一個畫面放得下、列表不會捲動,大標題就不會收合;
    /// 驗「收合後不留小標題」要內容真的超過一個畫面,所以用輔助使用字級(AX5)。
    private static let ax5 = "UICTContentSizeCategoryAccessibilityXXXL"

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

    /// 聊天畫面:頂端只剩返回鈕與用量環,沒有標題膠囊、副標題或任何導覽列文字。
    @MainActor
    func testConversationTopHasNoTitleAtXXXL() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", contentSize: Self.xxxl)
        XCTAssertTrue(app.buttons["conversation.usage"].firstMatch.waitUntilExistsAndSettled(timeout: 15), "沒有用量環")
        XCTAssertTrue(app.navigationBars.buttons.element(boundBy: 0).exists, "沒有返回鈕")
        XCTAssertFalse(app.descendants(matching: .any)["conversation.title"].firstMatch.exists, "聊天頂端不該有標題膠囊")
        XCTAssertEqual(navigationTexts(app), [], "聊天頂端不該有任何標題或副標題")
        XCTAssertFalse(app.element("conversation.banner").exists, "連線正常不該有橫幅")
    }

    /// 開著動畫推入聊天:轉場中與停下後,頂端都沒有閃出標題(返回、從別頁進來也一樣是同一個頁面設定)。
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
    }

    /// 離線(Demo 斷網):頂端沒有副標題,改在對話上方顯示「Reconnecting…」橫幅(連線正常沒有橫幅,見上一個測試)。
    @MainActor
    func testOfflineShowsBannerInsteadOfSubtitleAtXXXL() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.demoGoesOffline], contentSize: Self.xxxl)
        let banner = app.element("conversation.banner")
        XCTAssertTrue(banner.waitUntilExists(timeout: 60), "離線後沒有橫幅")
        let text = banner.staticTexts["Reconnecting…"]
        XCTAssertTrue(text.waitUntilExists(timeout: 5), "橫幅沒有寫重新連線中:\(banner.debugDescription)")
        XCTAssertEqual(navigationTexts(app), [], "離線時頂端也不該有副標題")
    }

    /// 第一階 tab(聊天):最上面有大標題,往下捲、大標題收合後導覽列沒有文字,捲回最上面大標題回來。
    /// 字級用 AX5:內容要超過一個畫面才捲得動(XXXL 的三列放得下,見 `ax5`)。
    @MainActor
    func testFirstLevelTabHasNoCollapsedTitleAtAX5() {
        let app = XCUIApplication.launchUITesting(contentSize: Self.ax5)
        XCTAssertTrue(app.topBarTitle("Chats").waitUntilExists(timeout: 15), "最上面沒有大標題")
        let list = app.collectionViews.firstMatch
        let firstRow = app.element("spaces.tab.demo/w1:t1")
        let topBefore = (try? firstRow.snapshot())?.frame.minY
        app.scrollUntil(in: list, maxDrags: 4, drag: { list.swipeUp() }, done: { !app.topBarTitle("Chats").exists })
        // 前提:列表真的捲動了(否則大標題本來就不會收合,斷言會恆真或恆假)。
        let topAfter = (try? firstRow.snapshot())?.frame.minY
        XCTAssertNotEqual(topBefore, topAfter, "列表沒有捲動,測試前提不成立")
        XCTAssertTrue(UITestWait.until(timeout: 5) { !app.topBarTitle("Chats").exists }, "往下捲後導覽列還留著標題:\(navigationTexts(app))")
        app.scrollUntil(in: list, maxDrags: 8, drag: { list.swipeDown() }, done: { app.topBarTitle("Chats").exists })
        XCTAssertTrue(app.topBarTitle("Chats").waitUntilExists(timeout: 5), "捲回最上面大標題沒有回來")
    }

    /// 第二層(sheet)有大標題的頁面:新增聊天,同上。
    /// (帳號與設定是 `.inline` 標題,標題一直在頂端、不是收合出來的,所以不在這裡驗。)
    @MainActor
    func testNewChatSheetHasNoCollapsedTitleAtXXXL() {
        let app = XCUIApplication.launchUITesting(contentSize: Self.xxxl)
        app.openNewChat()
        let title = app.navigationBars.staticTexts["New Chat"].firstMatch
        XCTAssertTrue(title.waitUntilExists(timeout: 10), "最上面沒有大標題")
        let page = app.collectionViews.firstMatch
        app.scrollUntil(in: page, maxDrags: 4, drag: { page.swipeUp() }, done: { !title.exists })
        XCTAssertTrue(UITestWait.until(timeout: 5) { !title.exists }, "往下捲後導覽列還留著標題:\(navigationTexts(app))")
        app.scrollUntil(in: page, maxDrags: 8, drag: { page.swipeDown() }, done: { title.exists })
        XCTAssertTrue(title.waitUntilExists(timeout: 5), "捲回最上面大標題沒有回來")
    }
}
