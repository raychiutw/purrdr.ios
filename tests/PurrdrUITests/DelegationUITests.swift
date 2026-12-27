import XCTest

/// Subagent 與 workflow 卡片(行為規格 F10、#37 G25)。Demo 主機 weather-app 聊天裡有一個已完成的 subagent 與一個
/// 執行中的 workflow,走正式的定位與讀取指令。
final class DelegationUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func openWeather(in app: XCUIApplication) {
        let row = app.descendants(matching: .any)["spaces.tab.demo/w2:t1"].firstMatch
        XCTAssertTrue(app.reveal(row), "沒有看到 Demo 主機的 weather-app Agent")
        row.tap()
    }

    /// 內容含某段文字的訊息(使用者泡泡或 agent 訊息;每則訊息合成一個元素，label 有作者前綴)。
    @MainActor
    private func message(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// 開頭(不同的 pane、彼此不影響;Demo 的 notes 停下後就回不到工作中,一次啟動只能停一次,所以放同一次啟動的最前面):
    /// notes(`w3:p1`)長按停止鈕開出選單,「Force Quit…」要先在確認對話框確認才送 Ctrl-C;確認後停下,返回列表。
    /// 接著打開 workflow 卡看到摘要與各 phase,每個 phase 列出其中的 agent,可再打開 agent 的對話(#37 故事 37,G25)。
    /// 返回後 subagent 卡片:顯示標題、類型 · 模型、時長 · tokens · 工具數;點本體展開結果;箭頭開唯讀的 subagent 畫面。
    /// 最後(會改狀態,放最後)weather-app 卡在 Bash 權限,在手機核准(#762;HIG 20.7):核准卡顯示工具與指令、動作同尺寸且 ≥44pt;
    /// 點「允許一次」後顯示已回答。
    @MainActor
    func testForceQuitConfirmationThenWorkflowScreenThenSubagentCardThenAnsweringBashPermission() {
        let app = XCUIApplication.launchUITesting()
        app.openConversation(paneID: "w3:p1")
        let stop = app.element("composer.stop")
        XCTAssertTrue(stop.waitUntilExists(timeout: 10))

        stop.press(forDuration: 1.0)
        let menuItem = app.buttons["Force Quit…"]
        XCTAssertTrue(menuItem.waitUntilExists(timeout: 5), "長按沒有強制結束的選項")
        menuItem.tap()

        let confirm = app.buttons["stopBar.forceQuit.confirm"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "強制結束沒有先確認")
        XCTAssertTrue(app.staticTexts["Force Quit Codex?"].exists, "確認對話框標題不對")
        confirm.tap()

        XCTAssertTrue(app.element("conversation.working").waitUntilGone(timeout: 15), "強制結束後仍在工作")
        XCTAssertTrue(app.element("stopBar").waitUntilGone(timeout: 10), "強制結束後停止列還在")

        // 返回列表:在版面圖點方塊時版面圖自己先收掉(`popsOnChoose`),所以多 Pane 的 Tab 也是一次返回就回到列表。
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.chatListReady.waitUntilExists(timeout: 10), "沒有回到列表")
        openWeather(in: app)

        XCTAssertTrue(app.staticTexts["forecast-audit"].waitUntilExists(timeout: 10), "沒有 workflow 卡")
        XCTAssertTrue(app.staticTexts["1 of 3 agents done"].waitUntilExists(timeout: 10), "卡片沒有顯示 agent 進度")

        app.element("conversation.workflow.open").tap()
        XCTAssertTrue(app.element("workflow.summary").waitUntilExists(timeout: 10), "沒有打開 workflow 畫面")
        XCTAssertTrue(app.staticTexts["Check"].exists, "沒有 phase 標題")
        XCTAssertTrue(app.staticTexts["Review"].exists, "沒有第二個 phase")

        let agent = app.element("workflow.agent.aw0demo0000000001")
        XCTAssertTrue(agent.exists, "phase 裡沒有 agent 列")
        agent.tap()
        XCTAssertTrue(app.element("subagent.messages").waitUntilExists(timeout: 10), "沒有打開 workflow agent 的對話紀錄")
        XCTAssertTrue(message(containing: "Check that cached forecasts expire after an hour.", in: app).waitUntilExists(timeout: 5),
                      "agent 的對話紀錄內容不對")
        // agent 對話 → workflow 畫面 → 聊天。
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.element("workflow.summary").waitUntilExists(timeout: 10), "返回後沒有回到 workflow 畫面")
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.element("conversation.workflow.open").waitUntilExists(timeout: 10), "返回後沒有回到聊天")

        XCTAssertTrue(app.staticTexts["Check how the widget refreshes"].waitUntilExists(timeout: 10), "沒有 subagent 卡")
        XCTAssertTrue(app.staticTexts["Explore · sonnet"].exists, "說明行應是「類型 · 模型」")
        XCTAssertTrue(app.staticTexts["1m 6s · 21.5k tokens · 6 tool calls"].exists, "沒有時長 · tokens · 工具數")

        let subagentCard = app.element("conversation.subagent")
        subagentCard.waitUntilFrameStops()
        subagentCard.tap()
        XCTAssertTrue(app.element("conversation.subagent.result").waitUntilExists(timeout: 10), "點卡片沒有展開結果")

        let open = app.element("conversation.subagent.open")
        XCTAssertGreaterThanOrEqual(open.frame.width, 44)
        // 展開結果後對話跟著底部捲，箭頭可能被推到導覽列底下：捲回看得到再點。
        let navigationBottom = app.navigationBars.firstMatch.frame.maxY
        app.scrollUntil(maxDrags: 6, drag: { app.conversationList.swipeDown(velocity: .slow) },
                        done: { open.isHittable && open.frame.minY >= navigationBottom })
        open.tap()
        XCTAssertTrue(app.element("subagent.messages").waitUntilExists(timeout: 10), "沒有打開 subagent 畫面")
        // 每則訊息是一個 VoiceOver 元素(label 以「Agent:」開頭,#35),以內容比對。
        XCTAssertTrue(message(containing: "The timeline refreshes every 15 minutes and fetches each time.", in: app).waitUntilExists(timeout: 5),
                      "subagent 畫面沒有顯示它的對話紀錄")
        // subagent 畫面 → 聊天。
        app.buttons["BackButton"].firstMatch.tap()
        // Claude Code 的權限請求經 hook 送到手機(#762、#807)。
        let card = app.element("approval.card")
        XCTAssertTrue(card.waitUntilExists(timeout: 10), "返回後沒有回到聊天的核准卡")
        XCTAssertTrue(card.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Allow “Bash”?")).firstMatch.exists, "沒有問要不要允許哪個工具")
        XCTAssertTrue(card.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "swift test --filter ForecastTests")).firstMatch.exists, "沒有要執行的指令")

        // 核准卡是對話列表的一列:從 subagent 畫面返回後列表不在底部,先捲到動作整個看得到。
        let allow = app.element("approval.allowOnce")
        let deny = app.element("approval.deny")
        XCTAssertTrue(app.revealInConversation(deny), "捲不到「拒絕」")
        XCTAssertTrue(app.revealInConversation(allow), "捲不到「允許一次」")
        XCTAssertGreaterThanOrEqual(allow.frame.height, 44, "動作觸控目標不足 44pt")
        XCTAssertEqual(allow.frame.width, deny.frame.width, accuracy: 1, "同一組動作應同尺寸")

        // 拒絕並說明(#900):主機有 deny_reason 才有這一列;點開出現說明欄,還沒寫字時送出鈕停用。
        let denyWithReason = app.element("approval.denyWithReason")
        XCTAssertTrue(app.revealInConversation(denyWithReason), "有 deny_reason 的主機沒有「拒絕並說明」")
        denyWithReason.tap()
        XCTAssertTrue(app.element("approval.reason.field").waitUntilExists(timeout: 5), "點了沒有展開說明欄")
        let sendReason = app.element("approval.reason.send")
        XCTAssertTrue(sendReason.waitUntilExists(timeout: 5))
        XCTAssertFalse(sendReason.isEnabled, "沒寫理由時送出鈕不該能按")
        XCTAssertTrue(app.revealInConversation(allow), "展開說明欄後捲不到「允許一次」")

        allow.tap()

        XCTAssertTrue(allow.waitUntilGone(timeout: 10), "回答後動作應消失")
        XCTAssertTrue(card.waitUntilGone(timeout: 10), "回答後核准卡應整張收掉")
        XCTAssertFalse(app.element("approval.resolution").exists, "回答後不該再有結果樣式")
        XCTAssertFalse(app.element("prompt.answered").exists || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "You chose")).firstMatch.exists, "回答後最底不該留「你選了…」回音")
    }
}
