import XCTest

/// 即時動態由使用者選最多 3 筆(#1228、ADR-0032):滿 3 筆再選第 4 筆要挑一筆換掉。
/// 加入、移除與設定頁列出在 `DailySmokeUITests`;這裡用示範主機湊出第 4 個聊天(Demo 只有 3 個)。規則在 `LiveActivitySelectionTests`。
/// 同一次啟動先驗多主機合併成同一個 Agent 列表(#39):示範主機(`-demoCompanions`)的「Studio Mac」通道是 Demo 主機,
/// 「Build Box」一律連不上;Demo 模式中真實主機一律隱藏(#741),所以多主機合併在示範主機上演出。
final class LiveActivityChoiceUITests: XCTestCase {
    private static let studio = "DE300000-0000-4000-8000-000000000001"
    private static let buildBox = "DE300000-0000-4000-8000-000000000002"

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

    /// 一台連不上不影響其他台：其他台的列照常顯示(每列預覽前都是主機名，#244),列表下方「主機名：原因」;
    /// 左上角篩選某一台時只剩那台的列，其他台的錯誤行也收起來，選回所有主機就回來。
    @MainActor
    private func otherHostsRowsSurviveAnUnreachableHost(_ app: XCUIApplication) {

        // 兩台主機有相同的 pane id:各自一列(「需要你」的 w2:p1 在最上面;列表是 lazy,畫面外的列不在 accessibility tree);
        // 開非選取中主機(選取中是 Demo)的聊天,開出的聊天有「需要你」的提問卡。
        let row = app.element("spaces.tab.\(Self.studio)/w2:t1")
        let demoRow = app.element("spaces.tab.demo/w2:t1")
        XCTAssertTrue(demoRow.waitUntilExists(timeout: 15))
        XCTAssertTrue(app.scrollIntoView(row, search: .down, timeout: 15), "另一台主機同一個 pane 沒有自己的列")
        // 兩行式的列較矮,列可能剛好落在底部的 tab bar 玻璃下:先捲到可點的位置再點(#1224)。
        XCTAssertTrue(app.reveal(row), "列沒有捲到可點的位置")
        row.tap()
        XCTAssertTrue(app.conversationBar.waitUntilExists(timeout: 10))
        // 聊天頂端沒有標題(#739):以「需要你」的 Bash 核准卡(#762)確認開到的是那個聊天。
        XCTAssertTrue(app.element("approval.card").waitUntilExists(timeout: 10), "沒有開到非選取中主機的聊天")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(app.scrollIntoView(row, search: .both, timeout: 15), "連不上的主機擋住了其他台的列")
        XCTAssertTrue(row.label.contains("On Studio Mac, "), "列的朗讀句沒有完整主機名:\(row.label)")
        let error = app.element("agentList.error.\(Self.buildBox)")
        XCTAssertTrue(app.scrollIntoView(error, search: .down, timeout: 15), "沒有「主機名：原因」")
        XCTAssertTrue(error.label.hasPrefix("Build Box: "), error.label)

        app.collectionViews.firstMatch.swipeDown()
        app.filterHosts("Studio Mac")
        XCTAssertTrue(app.buttons["toolbar.currentHost"].firstMatch.waitForLabel("Showing: Studio Mac", timeout: 5))
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        XCTAssertTrue(error.waitUntilGone(timeout: 5), "篩選 Studio Mac 時不該顯示 Build Box 的錯誤")

        app.filterHosts("All Hosts")
        XCTAssertTrue(app.scrollIntoView(error, search: .down, timeout: 5), "選回所有主機後錯誤行沒回來")
    }

    @MainActor
    func testFourthChatAsksWhichOneToReplace() {
        let app = XCUIApplication.launchUITesting(flags: [.demoCompanions])
        XCTContext.runActivity(named: "一台連不上不影響其他台;同 pane 兩台各自一列") { _ in
            otherHostsRowsSurviveAnUnreachableHost(app)
        }
        let studio = "spaces.tab.\(Self.studio)/w1:t1"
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
