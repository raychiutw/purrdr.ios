import XCTest

/// Send When Done(#305):HTTPS 主機的聊天輸入列有「做完再送」開關,開著時送出的訊息排進主機的佇列,
/// 對話最下面依序顯示,可往前或往後移動調整送出順序。UI 測試的主機服務替身把佇列放在記憶體。
final class SendWhenDoneUITests: XCTestCase {
    /// `-seedPairedHTTPSHost` 的 HTTPS 主機 id(畫面看到 Demo 的 Agent)。
    static let httpsHost = "5EED0000-0000-4000-8000-000000000006"

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func queue(_ text: String, in app: XCUIApplication) {
        let field = app.element("composer.text")
        field.tap()
        field.typeEnglish(text)
        app.element("composer.send").tap()
    }

    @MainActor
    private func queuedTexts(in app: XCUIApplication) -> [String] {
        app.descendants(matching: .any).matching(identifier: "conversation.sendWhenDone.item").allElementsBoundByIndex.map(\.label)
    }

    // 不能用的原因寫在開關下方(#626)的檢查在 ShellCommandUITests.testShellBlockSecretCheckSendWhenDoneReasonThenChangesComment。

    @MainActor
    func testQueuedMessagesCanBeReorderedThenPairedDevicesRevokeAndRemoveHost() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost])
        let row = app.element("spaces.tab.\(Self.httpsHost)/w1:t1")
        XCTAssertTrue(app.reveal(row), "沒有看到 HTTPS 主機的 Agent")
        row.tap()
        // 開關在「⋯」→ 做完再送的 sheet(#515),不在輸入列。
        let header = app.conversationBar
        XCTAssertTrue(header.waitUntilExists(timeout: 10))
        XCTAssertFalse(app.element("composer.sendWhenDone").exists, "輸入列不該再有做完再送開關")
        app.conversationMoreItem("menu.sendWhenDone").tap()
        let toggle = app.element("status.sendWhenDone")
        XCTAssertTrue(toggle.waitUntilExists(timeout: 10), "做完再送 sheet 沒有開關")
        // 系統開關:主機服務的佇列可用性讀回來之前是停用的,等到能打開為止(停用時原因寫在下方,不跳對話框)。
        XCTAssertTrue(UITestWait.until(timeout: 15) { toggle.isEnabled }, "做完再送開關一直是停用")
        XCTAssertEqual(app.alerts.count, 0, "不該用對話框說明")
        // 系統開關:點的是列尾的開關本體(點列的其他地方不會切換,與系統設定相同)。
        let knob = toggle.switches.firstMatch
        knob.tap()
        XCTAssertTrue(UITestWait.until(timeout: 10) { "\(knob.value ?? "")" == "1" }, "做完再送沒有開啟:\(String(describing: knob.value))")
        app.buttons["sheet.close"].tap()

        queue("first message", in: app)
        queue("second message", in: app)
        let items = app.descendants(matching: .any).matching(identifier: "conversation.sendWhenDone.item")
        XCTAssertTrue(UITestWait.until(timeout: 10) { items.count == 2 }, "佇列沒有兩則")
        XCTAssertTrue(queuedTexts(in: app)[0].contains("first message"))
        XCTAssertTrue(queuedTexts(in: app)[1].contains("second message"))

        items.element(boundBy: 1).tap()
        let moveUp = app.element("conversation.sendWhenDone.moveUp")
        XCTAssertTrue(moveUp.waitUntilExists(timeout: 5), "選單沒有往前移動")
        XCTAssertFalse(app.element("conversation.sendWhenDone.moveDown").exists, "最後一則不能再往後")
        moveUp.tap()

        let reordered = NSPredicate(format: "label CONTAINS 'second message'")
        XCTAssertTrue(items.element(boundBy: 0).wait(for: reordered, timeout: 10), "等待的條件沒有成立")
        XCTAssertTrue(queuedTexts(in: app)[1].contains("first message"), "順序沒有對調:\(queuedTexts(in: app))")
        // 聊天返回後,主機頁 › 主機服務 › 已配對裝置清單頁(#291、#855;UI 測試替身:這支 iPhone 與另一支唯讀的 iPad):
        // 滑動別支裝置「撤銷」→ 確認後從列表消失;這支裝置沒有撤銷動作,也沒有移除主機。
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openPairedDevices(app)

        let otherDevice = app.descendants(matching: .any)["pairedDevices.row.ui-testing-ipad"].firstMatch
        XCTAssertTrue(app.scrollIntoView(otherDevice, timeout: 10), "沒有另一支裝置")
        let thisDevice = app.descendants(matching: .any)["pairedDevices.row.ui-testing"].firstMatch
        XCTAssertTrue(thisDevice.label.contains("This Device"), thisDevice.label)

        thisDevice.swipeLeft()
        XCTAssertFalse(app.buttons["Revoke"].waitUntilExists(timeout: 2), "這支裝置不該能在列表撤銷")

        otherDevice.swipeLeft()
        let revoke = app.buttons["Revoke"]
        XCTAssertTrue(revoke.waitUntilExists(timeout: 5), "沒有撤銷鈕")
        revoke.tap()
        let confirm = app.buttons["pairedDevices.confirmRevoke"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "沒有確認對話框")
        XCTAssertTrue(otherDevice.exists, "確認前就撤銷了")
        confirm.tap()

        XCTAssertTrue(otherDevice.waitUntilGone(timeout: 10), "撤銷後還在列表")

        // 移除主機只剩首頁最底的一個入口(#742):這支裝置那一列滑動沒有「移除主機」。
        XCTAssertTrue(app.scrollIntoView(thisDevice, timeout: 10), "撤銷後找不到這支裝置")
        thisDevice.swipeLeft()
        XCTAssertFalse(app.buttons["pairedDevices.removeHost"].waitUntilExists(timeout: 2), "已配對裝置不該再有移除主機")
    }

    @MainActor
    private func openPairedDevices(_ app: XCUIApplication) {
        app.openHostDetail()
        // 主機頁 › 主機服務 › 已配對裝置(#855):兩層子頁,不再用展開列。
        let service = app.element("hosts.hostService")
        XCTAssertTrue(app.scrollIntoView(service, search: .down, limit: 12, timeout: 10), "主機頁沒有主機服務")
        service.tap()
        let link = app.element("hosts.pairedDevices")
        XCTAssertTrue(link.waitUntilExists(timeout: 10), "主機服務頁沒有已配對裝置")
        link.tap()
        XCTAssertTrue(app.element("hosts.pairedDevices.page").waitUntilExists(timeout: 10), "沒有開出已配對裝置清單頁")
    }

}
