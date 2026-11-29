import XCTest

/// #739:聊天畫面頂端沒有標題;全 app 頁面往下捲動、大標題收合後不留小標題(第一階 tab 在頁面最上面時大標題照舊)。
/// 一律在 XXXL 字級驗(使用者的字級);「導覽列裡沒有靜態文字」就是沒有標題與副標題。
final class NoTitlesUITests: XCTestCase {
    private static let xxxl = "UICTContentSizeCategoryXXXL"

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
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
        let end = Date().addingTimeInterval(2.5)
        repeat {
            // 列表頁自己的「Chats」標題在轉場中仍可能短暫存在;只在聊天畫面的用量環出現後才算。
            if app.buttons["conversation.usage"].firstMatch.existsWithoutIdle {
                seenTitle += navigationTexts(app).filter { $0 != "Chats" }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while Date() < end
        XCTAssertTrue(app.buttons["conversation.usage"].firstMatch.waitUntilExists(timeout: 10), "沒有開出聊天畫面")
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
    @MainActor
    func testFirstLevelTabHasNoCollapsedTitleAtXXXL() {
        let app = XCUIApplication.launchUITesting(contentSize: Self.xxxl)
        XCTAssertTrue(app.topBarTitle("Chats").waitUntilExists(timeout: 15), "最上面沒有大標題")
        let list = app.collectionViews.firstMatch
        for _ in 0..<4 { list.swipeUp() }
        XCTAssertTrue(UITestWait.until(timeout: 5) { !app.topBarTitle("Chats").exists }, "往下捲後導覽列還留著標題:\(navigationTexts(app))")
        for _ in 0..<8 { list.swipeDown() }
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
        for _ in 0..<4 { page.swipeUp() }
        XCTAssertTrue(UITestWait.until(timeout: 5) { !title.exists }, "往下捲後導覽列還留著標題:\(navigationTexts(app))")
        for _ in 0..<8 { page.swipeDown() }
        XCTAssertTrue(title.waitUntilExists(timeout: 5), "捲回最上面大標題沒有回來")
    }
}
