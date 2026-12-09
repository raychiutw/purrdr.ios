import XCTest

/// 即時動態由使用者選最多 3 筆(#1228、ADR-0032):滿 3 筆再選第 4 筆要挑一筆換掉。
/// 加入、移除與設定頁列出在 `DailySmokeUITests`;這裡用示範主機湊出第 4 個聊天(Demo 只有 3 個)。規則在 `LiveActivitySelectionTests`。
final class LiveActivityChoiceUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func choose(_ id: String, in app: XCUIApplication) {
        XCTAssertTrue(app.reveal(app.element(id)), "找不到列 \(id)")
        app.element(id).press(forDuration: 1.0)
        let show = app.buttons["Show in Live Activity"].firstMatch
        XCTAssertTrue(show.waitUntilExists(timeout: 10), "長按選單沒有「Show in Live Activity」:\(id)")
        show.tap()
    }

    @MainActor
    func testFourthChatAsksWhichOneToReplace() {
        let app = XCUIApplication.launchUITesting(flags: [.demoCompanions])
        let studio = "spaces.tab.\(MultiHostUITests.studio)/w1:t1"
        for id in ["spaces.tab.demo/w1:t1", "spaces.tab.demo/w2:t1", "spaces.tab.demo/w3:t1"] { choose(id, in: app) }

        // 第 4 個:不直接加入,先請使用者挑一筆換掉。
        XCTAssertTrue(app.reveal(app.element(studio)))
        app.element(studio).press(forDuration: 1.0)
        let show = app.buttons["Show in Live Activity"].firstMatch
        XCTAssertTrue(show.waitUntilExists(timeout: 10), "第 4 個聊天沒有「Show in Live Activity」")
        show.tap()
        let title = app.staticTexts["Live Activity Is Full"].firstMatch
        XCTAssertTrue(title.waitUntilExists(timeout: 10), "滿 3 個時沒有「Live Activity Is Full」")

        // 設定頁在對話框之前還是 3 筆。取消後確認沒有變。
        // iOS 26 從列長按選單開出的確認對話框是 popover(沒有取消鈕),點旁邊就取消。
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        }
        XCTAssertTrue(title.waitUntilGone(timeout: 5))
        app.openSettingsPage("liveActivity")
        XCTAssertTrue(app.element("settings.liveActivity.limit").waitUntilExists(timeout: 10))
        XCTAssertTrue(app.element("settings.liveActivity.limit").label.contains("3 of 3"), "取消後仍應是 3 筆:\(app.element("settings.liveActivity.limit").label)")
        let first = app.element("settings.liveActivity.choice.1").label
        app.buttons["BackButton"].firstMatch.tap()

        // 再選一次,這次挑第二筆換掉:仍是 3 筆,第二筆換成新的聊天。
        app.openTab(.chats)
        XCTAssertTrue(app.reveal(app.element(studio)))
        app.element(studio).press(forDuration: 1.0)
        app.buttons["Show in Live Activity"].firstMatch.tap()
        XCTAssertTrue(title.waitUntilExists(timeout: 10))
        let victim = app.buttons[first].firstMatch
        XCTAssertTrue(victim.waitUntilExists(timeout: 5), "對話框沒有列出目前選的「\(first)」")
        victim.tap()
        app.openSettingsPage("liveActivity")
        XCTAssertTrue(app.element("settings.liveActivity.limit").waitUntilExists(timeout: 10))
        XCTAssertTrue(app.element("settings.liveActivity.limit").label.contains("3 of 3"), "替換後仍應是 3 筆:\(app.element("settings.liveActivity.limit").label)")
        // 被換掉的是第二筆(「Cache…」),新的(Studio Mac 的第一個聊天,標題同 Demo 的第一個)放在它的位置。
        XCTAssertNotEqual(app.element("settings.liveActivity.choice.1").label, first, "替換後被選的那一筆沒有換掉")
        XCTAssertEqual(app.element("settings.liveActivity.choice.1").label, app.element("settings.liveActivity.choice.0").label)
    }
}
