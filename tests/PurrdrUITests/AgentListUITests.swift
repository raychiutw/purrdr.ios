import XCTest

final class AgentListUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func row(_ paneID: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[chatRowID(paneID)].firstMatch
    }

    /// 聊天列表頂部(#615):系統導覽列。大標題、右側 [電腦圖示｜＋](由左到右;沒有頭像,#852),系統搜尋欄(平常收起、往下拉才出現);
    /// 往上滑時系統收合大標題、導覽列不留小標題(#739),回到頂端大標題回來。
    @MainActor
    func testChatListTopBarCollapsesOnScroll() {
        // 字級調大讓列夠高、列表高過畫面才捲得動(Demo 的列不多):XXXL 下 9 列加起來只有約 730pt、比畫面矮(實測捲動範圍不到一個大標題高,
        // #878 把列的預覽與標題縮小後才如此),所以用 AX 字級;大標題收合與搜尋欄的斷言不放寬。
        let app = XCUIApplication.launchUITesting(flags: [.demoCompanions], contentSize: "UICTContentSizeCategoryAccessibilityM")
        XCTAssertTrue(app.reveal(row("w1:p1", in: app)))
        let title = app.topBarTitle("Chats")
        // 字級大時 reveal 已經把列表捲下去、大標題收合了:先輕掃回頂端,再以展開狀態為準。
        app.scrollUntil(maxDrags: 6, drag: { app.collectionViews.firstMatch.swipeDown() }, done: { title.exists })
        XCTAssertTrue(title.waitUntilExists(timeout: 5), "沒有大標題")
        let host = app.buttons["toolbar.currentHost"].firstMatch
        let newChat = app.buttons["toolbar.newChat"].firstMatch
        XCTAssertTrue(host.exists && newChat.exists, "頂列缺控制項")
        XCTAssertFalse(app.buttons["toolbar.account"].exists, "聊天 tab 不放帳號鈕(#852)")
        XCTAssertLessThan(host.frame.minX, newChat.frame.minX, "電腦圖示不在＋左邊")
        XCTAssertTrue(app.navigationBars.firstMatch.exists, "系統導覽列不見了")

        let expandedTitleMinY = title.frame.minY
        let list = app.collectionViews.firstMatch
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        XCTAssertTrue(app.revealChatSearch().exists, "往下拉後沒有搜尋欄(平常收起)")
        // 第一次拖動只展開搜尋欄;再往上捲才收合大標題。
        list.swipeUp()
        list.swipeUp()
        // 收合後系統的大標題 label 可能還留在 tree 裡:以「不見、點不到,或位置離開展開時的位置」判定。
        XCTAssertTrue(UITestWait.until(timeout: 5) {
            !title.existsWithoutIdle || !title.isHittable || title.frame.minY < expandedTitleMinY - 10
        }, "往下滑後大標題沒有收合 frame=\(title.frame) 展開時=\(expandedTitleMinY)")
        XCTAssertTrue(
            UITestWait.until(timeout: 5) { !title.exists },
            "收合後導覽列還留著標題:\(app.navigationBars.staticTexts.allElementsBoundByIndex.map(\.label))")

        // 往下滑回頂端(Demo 模式的結束膠囊與 tab 膠囊疊在列表底部,拖到畫面最下面會落在它們上,所以用輕掃,#741)。
        app.scrollUntil(maxDrags: 4, drag: { list.swipeDown() }, done: { title.exists })
        XCTAssertTrue(title.waitUntilExists(timeout: 5), "回到頂端後大標題沒有回來")
    }
    // AX 字級下 tab bar 與帳號可達由 SignInUITests.testAccessibilitySizeThenDefaultSizeSignInButtonsTabBarAndNeedsYouSection 守。
}
