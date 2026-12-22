import XCTest

/// 對話標題列資訊、重新載入、停止列(#44、#220)、工作中指示;強制結束的確認併在 `DelegationUITests`(同一次啟動,Demo 的 notes 一次啟動只能停一次)。資料來自 Demo 主機:停止只送到 Demo 的假 agent。
final class ConversationHeaderUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 工作中(#220):輸入卡片最上面有停止列，送出鈕照舊。
    /// 點停止送 Esc:停止中顯示並念「Stopping…」(狀態列,不是按鈕),停下後顯示「Stopped」,約 2 秒後停止列收起、工作中指示消失。
    @MainActor
    func testWorkingAgentStopsFromStopBar() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w3:p1", viaLink: true)

        let working = app.element("conversation.working")
        XCTAssertTrue(working.waitUntilExists(timeout: 10), "工作中沒有指示")
        XCTAssertFalse(app.element("conversation.stop").exists, "標題列不該再有停止")

        let stop = app.element("composer.stop")
        XCTAssertTrue(stop.waitUntilExists(timeout: 5), "工作中沒有輸入框內的停止鈕")
        XCTAssertEqual(stop.label, "Stop Codex")
        XCTAssertFalse(app.element("composer.send").exists, "輸入框沒文字時動作鈕應是停止、不是送出")
        XCTAssertFalse(app.element("stopBar.stop").exists, "停止列不該再有停止鈕")
        XCTAssertGreaterThanOrEqual(stop.frame.width, 44)
        XCTAssertGreaterThanOrEqual(stop.frame.height, 44)

        // 點開鍵盤就換成送出(不等打字);打字、清空都維持送出;收起鍵盤且沒有內容才回到停止。
        let field = app.element("composer.text")
        field.tap()
        XCTAssertTrue(app.element("composer.send").waitUntilExists(timeout: 5), "點開鍵盤後動作鈕沒有變成送出")
        XCTAssertFalse(stop.exists, "點開鍵盤後停止鈕還在")
        field.typeEnglish("x")
        field.typeEnglish(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(app.element("composer.send").exists, "鍵盤還在時清空文字不該回到停止")
        app.dismissKeyboard()
        XCTAssertTrue(stop.waitUntilExists(timeout: 5), "收起鍵盤且沒有內容後沒有回到停止")

        // 工作中只有一顆膠囊(同一資訊只出現一處);背景 agents 列已移除，清單在「⋯」→ 背景子 Agent。
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "conversation.working").count, 1, "工作中應只出現一處")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "stopBar").count, 1, "膠囊應只有一顆")
        XCTAssertFalse(app.element("agentsBar").exists, "背景 agents 列已併進工作中膠囊與「⋯」選單")
        // 工作中膠囊浮在輸入框上方，在左右 16pt 邊界內(不是貼齊螢幕的色塊)。
        let bar = app.element("stopBar")
        let card = app.element("composer.card")
        XCTAssertTrue(card.waitUntilExists(timeout: 5), "輸入框沒有玻璃卡片")
        XCTAssertLessThanOrEqual(bar.frame.maxY, card.frame.minY + 1, "膠囊應在輸入框上方")
        XCTAssertGreaterThanOrEqual(bar.frame.minX, 15, "膠囊超出左右邊界")

        stop.tap()
        // 模擬 UI 查詢被卡住(#740):app 主執行緒被佔住時,取快照的檢查要等它,等到回來「已停止」早已自動收起。
        // 結果要能撐過這段卡頓(UI 測試下結果停留時間較長),等待才是確定性的。
        Thread.sleep(forTimeInterval: 4)

        let stopping = app.element("stopBar.stopping")
        // 「停止中不能重按」由 ConversationHeaderTests 守(停止中不到 1 秒,UI 測試量 isEnabled 會找不到元素)。
        let result = app.element("stopBar.result")
        // 停止中不到 1 秒：用輪詢等「停止中」或「結果」其中之一出現(快的話停止中已過,直接是結果),不在點完立刻只查一次。
        XCTAssertTrue(UITestWait.until(timeout: 10) { stopping.exists || result.exists }, "按下後沒有顯示停止中或結果")

        XCTAssertTrue(result.waitUntilExists(timeout: 10), "停下後沒有顯示結果")
        XCTAssertTrue(result.label.contains("Stopped"), "結果應該是已停止：\(result.label)")
        XCTAssertTrue(app.element("stopBar").waitUntilGone(timeout: 10), "已停止沒有自動收起")
        XCTAssertTrue(working.waitUntilGone(timeout: 5), "停下後指示沒有消失")
    }

    /// 聊天右上的用量環固定只顯示 Context(#1500):VoiceOver 句子是「Usage: Context N%」,或讀不到時只有「Usage」,
    /// 不會出現 5 小時、每週;環沒有數字時仍可點開用量 sheet。規則在 `UsageSummaryTests`。
    @MainActor
    func testUsageRingShowsOnlyContext() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", viaLink: true)
        let ring = app.buttons["conversation.usage"].firstMatch
        XCTAssertTrue(ring.waitUntilExists(timeout: 15), "沒有用量環")
        // 必須讀到 Context 數字(不接受空環的「Usage」),斷言才不會恆真。
        XCTAssertTrue(
            UITestWait.until(timeout: 15) { ring.label.hasPrefix("Usage: Context ") },
            "用量環句子不是 Context:\(ring.label)")
        XCTAssertFalse(ring.label.contains("Weekly") || ring.label.contains("5 Hours"), "用量環不該取方案用量:\(ring.label)")
        ring.tap()
        XCTAssertTrue(app.element("conversation.panel").waitUntilExists(timeout: 5), "點用量環沒有開出面板")
    }

    /// 聊天用量面板的「開啟用量讀取」(#1267):Antigravity 還沒開用量讀取時,按它收掉面板、切到設定 tab,推入該主機的 Agent 頁(返回回到主機頁)。
    /// 規則的單元測試是 `TopNavigationModel.openAgentSettings`;這裡守畫面真的接上。
    @MainActor
    func testUsagePanelOpensAgentSettingsWhenReadingIsOff() {
        let host = "5EED0000-0000-4000-8000-000000000001"
        let app = XCUIApplication.launchUITestingConversation(paneID: "w4:p1", host: host, flags: [.seedHost, .demoAntigravity])
        app.buttons["conversation.usage"].firstMatch.tap()
        XCTAssertTrue(app.element("conversation.panel").waitUntilExists(timeout: 5), "點用量環沒有開出面板")
        let open = app.buttons["usage.sheet.openAgents"]
        XCTAssertTrue(app.scrollIntoView(open, search: .down, limit: 8, timeout: 10), "面板沒有「Turn On Usage Reading」")
        open.tap()
        XCTAssertTrue(app.switches["hosts.agents.agy"].waitUntilExists(timeout: 10), "沒有開出該主機詳細頁並捲到 Agent 區")
        XCTAssertTrue(app.element("conversation.panel").waitUntilGone(timeout: 5), "面板沒有收掉")
    }

    /// 聊天面板的方案用量(#743):和主機頁同一個圓環卡(5 小時、7 天各一張,順序固定),XXXL 字級不超出螢幕;
    /// Context 也是圓環卡(#873)。資料來自 Demo 主機的 Codex。
    @MainActor
    func testUsagePanelShowsRingCardsAtXXXL() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w3:p1", contentSize: "UICTContentSizeCategoryXXXL", viaLink: true)
        app.buttons["conversation.usage"].firstMatch.tap()
        XCTAssertTrue(app.element("conversation.panel").waitUntilExists(timeout: 5), "點用量環沒有開出面板")
        let fiveHour = app.element("usage.sheet.fiveHour")
        XCTAssertTrue(app.scrollIntoView(fiveHour, search: .both, limit: 10, timeout: 10), "面板的方案用量沒有 5 小時圓環卡")
        XCTAssertTrue(fiveHour.label.hasPrefix("Codex, 5 Hours, "), "圓環卡的 VoiceOver 句子不對:\(fiveHour.label)")
        XCTAssertTrue(fiveHour.label.contains("Resets"), "圓環卡沒有重置時間:\(fiveHour.label)")
        XCTAssertLessThanOrEqual(fiveHour.frame.maxX, app.frame.maxX, "XXXL 時圓環卡超出螢幕")
        let week = app.element("usage.sheet.week")
        XCTAssertTrue(app.scrollIntoView(week, search: .down, limit: 10, timeout: 5), "面板的方案用量沒有 7 天圓環卡")
        // Context 區塊仍在(這個聊天有或還沒回報 context 都算);有回報時也是圓環卡(#873)。
        let context = app.element("usage.sheet.context")
        let contextEmpty = app.element("usage.sheet.context.empty")
        XCTAssertTrue(
            UITestWait.until(timeout: 5) { context.exists || contextEmpty.exists } || app.scrollIntoView(context, search: .up, limit: 10, timeout: 5)
                || contextEmpty.exists,
            "面板的 Context 區塊不見了")
        if context.exists {
            XCTAssertTrue(context.label.hasPrefix("Context, "), "Context 圓環卡的 VoiceOver 句子不對:\(context.label)")
            XCTAssertLessThanOrEqual(context.frame.maxX, app.frame.maxX, "XXXL 時 Context 圓環卡超出螢幕")
        }
        XCTAssertFalse(app.element("planUsage.host").exists, "不該有單獨的用量頁")
    }
}
