import XCTest

/// 工作中切換、主機停止(只剩背景子代理先確認、沒停成照實說)與 `/branch` 換 session(#1577)。資料來自 Demo 主機。
final class StopAndBranchUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 同一次啟動:工作中換模型 → 停止(只剩背景子代理)→ 確認 → 沒停成 → 再試一次停好(背景指令停不掉,照實說)。
    @MainActor
    func testSwitchWhileWorkingThenStopBackgroundAgents() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.demoBackgroundAgents], viaLink: true)
        let stop = app.element("composer.stop")
        XCTAssertTrue(stop.waitUntilExists(timeout: 10), "工作中沒有停止鈕")

        app.conversationMoreItem("menu.model").tap()
        XCTAssertTrue(app.element("model.picker").waitUntilExists(timeout: 15), "工作中沒有模型勾選列")
        let sonnet = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sonnet'")).firstMatch
        // 清單比半高的 sheet 長時下面的列還沒建出來:先捲到位。
        XCTAssertTrue(app.scrollIntoView(sonnet, timeout: 10), "清單沒有 Sonnet")
        // 主機切成功後 sheet 自己收起;重開確認打勾的是新模型。
        sonnet.tap()
        XCTAssertTrue(app.element("model.picker").waitUntilGone(timeout: 10), "工作中換模型沒有成功(sheet 沒收起)")
        app.conversationMoreItem("menu.model").tap()
        XCTAssertTrue(app.scrollIntoView(sonnet, timeout: 10), "重開後清單沒有 Sonnet")
        XCTAssertTrue(sonnet.wait(for: NSPredicate(format: "isSelected == true"), timeout: 10), "重開後打勾的不是 Sonnet")
        app.element("model.close").tap()
        XCTAssertTrue(app.element("model.picker").waitUntilGone(timeout: 5), "sheet 沒有關閉")

        stop.tap()
        let confirm = app.buttons["stopBar.stopBackground.confirm"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 10), "只剩背景子代理時沒有先問")
        XCTAssertTrue(app.staticTexts["Stop 2 background subagents?"].exists, "確認沒有說幾個")
        confirm.tap()

        let result = app.element("stopBar.result")
        XCTAssertTrue(result.waitUntilExists(timeout: 10), "沒停成沒有結果")
        XCTAssertTrue(result.label.contains("didn’t stop"), "沒停成不可顯示成已停止：\(result.label)")
        app.element("stopBar.retry").tap()
        XCTAssertTrue(
            result.wait(for: NSPredicate(format: "label CONTAINS 'background commands are still running'"), timeout: 10),
            "停好後沒有說背景指令還在跑：\(result.label)")
        app.element("stopBar.dismiss").tap()
        XCTAssertTrue(app.element("stopBar").waitUntilGone(timeout: 10), "關閉後停止列還在")
    }

    /// `/branch`:送出後 Pane 換成分支的 session,開著的聊天改讀新紀錄,原本的訊息還在。
    @MainActor
    func testOpenChatFollowsBranchedSession() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.demoBranch], viaLink: true)
        let earlier = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'dates first'")).firstMatch
        // 聊天開在最底,第一則訊息在畫面外(列表是 lazy),要捲到才找得到。
        XCTAssertTrue(app.waitForConversationContent())
        XCTAssertTrue(app.scrollIntoView(earlier, timeout: 10), "沒有原本的訊息")
        let field = app.element("composer.text")
        field.tap()
        field.typeEnglish("go on")
        app.element("composer.send").tap()

        let reply = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'nothing actually ran'")).firstMatch
        XCTAssertTrue(reply.waitUntilExists(timeout: 20), "換 session 後沒有讀到分支的回覆")
        app.dismissKeyboard()
        XCTAssertTrue(app.scrollIntoView(earlier, timeout: 15), "原本的訊息不見了")
    }
}
