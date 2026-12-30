import XCTest

/// 對話閱讀(行為規格 F5)。資料來自 Demo 主機的 Claude Code 對話紀錄，走正式程式路徑。
final class ConversationUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func openLedger() -> XCUIApplication {
        XCUIApplication.launchUITestingConversation(paneID: "w1:p1")
    }

    @MainActor
    private func openLedgerShowingOtherAgentsWaiting() -> XCUIApplication {
        XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.showOtherAgentsWaiting])
    }

    /// 另有 Agent 等你(#893):Demo 的 weather-app 有待核准的 Bash 權限,在 ledger 的輸入列上方出現列,
    /// 點開就地允許後列消失(會改 weather-app 的狀態,不併進日常組)。
    @MainActor
    func testOtherAgentsWaitingRowAnswersInPlace() {
        let app = openLedgerShowingOtherAgentsWaiting()
        let row = app.element("conversation.otherAgentsWaiting")
        XCTAssertTrue(row.waitUntilExists(timeout: 15), "有其他 Agent 待核准時沒有「另有 Agent 等你」列")
        row.tap()
        XCTAssertTrue(app.element("conversation.otherAgentsWaiting.sheet").waitUntilExists(timeout: 5), "點列沒有開出 sheet")
        let label = app.element("conversation.otherAgentsWaiting.label")
        XCTAssertTrue(label.waitUntilExists(timeout: 5), "卡片上方沒有標示是哪個 Agent")
        XCTAssertTrue(label.label.contains("weather-app"), "標示不是那個 Agent 的 workspace:\(label.label)")
        let allow = app.element("approval.allowOnce")
        XCTAssertTrue(allow.waitUntilExists(timeout: 5), "sheet 裡沒有核准卡")
        allow.tap()
        XCTAssertTrue(
            row.wait(for: NSPredicate(format: "exists == false"), timeout: 10), "回答後列沒有消失")

        // 多題提問也要能在 sheet 裡答完並送出(題號分頁與送出鈕在 QuestionDock,sheet 內曾沒畫它而卡在確認頁)。
        // 同一次啟動接著做:在 ledger 開「ask many」,回列表改開 notes,從那裡的「另有 Agent 等你」sheet 回答。
        let field = app.element("composer.text")
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "ledger 沒有輸入框")
        field.tap()
        field.typeEnglish("ask many")
        app.element("composer.send").tap()
        XCTAssertTrue(app.element("question.card").waitUntilExists(timeout: 15), "ledger 沒有提問卡")
        app.goBackOnePage()
        app.openConversation(paneID: "w3:p1")
        XCTAssertTrue(row.waitUntilExists(timeout: 15), "notes 的聊天沒有「另有 Agent 等你」列")
        row.tap()
        XCTAssertTrue(app.element("conversation.otherAgentsWaiting.sheet").waitUntilExists(timeout: 5), "點列沒有開出 sheet")
        let first = app.element("question.option.0")
        XCTAssertTrue(first.waitUntilExists(timeout: 5), "sheet 裡沒有第 1 題")
        first.tap()  // 單選:自動前進
        let second = app.element("question.option.0")
        XCTAssertTrue(second.waitUntilExists(timeout: 5), "sheet 裡沒有第 2 題")
        second.tap()  // 多選:選完按 Continue
        let next = app.buttons["Continue"].firstMatch
        XCTAssertTrue(next.waitUntilExists(timeout: 5), "sheet 裡第 2 題沒有 Continue")
        next.tap()
        let third = app.element("question.option.0")
        XCTAssertTrue(third.waitUntilExists(timeout: 5), "sheet 裡沒有第 3 題")
        third.tap()  // 單選:前進到確認頁
        XCTAssertTrue(app.element("question.review.0").waitUntilExists(timeout: 5), "sheet 裡沒有走到確認頁")
        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitUntilExists(timeout: 5), "sheet 的確認頁沒有送出鈕")
        send.tap()
        XCTAssertTrue(
            row.wait(for: NSPredicate(format: "exists == false"), timeout: 10), "送出多題答案後列沒有消失")

        // 只能在終端機回答的提問:sheet 裡「到終端機回答」只能有一處(卡片已說明,嵌入的 dock 不再重複)。
        app.goBackOnePage()
        app.openConversation(paneID: "w1:p1")
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "回到 ledger 後沒有輸入框")
        // 剛答的三題直接顯示在對話裡,不收在工具步驟的收合列(#1593)。
        XCTAssertTrue(
            app.element("conversation.questionResult").waitUntilExists(timeout: 10), "對話裡沒有直接顯示提問的題目與答案")
        XCTAssertTrue(
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "How large should the chart be?")).firstMatch.exists, "第 3 題沒有直接顯示")
        // 送出時已經在電腦上答掉:說明先出現、可以關閉,沒關也會自己消失。
        field.tap()
        field.typeEnglish("ask race")
        app.element("composer.send").tap()
        let raced = app.element("question.option.0")
        XCTAssertTrue(raced.waitUntilExists(timeout: 15), "ledger 沒有「ask race」的提問卡")
        XCTAssertFalse(app.element("question.card.dismiss").exists, "還在等回答的卡不該有關閉鈕")
        raced.tap()
        XCTAssertTrue(app.element("question.resolution").waitUntilExists(timeout: 10), "別處先答時沒有說明")
        XCTAssertTrue(app.element("question.card.dismiss").exists, "說明不能關閉")
        XCTAssertTrue(app.element("question.card").waitUntilGone(timeout: 15), "說明沒有自動消失")
        field.tap()
        field.typeEnglish("ask terminal")
        app.element("composer.send").tap()
        XCTAssertTrue(app.element("question.terminalOnly").waitUntilExists(timeout: 15), "ledger 沒有只能在終端機回答的提問卡")
        app.goBackOnePage()
        app.openConversation(paneID: "w3:p1")
        XCTAssertTrue(row.waitUntilExists(timeout: 15), "notes 的聊天沒有「另有 Agent 等你」列(終端機提問)")
        row.tap()
        XCTAssertTrue(app.element("question.terminalOnly").waitUntilExists(timeout: 5), "sheet 裡沒有終端機回答的說明")
        let hints = app.staticTexts.matching(NSPredicate(format: "label == %@", "Answer this in the terminal."))
        XCTAssertEqual(hints.count, 1, "sheet 裡「到終端機回答」的提示應該只有一處")
    }

    /// Codex 手機核准與提問(#1048,`-demoCodexRequests`):notes(Codex,w3:p1)一開始有 Bash 核准卡——
    /// 有指令與工作資料夾、只有「允許一次」與「拒絕」(沒有 Claude 的選項);允許後接著一張提問卡——選項在、沒有「先討論」;
    /// 選一個選項後卡片結束(會改 notes 的狀態,不併進日常組)。
    @MainActor
    func testCodexApprovalThenQuestionCards() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w3:p1", flags: [.demoCodexRequests])
        let allow = app.element("approval.allowOnce")
        XCTAssertTrue(allow.waitUntilExists(timeout: 15), "Codex 的聊天沒有核准卡")
        XCTAssertTrue(app.element("approval.input").exists, "核准卡沒有顯示指令")
        XCTAssertTrue(app.element("approval.workingFolder").exists, "核准卡沒有顯示工作資料夾")
        XCTAssertTrue(app.element("approval.deny").exists, "核准卡沒有「拒絕」")
        XCTAssertFalse(app.element("approval.option.0").exists, "Codex 的核准不該有 Claude 的選項")
        allow.tap()

        let option = app.element("question.option.0")
        XCTAssertTrue(option.waitUntilExists(timeout: 10), "允許後沒有接著出現提問卡")
        XCTAssertFalse(app.element("question.discuss").exists, "Codex 的提問不該有「先討論」")
        XCTAssertFalse(app.element("question.custom").exists, "題目不能自訂答案時不該有「其他」輸入(allow_other=false)")
        option.tap()
        XCTAssertTrue(
            option.wait(for: NSPredicate(format: "exists == false"), timeout: 10), "選了選項後提問卡沒有結束")
        XCTAssertFalse(app.element("question.resolution").exists, "回答後不該再有結果樣式")
        XCTAssertFalse(app.element("question.card").exists, "回答後提問卡應該整張收掉")
        XCTAssertFalse(app.element("prompt.answered").exists || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "You chose")).firstMatch.exists, "回答後最底不該留「你選了…」回音")
    }

    /// 送出的訊息：還沒確認的回音，或對話紀錄已確認的使用者泡泡(追蹤可能立刻讀到，#165)。
    @MainActor
    private func sentMessage(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// 閱讀(共用啟動的 ledger):使用者泡泡、skill、工具串摘要、表格與程式碼(#351:不超出視窗寬度)、
    /// 只有 http(s) 連結可點(R-V03)、程式碼複製鈕(≥44pt)與每輪開頭的 Agent 頭像與名稱。
    /// 最後才點開工具串(會改版面),再接送出訊息(輸入框空白時送出鈕停用、送出後回音與回覆)。
    /// 原本 6 個測試合併(#374),再併入頂列膠囊、輸入框對齊、送出(訊息依段落朗讀與跨段拷貝為 Markdown 另成一條,#768、#830)。
    @MainActor
    func testConversationHeaderComposerMessagesRenderingAndSending() {
        let app = XCUIApplication.launchUITesting()
        // 列表上不再有註記卡與註記清單(#268,原型沒有);註記只在聊天裡。
        let ledger = app.element("spaces.tab.demo/w1:t1")
        XCTAssertTrue(app.reveal(ledger), "列表沒有 ledger")
        XCTAssertFalse(app.buttons["youShouldKnow.summary"].exists, "列表不該有註記卡")
        app.openConversation(paneID: "w1:p1", host: "demo")

        // 頂列右上是 [用量環｜終端機｜⋯](#617、#844):沒有 Inspector 開關鈕,三顆依序並排(系統合成一顆膠囊)。
        let ring = app.buttons["conversation.usage"].firstMatch
        let terminal = app.buttons["terminal.open"].firstMatch
        let more = app.buttons["conversation.more"].firstMatch
        XCTAssertTrue(ring.waitUntilExists(timeout: 15), "沒有用量環")
        XCTAssertTrue(terminal.waitUntilExists(timeout: 5), "頂列沒有終端機按鈕(#844)")
        XCTAssertTrue(more.exists, "沒有「⋯」")
        XCTAssertFalse(app.buttons["conversation.inspectorToggle"].exists, "不該有 Inspector 開關鈕")
        XCTAssertLessThanOrEqual(ring.frame.maxX, terminal.frame.minX + 1, "用量環應該在終端機按鈕左邊並排")
        XCTAssertLessThanOrEqual(terminal.frame.maxX, more.frame.minX + 1, "終端機按鈕應該在「⋯」左邊並排")
        // 同一個 ToolbarItemGroup 由系統合成一顆膠囊:三顆同高、垂直置中對齊,相鄰間距是膠囊內的間距(不是兩個獨立工具列項目的距離)。
        // XCUITest 看不到合成後的玻璃形狀,以 frame 關係佐證。
        for (left, right, name) in [(ring, terminal, "用量環與終端機"), (terminal, more, "終端機與「⋯」")] {
            XCTAssertEqual(left.frame.midY, right.frame.midY, accuracy: 2, "\(name)垂直沒有對齊")
            XCTAssertEqual(left.frame.height, right.frame.height, accuracy: 4, "\(name)不同高")
            XCTAssertLessThanOrEqual(right.frame.minX - left.frame.maxX, 24, "\(name)間距太大,不像同一顆膠囊")
        }
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists, back.frame.maxX < ring.frame.minX {
            XCTAssertGreaterThan(ring.frame.minX - back.frame.maxX, terminal.frame.minX - ring.frame.maxX, "用量環離返回鈕比離終端機按鈕還近")
        }

        // 輸入卡片離左右邊緣 12pt(比訊息的 16pt 各寬 4pt,#512);輸入框浮在內容上，不貼齊螢幕邊緣。
        XCTAssertTrue(app.element("conversation.agent").waitUntilExists(timeout: 10))
        let card = app.element("composer.card")
        XCTAssertTrue(card.waitUntilExists(timeout: 5), "輸入框沒有玻璃卡片")
        let screen = app.windows.firstMatch.frame
        XCTAssertEqual(card.frame.minX, 12, accuracy: 1, "輸入框左緣不是 12pt(比內容寬 4pt,#512)")
        XCTAssertEqual(screen.maxX - card.frame.maxX, 12, accuracy: 1, "輸入框右緣不是 12pt(比內容寬 4pt,#512)")
        XCTAssertLessThan(card.frame.maxY, screen.maxY, "輸入框應浮在畫面底部上方")

        // 註記動作(You should know,#23):輸入列上方的註記,動作排成一列(略過是標題列右上的 ✕),不直排佔掉對話;
        // 註記在時建議卡不同時出現。「略過 → 註記消失 → 建議卡出現」由 testComposerAndKeyboard 守;「在聊天中討論」在送出之後(本測試最後)。
        let note = app.element("youShouldKnow.note")
        XCTAssertTrue(note.waitUntilExists(timeout: 15), "聊天輸入列上方沒有註記")
        XCTAssertTrue(note.label.contains("Decimal keeps cents exact"))
        let learnMore = app.buttons["youShouldKnow.learnMore"]
        let knewIt = app.buttons["youShouldKnow.knewIt"]
        let discuss = app.buttons["youShouldKnow.discuss"]
        let dismiss = app.buttons["youShouldKnow.dismiss"]
        for button in [learnMore, knewIt, discuss, dismiss] {
            XCTAssertTrue(button.exists, "註記少了動作 \(button.identifier)")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(button.identifier) 觸控目標不到 44pt")
        }
        XCTAssertEqual(learnMore.frame.midY, knewIt.frame.midY, accuracy: 1, "動作沒有排成一列")
        XCTAssertEqual(knewIt.frame.midY, discuss.frame.midY, accuracy: 1, "動作沒有排成一列")
        XCTAssertLessThan(dismiss.frame.midY, note.frame.minY, "略過不在標題列")
        XCTAssertFalse(app.element("conversation.suggestion").exists, "註記與建議卡同時出現")

        XCTAssertTrue(app.revealInConversation(app.element("conversation.user")), "沒有使用者泡泡")
        // VoiceOver:每則訊息是一個元素(作者 + 內容 + 時間一次念完),不是每段文字各自一個(HIG 20.5)。
        // 合成一個元素：在 accessibility tree 是一個 StaticText,label 依序是作者、內容、時間。
        let user = app.element("conversation.user")
        XCTAssertEqual(user.elementType, .staticText, "使用者泡泡不是單一元素:\(user.debugDescription)")
        XCTAssertTrue(user.label.hasPrefix("Your message"), user.label)
        XCTAssertTrue(user.label.contains("Tidy up the CSV export"), user.label)
        XCTAssertTrue(user.label.hasSuffix("PM") || user.label.hasSuffix("AM"), "沒有念時間:\(user.label)")
        // Agent 訊息依段落朗讀(#768):每段一個元素,第一段開頭念「Agent」,程式碼與表格各自可操作。
        let agentMessage = agentParagraph(containing: "start by running the export tests", in: app)
        XCTAssertTrue(agentMessage.waitUntilExists(timeout: 10), "沒有那則 agent 訊息")
        XCTAssertEqual(agentMessage.elementType, .staticText, "agent 段落不是單一元素:\(agentMessage.debugDescription)")
        XCTAssertTrue(agentMessage.label.hasPrefix("Agent"), agentMessage.label)
        XCTAssertGreaterThan(agentMessage.label.count, 20, "agent 訊息沒有念出內容:\(agentMessage.label)")

        XCTAssertTrue(app.staticTexts["Loaded skill: tdd"].exists, "skill 沒有顯示成「Loaded skill」")
        XCTAssertTrue(app.staticTexts["Edited 1 file · 3 steps"].exists, "工具串沒有收合成一行摘要")
        XCTAssertTrue(app.element("conversation.table").exists, "沒有表格")
        XCTAssertTrue(app.element("conversation.beginning").exists, "頂端沒有「對話開頭」")

        XCTAssertTrue(app.links["RFC 4180"].waitUntilExists(timeout: 5), "https 連結不可點")
        XCTAssertFalse(app.links["the README"].exists, "file:// 連結不該可點")

        let header = app.element("conversation.agent.header")
        XCTAssertTrue(header.waitUntilExists(timeout: 10), "Agent 回覆開頭沒有頭像與名稱")
        XCTAssertTrue(app.staticTexts["Claude Code"].exists, "開頭沒有 Agent 名稱")

        let copy = app.element("conversation.code.copy")
        XCTAssertTrue(copy.waitUntilExists(timeout: 10), "程式碼區塊沒有複製鈕")
        XCTAssertEqual(copy.label, "Copy Code")
        // 圓角框裁切後座標有浮點誤差(43.9999…),容許 0.01pt。
        XCTAssertGreaterThanOrEqual(copy.frame.width, 43.99)
        XCTAssertGreaterThanOrEqual(copy.frame.height, 43.99)
        XCTAssertTrue(app.scrollViews["conversation.code"].exists, "程式碼區塊不在自己的橫捲容器內")

        let window = app.windows.firstMatch
        let table = app.element("conversation.table")
        XCTAssertTrue(app.revealInConversation(table), "沒有表格")
        XCTAssertLessThanOrEqual(table.frame.maxX, window.frame.maxX + 1, "表格超出畫面右緣")
        XCTAssertGreaterThanOrEqual(table.frame.minX, window.frame.minX - 1, "表格超出畫面左緣")
        let code = app.scrollViews["conversation.code"]
        XCTAssertTrue(app.revealInConversation(code), "沒有程式碼區塊")
        XCTAssertLessThanOrEqual(code.frame.maxX, window.frame.maxX + 1, "程式碼區塊超出畫面右緣")
        XCTAssertGreaterThanOrEqual(code.frame.minX, window.frame.minX - 1, "程式碼區塊超出畫面左緣")

        let summary = app.staticTexts["Edited 1 file · 3 steps"]
        XCTAssertTrue(app.revealInConversation(summary), "找不到工具串摘要")
        // 上下版面的輸入列較高(#187),摘要可能在導覽列底下：一小段一小段往回捲，直到摘要在可見範圍上緣。
        let navigationBottom = app.navigationBars.firstMatch.frame.maxY
        app.scrollUntil(maxDrags: 6, drag: {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
                .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.26)))
        }, done: { summary.isHittable && summary.frame.minY >= navigationBottom + 8 })
        summary.tap()
        XCTAssertTrue(app.staticTexts["Edit"].waitUntilExists(timeout: 5), "展開後沒有看到每個呼叫")

        // 跨段選取與拷貝為 Markdown(#768)另成一條 `testSelectAcrossParagraphsAndCopyAsMarkdown`(#830)。

        // 送出(接在閱讀之後,不讀閱讀段留下的狀態;原本 3 個測試合併,#374):輸入框清空、回音出現,
        // agent 收下後對話紀錄接上回覆、回音消失;送出後立刻收起鍵盤(#329)。
        let text = app.element("composer.text")
        let send = app.element("composer.send")
        XCTAssertTrue(text.waitUntilExists(timeout: 10), "沒有輸入框")
        XCTAssertFalse(send.isEnabled, "空白時送出鈕應停用")
        XCTAssertHitTarget(send)

        text.tap()
        text.typeEnglish("Add a header row too?")
        XCTAssertTrue(send.isEnabled)
        XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有叫出來")
        send.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "送出後鍵盤沒有收起")
        XCTAssertEqual(text.value as? String ?? "", "", "送出後輸入框應清空")
        app.dismissKeyboard()
        // 追蹤可能立刻讀到對話紀錄(#165):回音很快被確認，所以回覆接上也算。
        let echoOrReply = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ OR (identifier == 'conversation.agent' AND label CONTAINS 'This is the demo host')",
            "Add a header row too?")).firstMatch
        XCTAssertTrue(echoOrReply.waitUntilExists(timeout: 5), "沒有回音")
        // agent 訊息是一個元素，label 以「Agent:」開頭(#35)。
        let reply = app.descendants(matching: .any).matching(identifier: "conversation.agent")
            .matching(NSPredicate(format: "label CONTAINS 'This is the demo host'")).firstMatch
        XCTAssertTrue(reply.waitUntilExists(timeout: 15), "對話紀錄沒有接上 agent 的回覆")
        XCTAssertTrue(app.element("conversation.echo").waitUntilGone(timeout: 5), "對話紀錄確認後回音應消失")

        // 在聊天中討論(先同意)把註記放進輸入框,註記消失(輸入框此時是空的)。
        discuss.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitUntilExists(timeout: 5), "沒有詢問同意")
        let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        // 主機服務不回報主機上的使用者,同意說明不再帶使用者名稱(#783);說明會改什麼、可以還原。
        XCTAssertTrue(message.contains("notes on this host") && message.contains("undo"), "沒說明會改什麼、怎麼還原:\(message)")
        alert.buttons["Allow"].firstMatch.tap()
        text.expectValue(containing: "Here is a note offered by a side agent", timeout: 5)
        XCTAssertTrue(note.waitUntilGone(timeout: 10), "註記沒有消失")
    }

    // MARK: - 已送出圖片情境(`-demoSentImages`,#428:手機沒有副本，經主機讀回縮圖)

    /// 使用者送出的三張圖：兩張經主機取檔讀回縮圖、可點開圖片檢視器;一張已被主機清掉，顯示「主機上已找不到」。
    @MainActor
    func testSentImagesReadBackFromHost() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.demoSentImages])
        XCTAssertTrue(app.conversationList.waitUntilExists(timeout: 10), "對話沒有開啟")
        let thumbnail = app.element("conversation.sentImage.thumbnail")
        XCTAssertTrue(app.revealInConversation(thumbnail), "已送出的圖片沒有經主機讀回縮圖")
        XCTAssertTrue(
            app.element("conversation.sentImage.note").waitUntilExists(timeout: 10), "被主機清掉的圖片沒有說明")
        thumbnail.tap()
        // 圖片檢視器(#426):同一則訊息還在主機的兩張圖(被清掉的那張不進清單);頁數、左右切換、分享、下滑關閉。
        XCTAssertTrue(app.element("imageViewer").waitUntilExists(timeout: 5), "點縮圖沒有開圖片檢視器")
        XCTAssertEqual(app.element("imageViewer.pageLabel").label, "Image 1 of 2")
        XCTAssertTrue(app.element("imageViewer.share").waitUntilExists(timeout: 10), "讀到圖後沒有分享鈕")
        let image = app.element("imageViewer.image")
        XCTAssertTrue(image.waitUntilExists(timeout: 5))
        image.swipeLeft()
        XCTAssertTrue(app.element("imageViewer.pageLabel").waitForLabel("Image 2 of 2", timeout: 5), "左滑沒有切到第 2 張")
        image.swipeRight()
        XCTAssertTrue(app.element("imageViewer.pageLabel").waitForLabel("Image 1 of 2", timeout: 5), "右滑沒有回到第 1 張")
        app.element("imageViewer.image").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: image.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(app.element("imageViewer").waitUntilGone(timeout: 5), "下滑沒有關閉圖片檢視器")

        // 使用者送出的兩份檔案(#429):一份經主機讀回縮小檔案卡片(大小、點開以 QuickLook),一份已被主機清掉顯示說明。
        let size = app.element("conversation.userFile.size")
        XCTAssertTrue(app.revealInConversation(size), "使用者送出的檔案沒有顯示大小")
        XCTAssertTrue(app.element("conversation.userFile.note").waitUntilExists(timeout: 10), "被主機清掉的檔案沒有說明")
        app.buttons["conversation.userFile"].firstMatch.tap()
        XCTAssertTrue(app.otherElements["QLPreviewControllerView"].waitUntilExists(timeout: 10), "點檔案卡片沒有以 QuickLook 開啟")
    }

    // MARK: - 檔案情境(`-demoAgentFiles`:ledger 的對話換成寫檔、讀圖、提到主機路徑的一段)

    /// 略過 ledger 輸入列上方的 You should know 註記(第一次要同意)。
    @MainActor
    private func dismissNote(in app: XCUIApplication) {
        let note = app.element("youShouldKnow.note")
        XCTAssertTrue(note.waitUntilExists(timeout: 15), "ledger 沒有註記")
        app.buttons["youShouldKnow.dismiss"].tap()
        let allow = app.alerts.firstMatch.buttons["Allow"].firstMatch
        XCTAssertTrue(allow.waitUntilExists(timeout: 5), "略過註記沒有詢問同意")
        allow.tap()
        XCTAssertTrue(note.waitUntilGone(timeout: 10), "略過後註記沒有消失")
    }

    /// QuickLook 預覽的導覽列。iOS 27 的標題是不含副檔名的檔名(旁邊有選單箭頭),以開頭比對(#251)。
    @MainActor
    private func quickLookBar(named stem: String, in app: XCUIApplication) -> XCUIElement {
        app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", stem)).firstMatch
    }

    /// 關閉 QuickLook:iOS 27 是導覽列左上的 ✕(舊版是「Done」)。
    @MainActor
    private func closeQuickLook(_ bar: XCUIElement) {
        let done = bar.buttons["Done"].firstMatch
        (done.exists ? done : bar.buttons.firstMatch).tap()
    }

    /// 被截斷的工具輸出(#901,單一啟動):展開後「讀取全文」,全文在 sheet 分頁讀回(超過摘錄的行也看得到),關閉後回到對話。
    /// 分頁、失敗重試、取消與上限由 `ToolOutputModelTests` 守。
    @MainActor
    func testToolOutputReadFull() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.demoLongToolOutput])
        XCTAssertTrue(app.conversationList.waitUntilExists(timeout: 10), "對話沒有開啟")
        dismissNote(in: app)

        let run = app.element("conversation.toolRun")
        XCTAssertTrue(app.revealInConversation(run), "沒有工具串")
        XCTAssertFalse(app.buttons["Read Full Output"].exists, "展開前不該有「讀取全文」")
        // 整張收合卡都是點按範圍(#1560):高度至少 44pt,點右上角的內距(標頭按鈕以外)也要展開。
        XCTAssertGreaterThanOrEqual(run.frame.height, 44, "收合的工具串卡片太矮")
        run.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: run.frame.width - 3, dy: 3)).tap()
        let step = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Bash")).firstMatch
        XCTAssertTrue(step.waitUntilExists(timeout: 5), "展開工具串後沒有 Bash 步驟")
        step.tap()
        // 列內的子元素繼承工具串的 identifier,所以用標題找。
        let readFull = app.buttons["Read Full Output"]
        XCTAssertTrue(app.revealInConversation(readFull), "截斷的輸出展開後沒有「讀取全文」")
        readFull.tap()

        XCTAssertTrue(app.element("conversation.toolOutput.text").waitUntilExists(timeout: 10), "沒有開出全文畫面")
        XCTAssertTrue(app.element("conversation.toolOutput.loading").waitUntilGone(timeout: 30), "全文一直在載入")
        XCTAssertFalse(app.element("conversation.toolOutput.limited").exists, "不該超過上限")
        XCTAssertFalse(app.element("conversation.toolOutput.retry").exists, "不該失敗")
        // 第 50 行在摘錄(20 行)之外:全文讀回來才看得到。
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "step 0050 compiling module")).firstMatch.waitUntilExists(timeout: 5),
            "全文沒有摘錄之外的行")
        app.element("conversation.toolOutput.close").tap()
        XCTAssertTrue(app.element("conversation.toolOutput.text").waitUntilGone(timeout: 5), "關不掉全文畫面")
        XCTAssertTrue(app.conversationList.exists)
    }

    /// 檔案卡片的「在檔案中顯示」(#1142):長按卡片選單切到檔案 tab、開到所在資料夾(返回鏈:ledger › Sources › Ledger),
    /// 資料夾裡看得到那個檔案;一層一層返回回到家目錄。顯示條件在 `RevealInFilesRuleTests`。
    @MainActor
    func testRevealInFilesFromAgentFileCard() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.demoAgentFiles])
        XCTAssertTrue(app.conversationList.waitUntilExists(timeout: 10), "對話沒有開啟")
        dismissNote(in: app)

        let edited = app.element("conversation.agentFile.row", labelPrefix: "Edited file CSVExport.swift, Code")
        XCTAssertTrue(app.revealInConversation(edited), "沒有修改卡片")
        // 允許的根目錄要先讀到(卡片出現時背景讀取)才有這一項;選單在長按當下組出,所以先等一下。
        // fixedWait: 根目錄讀到與否畫面上沒有任何可觀察的訊號(要有就得改 src/);沒讀到就長按,選單會缺這一項。
        // 顯示規則由 `RevealInFilesRuleTests` 守,這裡守的是選單到檔案 tab 的接線,沒有別的測試守。
        Thread.sleep(forTimeInterval: 2)
        edited.press(forDuration: 1.0)
        let reveal = app.buttons["Show in Files"].firstMatch
        XCTAssertTrue(reveal.waitUntilExists(timeout: 10), "長按選單沒有「Show in Files」")
        reveal.tap()

        XCTAssertTrue(app.buttons["files.upload"].firstMatch.waitUntilExists(timeout: 10), "沒有切到檔案 tab")
        XCTAssertTrue(app.navigationBars["Ledger"].waitUntilExists(timeout: 10), "沒有開到檔案所在的資料夾")
        XCTAssertTrue(app.descendants(matching: .any)["files.row.CSVExport.swift"].firstMatch.waitUntilExists(timeout: 10), "資料夾裡沒有那個檔案")
        // 返回鏈:Ledger → Sources → ledger → 家目錄。
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Sources"].waitUntilExists(timeout: 10), "返回沒有回到上一層(Sources)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["ledger"].waitUntilExists(timeout: 10), "返回沒有回到 ledger")
    }

    /// 檔案情境(單一啟動,原本 6 個測試合併,#374):檔案卡片(#224)、圖片卡片與全螢幕檢視(#225、#330)、
    /// 點開檔案以 QuickLook 預覽並可分享(#228)、訊息內主機路徑在 app 內開(#229)。
    /// 超過上限與已刪除的說明在 model 測試(`AgentFileOpenTests.openFailures`)。
    @MainActor
    func testAgentFiles() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.demoAgentFiles])
        XCTAssertTrue(app.conversationList.waitUntilExists(timeout: 10), "對話沒有開啟")
        // 這裡看的是對話裡的卡片：先略過輸入列上方的註記，卡片才整張放得進可視區。
        dismissNote(in: app)

        // 檔案卡片:標題念出動作、檔名、類型與路徑。
        let header = "conversation.agentFile.row"
        for prefix in ["Created file draft.csv", "Created file history.csv"] {
            XCTAssertTrue(app.revealInConversation(app.element(header, labelPrefix: prefix)), "沒有 \(prefix) 的卡片")
        }
        let created = app.element(header, labelPrefix: "Created file CSVQuotingTests.swift, Code")
        XCTAssertTrue(app.revealInConversation(created), "新建卡片標題不對")
        let edited = app.element(header, labelPrefix: "Edited file CSVExport.swift, Code")
        XCTAssertTrue(app.revealInConversation(edited), "修改卡片標題不對")
        XCTAssertTrue(edited.label.contains("1 lines added, 1 removed"), "\(edited.label)")
        XCTAssertFalse(edited.label.contains("Path:"), "路徑是進階資訊，收合時標題不念：\(edited.label)")

        // #465:卡片是緊湊單列,路徑與內容(修改摘要)在長按選單的「Details」sheet。
        XCTAssertFalse(app.staticTexts["/Users/demo/ledger/Sources/Ledger/CSVExport.swift"].exists, "路徑不該顯示在卡片上")
        XCTAssertFalse(app.element("conversation.agentFile.content").exists, "內容不該顯示在卡片上")
        created.press(forDuration: 1.0)
        let details = app.buttons["Details"].firstMatch
        XCTAssertTrue(details.waitUntilExists(timeout: 5), "長按沒有「Details」")
        details.tap()
        XCTAssertTrue(app.element("conversation.agentFile.path").waitUntilExists(timeout: 5), "詳細沒有路徑")
        XCTAssertTrue(app.element("conversation.agentFile.content").waitUntilExists(timeout: 5), "詳細沒有內容")
        let lastLine = app.staticTexts[#"    #expect(CSVExport.columns.first == "date")"#]
        XCTAssertTrue(lastLine.waitUntilExists(timeout: 5), "詳細沒有完整內容(含最後一行)")
        app.element("conversation.agentFile.details.close").tap()
        XCTAssertTrue(app.element("conversation.agentFile.details").waitUntilGone(timeout: 5))

        // 圖片卡片:小圖自動載入縮圖，點開全螢幕;超過 8 MiB 的掃描檔等點擊。
        let previewHeader = app.element("conversation.agentImage.header", labelPrefix: "Read file export-preview.png, Image")
        XCTAssertTrue(app.revealInConversation(previewHeader), "沒有預覽圖的圖片卡片")
        let thumbnail = app.element("conversation.agentImage.thumbnail", labelPrefix: "Image export-preview.png")
        XCTAssertTrue(thumbnail.waitUntilExists(timeout: 15), "預覽圖沒有自動載入縮圖")
        XCTAssertTrue(app.revealInConversation(thumbnail))
        XCTAssertFalse(app.staticTexts["docs/export-preview.png"].exists)
        thumbnail.tap()
        XCTAssertTrue(app.element("imageViewer").waitUntilExists(timeout: 5), "沒有全螢幕檢視")
        // 關閉鈕是系統導覽列的按鈕(#627,不自加 44pt 尺寸,觸控範圍由系統給):可點即可。
        XCTAssertTrue(app.element("imageViewer.close").isHittable, "看圖的關閉鈕點不到")

        // #330:雙點兩下放大、再雙點兩下縮回;1× 下滑關閉。
        let image = app.element("imageViewer.image")
        XCTAssertEqual(image.value as? String, "Not zoomed")
        image.doubleTap()
        XCTAssertTrue(
            UITestWait.until(timeout: 3) { (image.value as? String)?.hasPrefix("Zoomed in") == true },
            "雙點兩下沒有放大：\(String(describing: image.value))")
        image.doubleTap()
        _ = UITestWait.until(timeout: 3) { (image.value as? String)?.hasPrefix("Not zoomed") == true }
        XCTAssertEqual(image.value as? String, "Not zoomed", "再雙點兩下沒有縮回")
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: image.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(app.element("imageViewer").waitUntilGone(timeout: 5), "1× 下滑沒有關閉")

        XCTAssertTrue(app.revealInConversation(thumbnail))
        thumbnail.tap()
        XCTAssertTrue(app.element("imageViewer.close").waitUntilExists(timeout: 5))
        app.element("imageViewer.close").tap()
        XCTAssertTrue(app.element("imageViewer").waitUntilGone(timeout: 5))

        let imageDisclosure = app.element("conversation.agentImage.disclosure")
        XCTAssertTrue(app.revealInConversation(imageDisclosure))
        imageDisclosure.tap()
        XCTAssertTrue(app.element("conversation.agentImage.path").waitUntilExists(timeout: 3), "展開後沒有路徑")

        let load = app.element("conversation.agentImage.load")
        XCTAssertTrue(app.revealInConversation(load), "超過 8 MiB 的掃描檔應該等點擊")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Not loaded automatically")).firstMatch.exists, "沒有顯示大小與說明")
        // 觸控目標 44pt 由 `HitTarget` 的 minHeight 撐住;座標換算會有浮點誤差(實測 43.99999999999994),所以給 0.5pt 容差。
        XCTAssertGreaterThanOrEqual(load.frame.height, 43.5)
        load.tap()
        let scan = app.element("conversation.agentImage.thumbnail", labelPrefix: "Image statement-scan.png")
        XCTAssertTrue(scan.waitUntilExists(timeout: 15), "點了之後掃描檔沒有載入")

        // 點開檔案:點整列下載後以 QuickLook 預覽,關閉後長按選單可以分享。
        XCTAssertTrue(app.revealInConversation(created), "新建的測試檔沒有卡片")
        XCTAssertGreaterThanOrEqual(created.frame.height, 44)
        created.tap()
        let preview = quickLookBar(named: "CSVQuotingTests", in: app)
        XCTAssertTrue(preview.waitUntilExists(timeout: 15), "沒有出現 QuickLook 預覽")
        closeQuickLook(preview)
        XCTAssertTrue(preview.waitUntilGone(timeout: 5))

        // 檔案縮圖(#427、#465):PDF 卡片左側自動載入第一頁縮圖,點整列以 QuickLook 開。
        let pdfRow = app.element("conversation.agentFile.row", labelPrefix: "Created file export-report.pdf")
        XCTAssertTrue(app.revealInConversation(pdfRow), "沒有 PDF 卡片")
        pdfRow.tap()
        let pdfBar = quickLookBar(named: "export-report", in: app)
        XCTAssertTrue(pdfBar.waitUntilExists(timeout: 15), "點整列沒有出現 QuickLook 預覽")
        closeQuickLook(pdfBar)
        XCTAssertTrue(pdfBar.waitUntilGone(timeout: 5))

        // 訊息內主機路徑(#229):PDF 在 app 內以 QuickLook 開，圖片全螢幕看(不交給系統 openURL)。
        let report = app.links["/Users/demo/ledger/docs/export-report.pdf"].firstMatch
        XCTAssertTrue(app.revealInConversation(report), "訊息中的 PDF 路徑不是連結")
        report.tap()
        let reportPreview = quickLookBar(named: "export-report", in: app)
        XCTAssertTrue(reportPreview.waitUntilExists(timeout: 15), "點了路徑沒有出現 QuickLook 預覽")
        XCTAssertEqual(app.state, .runningForeground, "路徑不該交給系統開")
        closeQuickLook(reportPreview)
        XCTAssertTrue(reportPreview.waitUntilGone(timeout: 5))
        let pathImage = app.links["/Users/demo/ledger/docs/export-preview.png"].firstMatch
        XCTAssertTrue(app.revealInConversation(pathImage), "訊息中的圖片路徑不是連結(診斷)link=\(pathImage.exists) \(pathImage.frame) visible=\(app.visibleConversationRange(of: app.conversationList)) list=\(app.conversationList.frame) pdf=\(report.frame) hit=\(pathImage.isHittable) kb=\(app.keyboards.count) cover=\(ConversationLayout.coverIdentifiers.map { "\($0):\(app.element($0).exists)" })")
        pathImage.tap()
        XCTAssertTrue(app.element("imageViewer").waitUntilExists(timeout: 10), "點了圖片路徑沒有全螢幕檢視")
        app.element("imageViewer.close").tap()
        XCTAssertTrue(app.element("imageViewer").waitUntilGone(timeout: 5))

        // 下載好的檔案:長按選單可以分享(放最後,免得還要收起選單)。
        XCTAssertTrue(app.revealInConversation(created))
        created.press(forDuration: 1.0)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Share")).firstMatch.waitUntilExists(timeout: 5), "下載好之後長按沒有「Share」")

    }

    // MARK: - 輸入列與鍵盤(F6)

    /// Agent 訊息裡含某段文字的段落元素(#768 起每段一個元素)。
    @MainActor
    private func agentParagraph(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "conversation.agent")
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// 跨段選取與拷貝為 Markdown(#768)。列表的「點訊息區收起鍵盤」曾把剛選取的文字收掉、選單出不來(#830)。
    @MainActor
    func testSelectAcrossParagraphsAndCopyAsMarkdown() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1")
        selectAcrossParagraphsAndCopyAsMarkdown(in: app)
    }

    /// 連續文字併成一個文字元件(#768):兩段各自朗讀;長按後全選,選取跨兩段,「拷貝為 Markdown」保留粗體與行內 code。
    /// 以貼進輸入框驗證剪貼簿(測試程式直接讀剪貼簿會跳出貼上權限),驗完清空草稿,後面的送出照舊。
    @MainActor
    private func selectAcrossParagraphsAndCopyAsMarkdown(in app: XCUIApplication) {
        let first = agentParagraph(containing: "The export now writes", in: app)
        let second = agentParagraph(containing: "All 7 tests pass", in: app)
        XCTAssertTrue(app.revealInConversation(first), "沒有第一段")
        XCTAssertTrue(second.waitUntilExists(timeout: 5), "第二段不是自己的元素")
        XCTAssertTrue(first.label.hasPrefix("Agent"), "第一段開頭沒有念 Agent:\(first.label)")
        XCTAssertFalse(second.label.hasPrefix("Agent"), "第二段不該再念 Agent:\(second.label)")
        XCTAssertFalse(first.label.contains("All 7 tests pass"), "兩段併成一個元素:\(first.label)")
        XCTAssertLessThan(first.frame.maxY, second.frame.minY + 1, "第二段沒有排在第一段下方")

        // 長按出訊息選單(#1523),「選擇」選取按住的字並叫出文字選單(#1524),之後與點兩下相同。
        first.press(forDuration: 1.0)
        let select = app.buttons["Select"].firstMatch
        XCTAssertTrue(select.waitUntilExists(timeout: 5), "長按 Agent 回覆沒有出現訊息選單的「Select」")
        select.tap()
        // 編輯選單第一頁是「拷貝、查詢、翻譯」,「全選」在後面:照使用者的做法按「下一頁」翻過去(#830)。
        XCTAssertTrue(app.menuItems["Copy"].firstMatch.waitUntilExists(timeout: 5), "長按文字沒有出現選取選單")
        let selectAll = editMenuItem("Select All", in: app)
        XCTAssertTrue(selectAll.exists, "選取選單沒有「Select All」")
        selectAll.tap()
        XCTAssertTrue(app.menuItems["Copy"].firstMatch.waitUntilExists(timeout: 5), "全選後沒有再出現選單")
        let copyMarkdown = editMenuItem("Copy as Markdown", in: app)
        XCTAssertTrue(copyMarkdown.exists, "選單沒有「Copy as Markdown」")
        copyMarkdown.tap()

        let text = app.element("composer.text")
        text.tap()
        XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有叫出來")
        text.press(forDuration: 1.0)
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Paste")).firstMatch
        XCTAssertTrue(paste.waitUntilExists(timeout: 5), "輸入框沒有「Paste」")
        paste.tap()
        text.expectValue(containing: "writes **date, amount, note**, and notes", timeout: 5)
        text.expectValue(containing: "the new `testQuotesCommas`.", timeout: 5)
        let pasted = text.value as? String ?? ""
        XCTAssertTrue(pasted.contains("quoted.\n\nAll 7 tests pass"), "兩段之間不是空一行:\(pasted)")
        text.clearDraft()
        app.dismissKeyboard()
    }

    /// 回覆(#1525,取代 #894 的「引用」「引用整則」):長按 Agent 回覆,訊息選單第一項「Reply」把整則訊息以 `>` 格式放進輸入列並叫出鍵盤;
    /// 程式碼區塊長按出同一組選單;文字選單不再有「Quote」「Quote Message」。
    @MainActor
    func testReplyFromAgentMessage() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1")
        let text = app.element("composer.text")
        XCTAssertTrue(text.waitUntilExists(timeout: 10), "沒有輸入框")
        text.tap()
        text.typeEnglish("show preview")
        XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有叫出來")
        app.element("composer.send").tap()
        app.dismissKeyboard()

        let intro = agentParagraph(containing: "Here is a sample", in: app)
        XCTAssertTrue(app.revealInConversation(intro), "沒有 show preview 的回覆")
        intro.press(forDuration: 1.0)
        let reply = app.buttons["Reply"].firstMatch
        XCTAssertTrue(reply.waitUntilExists(timeout: 5), "長按回覆沒有訊息選單的「Reply」")
        reply.tap()

        XCTAssertTrue(app.waitForKeyboard(), "回覆後輸入列沒有自動取得焦點")
        text.expectValue(containing: "> Here is a sample of what a chat can show.", timeout: 5)
        text.expectValue(containing: "> func total(_ amounts: [Int]) -> Int {", timeout: 5)
        text.clearDraft()
        app.dismissKeyboard()

        // 程式碼區塊:長按標題列(語言名稱那一行)也是同一組訊息選單。
        let header = app.staticTexts["swift"].firstMatch
        XCTAssertTrue(app.revealInConversation(header), "沒有程式碼區塊的標題列")
        header.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Reply"].firstMatch.waitUntilExists(timeout: 5), "長按程式碼區塊沒有「Reply」")
        XCTAssertFalse(app.buttons["Quote Message"].firstMatch.exists, "引用整則已由回覆取代")
    }

    /// 使用者訊息(#1526):長按出同一組訊息選單;「Select」選取按住的字並叫出文字選單,「Reply」把自己的訊息當引用放進輸入列。
    @MainActor
    func testUserMessageMenuSelectAndReply() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1")
        let user = app.element("conversation.user")
        XCTAssertTrue(app.revealInConversation(user), "沒有使用者泡泡")
        user.press(forDuration: 1.0)
        let select = app.buttons["Select"].firstMatch
        XCTAssertTrue(select.waitUntilExists(timeout: 5), "長按使用者訊息沒有「Select」")
        XCTAssertTrue(app.buttons["Reply"].firstMatch.exists, "長按使用者訊息沒有「Reply」")
        XCTAssertTrue(app.buttons["Share"].firstMatch.exists, "長按使用者訊息沒有「Share」")
        select.tap()
        XCTAssertTrue(app.menuItems["Copy"].firstMatch.waitUntilExists(timeout: 5), "選擇後沒有出現文字選單")
        app.tap()

        user.press(forDuration: 1.0)
        let reply = app.buttons["Reply"].firstMatch
        XCTAssertTrue(reply.waitUntilExists(timeout: 5), "再次長按沒有「Reply」")
        reply.tap()
        let text = app.element("composer.text")
        XCTAssertTrue(app.waitForKeyboard(), "回覆後輸入列沒有自動取得焦點")
        text.expectValue(containing: "> Tidy up the CSV export", timeout: 5)
        text.clearDraft()
        app.dismissKeyboard()
    }

    /// 編輯選單的項目:不在目前這一頁就按「下一頁」翻過去(像使用者一樣),最多翻 4 頁。
    @MainActor
    private func editMenuItem(_ label: String, in app: XCUIApplication) -> XCUIElement {
        let item = app.menuItems[label].firstMatch
        let nextPage = app.buttons["Next Page"].firstMatch
        // 每一圈翻一頁系統編輯選單(在找項目,不是重做);找到或沒有下一頁就停。
        for _ in 0..<4 {
            _ = UITestWait.until(timeout: 2) { item.existsWithoutIdle || nextPage.existsWithoutIdle }
            if item.exists || !nextPage.exists { break }
            nextPage.tap()
        }
        return item
    }

    /// 輸入列與鍵盤(單一啟動,原本 9 個測試合併,#374;不送出):建議提示詞只填入不送出(#123、#240)、
    /// 兩態(收合一列、展開兩列與模型膠囊,#382)、沒有收起鍵盤鈕與展開鈕、收起鍵盤保留草稿(#37)、
    /// 點訊息區與往下拖曳收起鍵盤(#329)、長高到 5 行後框內捲動(#382)。
    @MainActor
    func testComposerAndKeyboard() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1")
        dismissNote(in: app)
        let text = app.element("composer.text")
        let send = app.element("composer.send")
        let suggestion = app.element("conversation.suggestion")

        // 建議提示詞:點了只填入、叫出鍵盤，輸入框有字時收起，刪光再出現。
        XCTAssertTrue(suggestion.waitUntilExists(timeout: 10), "沒有建議")
        XCTAssertEqual(suggestion.label, "Suggestion: Add a test for CSV export with commas in the memo, Fill In")
        XCTAssertGreaterThanOrEqual(suggestion.frame.height, 44)
        suggestion.tap()
        XCTAssertEqual(text.value as? String, "Add a test for CSV export with commas in the memo", "輸入框不是建議文字")
        XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有叫出來")
        XCTAssertTrue(suggestion.waitUntilGone(timeout: 5), "輸入框有字時建議應收起")
        XCTAssertTrue(send.isEnabled)
        XCTAssertFalse(app.element("conversation.echo").exists, "點建議不該送出")
        text.typeEnglish(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 60))
        XCTAssertTrue(suggestion.waitUntilExists(timeout: 5), "輸入框刪光後建議沒有再出現")
        app.dismissKeyboard()

        // 收合(#382):一列 +、輸入、送出;沒有模型膠囊、收鍵盤鈕、展開鈕。
        let addImage = app.element("composer.attach")
        XCTAssertTrue(addImage.exists, "沒有加入圖片鈕")
        XCTAssertFalse(send.isEnabled, "空白時送出鈕應停用")
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        XCTAssertGreaterThanOrEqual(addImage.frame.height, 44)
        XCTAssertLessThan(addImage.frame.maxX, text.frame.minX + 1, "收合時加入圖片在輸入框左邊")
        XCTAssertLessThan(text.frame.maxX, send.frame.minX + 1, "收合時送出在輸入框右邊")
        XCTAssertEqual(text.frame.midY, send.frame.midY, accuracy: 4, "收合時輸入與送出同一列")
        XCTAssertGreaterThanOrEqual(text.frame.height, 44, "空白時低於 44pt(\(text.frame.height)pt)")
        XCTAssertFalse(app.element("composer.model").exists, "收合時不該有模型膠囊")
        XCTAssertFalse(app.element("composer.hideKeyboard").exists, "輸入列不該有收起鍵盤鈕")
        XCTAssertFalse(app.element("composer.expand").exists, "輸入列不該有展開鈕")
        XCTAssertFalse(app.element("composer.permissionMode").exists, "輸入列不該有權限模式鈕")

        // 聚焦與一行內的字不展開(#512):維持一列、沒有模型膠囊;草稿收起鍵盤後還在、沒有送出。
        text.tap()
        text.typeEnglish("Line one")
        XCTAssertTrue(app.waitForSettledLayout([text, send], timeout: 3), "輸入後版面沒有停下")
        XCTAssertFalse(app.element("composer.model").exists, "聚焦與一行內的字不該展開")
        XCTAssertEqual(text.frame.midY, send.frame.midY, accuracy: 4, "一行內仍是同一列")
        XCTAssertFalse(app.element("composer.hideKeyboard").exists, "聚焦時也沒有收起鍵盤鈕")
        // 換行才展開:上方輸入、下方 +、模型膠囊、送出;至少兩行高。
        text.typeEnglish("\nLine two")
        let capsule = app.element("composer.model")
        XCTAssertTrue(capsule.waitUntilExists(timeout: 5), "換行後沒有展開出模型膠囊")
        XCTAssertTrue(app.waitForSettledLayout([text, send, addImage, capsule], timeout: 3), "展開後版面沒有停下")
        XCTAssertGreaterThanOrEqual(send.frame.minY, text.frame.maxY - 1, "展開時送出鈕要在輸入框下方")
        XCTAssertGreaterThanOrEqual(addImage.frame.minY, text.frame.maxY - 1, "展開時加入圖片鈕要在輸入框下方")
        XCTAssertGreaterThan(capsule.frame.minX, addImage.frame.maxX - 1, "模型膠囊在加入圖片右邊")
        XCTAssertLessThan(capsule.frame.maxX, send.frame.minX, "模型膠囊不壓到送出")
        XCTAssertEqual(capsule.frame.midY, addImage.frame.midY, accuracy: 2, "模型膠囊與加入圖片同一列")
        let capsuleText = capsule.value as? String ?? ""
        XCTAssertFalse(capsuleText.isEmpty || capsuleText.hasSuffix("…"), "模型膠囊被截斷:\(capsuleText)")
        XCTAssertGreaterThanOrEqual(text.frame.height, 60, "有兩行內容時不到兩行高(\(text.frame.height)pt)")
        app.dismissKeyboard()
        XCTAssertEqual(text.value as? String, "Line one\nLine two", "草稿不見了")
        XCTAssertTrue(app.element("composer.model").exists, "有換行的草稿收起鍵盤仍是展開")
        XCTAssertFalse(app.element("conversation.echo").exists, "收起鍵盤不該送出")

        // 點訊息區收起鍵盤。
        text.tap()
        XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有叫出來")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "點訊息區後鍵盤沒有收起")

        // 往下拖曳聊天收起鍵盤。
        text.tap()
        XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有叫出來")
        let screen = app.windows.firstMatch
        screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(
            forDuration: 0.05, thenDragTo: screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "拖曳後鍵盤沒有收起")
        text.clearDraft()

        // 長高到 5 行為止,超過在框內捲動(#382)。
        text.typeEnglish("1\n2")
        let twoLines = text.frame.height
        text.typeEnglish("\n3")
        let lineHeight = text.frame.height - twoLines
        XCTAssertGreaterThan(lineHeight, 10, "第 3 行沒有長高")
        text.typeEnglish("\n4\n5\n6\n7\n8")
        // 上限同時受鍵盤上方可用高度的 40% 限制(#137):收起鍵盤再量，不依賴模擬器接的是軟體還是實體鍵盤(#190)。
        app.dismissKeyboard()
        let capped = text.frame.height
        XCTAssertGreaterThan(capped, twoLines + lineHeight * 2.5, "5 行沒有攤開(\(capped)pt,2 行 \(twoLines)、行高 \(lineHeight))")
        XCTAssertLessThan(capped, twoLines + lineHeight * 3.5, "超過 5 行應在框內捲動而不是繼續長高(\(capped)pt)")
        XCTAssertEqual(text.value as? String, "1\n2\n3\n4\n5\n6\n7\n8", "草稿不完整")
    }

    /// 軟體鍵盤出現時(#196):You should know 卡片讓位(收成一行或暫時拿掉),對話至少留 132pt、看得到訊息;
    /// 收起鍵盤後是一行(不在鍵盤動畫中長回來),點一行的註記才換回完整卡片。
    /// 模擬器接著硬體鍵盤(只有快捷列)時空間夠，卡片不收，這時不適用。
    @MainActor
    func testSoftKeyboardKeepsConversationVisible() throws {
        // iPhone 17 在預設字級與 AX1 都放得下完整註記與鍵盤(AX1 對話還剩約 135pt),不必讓位(#251);AX2 才要讓位。
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", contentSize: "UICTContentSizeCategoryAccessibilityL")
        let text = app.element("composer.text")
        XCTAssertTrue(app.element("youShouldKnow.note").waitUntilExists(timeout: 15), "沒有註記")
        XCTAssertFalse(app.element("conversation.suggestion").exists, "註記完整顯示時建議卡不該同時出現")
        text.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitUntilExists(timeout: 5), "鍵盤沒有叫出來")
        guard keyboard.frame.height > 150 else { throw XCTSkip("模擬器接著硬體鍵盤，沒有軟體鍵盤") }

        let compact = app.element("youShouldKnow.compact")
        // 讓位規則(#196):放得下一行就收成一行，連一行都放不下就暫時拿掉(AX2 的 iPhone 17 是後者)。
        XCTAssertTrue(app.element("youShouldKnow.note").waitUntilGone(timeout: 5), "鍵盤出現時完整卡片應讓位")
        text.typeEnglish("Typing while reading")

        let top = app.navigationBars.firstMatch.frame.maxY
        let bottom = [compact, app.element("conversation.suggestion")].filter(\.exists).map(\.frame.minY).min() ?? text.frame.minY
        XCTAssertGreaterThanOrEqual(bottom - top, 132, "對話只剩 \(bottom - top)pt")
        let rows = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'conversation.agent' OR identifier == 'conversation.user'")).allElementsBoundByIndex
        XCTAssertTrue(rows.contains { $0.frame.maxY > top + 20 && $0.frame.minY < bottom - 20 }, "打字時看不到任何訊息")

        app.dismissKeyboard()
        XCTAssertTrue(compact.waitUntilExists(timeout: 5), "收起鍵盤時註記應回到一行(暫時拿掉的也回到一行)")
        compact.tap()
        XCTAssertTrue(app.element("youShouldKnow.note").waitUntilExists(timeout: 5), "點一行的註記後完整卡片沒有回來")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "點註記不該叫出鍵盤")
    }

    /// 冷啟動回到上次的聊天時,列表還沒載入(這裡是主機連不上):要直接看到聊天畫面,不是系統找不到頁面的警告符號。
    @MainActor
    func testRestoredChatOpensBeforeTheListLoads() {
        let app = XCUIApplication.launchUITesting(flags: [.seedUnreachableHost, .seedLastChat])
        XCTAssertTrue(app.element("composer.text").waitUntilExists(timeout: 10), "沒有打開上次的聊天\n\(app.debugDescription)")
        app.goBackOnePage()
        XCTAssertTrue(app.topBarTitle("Chats").waitUntilExists(timeout: 10), "返回後沒有回到列表")
    }

    /// 對話載入中(#114):輸入列與載入完成後在同一個位置(畫面底部),轉圈仍在輸入列上方的中段。
    @MainActor
    func testComposerStaysAtBottomWhileConversationLoads() {
        // 基準：同一台模擬器上載入完成後的輸入框位置(不寫死機型幾何)。
        let loaded = openLedger()
        XCTAssertTrue(loaded.waitForConversationContent(), "對話沒有載入完成")
        let loadedText = loaded.element("composer.text")
        XCTAssertTrue(loadedText.waitUntilExists(timeout: 5), "載入完成後沒有輸入列")
        let expected = loadedText.frame
        loaded.terminate()

        // 對話紀錄的讀取有 20 秒期限(HostCommandDeadline.standard),期限到了就離開載入中：下面的等待合計在期限內，
        // 量完再確認仍在載入中，量到的才是載入中的位置。
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", flags: [.demoTranscriptPending])
        let loading = app.element("conversation.loading")
        XCTAssertTrue(loading.waitUntilExists(timeout: 10), "沒有停在載入中")
        let text = app.element("composer.text")
        XCTAssertTrue(text.waitUntilExists(timeout: 5), "載入中沒有輸入列")
        let actual = text.frame
        let spinner = loading.frame
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(loading.exists, "量測時已離開載入中(超過對話紀錄的讀取期限)")


        XCTAssertEqual(actual.maxY, expected.maxY, accuracy: 1, "載入中的輸入列不在載入完成後的位置(底緣 \(actual.maxY),應為 \(expected.maxY))")
        XCTAssertLessThan(spinner.maxY, actual.minY, "轉圈不在輸入列上方")
        // 輸入列是上下版面(#187)、比單行高，上方內容區的中心跟著往上。
        XCTAssertGreaterThan(spinner.midY, screen.height * 0.2, "轉圈沒有置中")
        XCTAssertLessThan(spinner.midY, screen.height * 0.7, "轉圈沒有置中")
    }


    /// #219:聊天時斷網(對話載入完成 1 秒後所有主機指令立刻失敗)。對話上方的橫幅顯示「Reconnecting…」(#739 起頂端沒有標題與副標題，離線改由橫幅說明；背景自動重連，沒有按鈕)，畫面仍可操作：能捲動、能返回列表。
    /// 字級 XXXL(使用者的字級,#739 在這個字級驗沒有副標題)。
    /// 其餘情境(打字中、工作中的 Codex、「需要你」、指令卡到期限)在 model 測試驗資料面
    /// (`ConversationHeaderTests`、`ConversationModelTests`、`ConversationDeadlineTests`)。
    @MainActor
    func testGoingOfflineWhileChattingKeepsAppResponsive() {
        let app = XCUIApplication.launchUITestingConversation(
            paneID: "w1:p1", flags: [.demoGoesOffline], contentSize: "UICTContentSizeCategoryXXXL")
        XCTAssertTrue(app.element("composer.text").waitUntilExists(timeout: 10), "聊天畫面沒有開啟")
        let message = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@", ["conversation.user", "conversation.agent", "conversation.toolRun"])).firstMatch
        XCTAssertTrue(message.waitUntilExists(timeout: 10), "對話沒有載入完成")
        let banner = app.descendants(matching: .any)["conversation.banner"].firstMatch
        XCTAssertTrue(banner.waitUntilExists(timeout: 60), "斷網後對話上方沒有顯示重新連線橫幅")
        XCTAssertTrue(banner.staticTexts["Reconnecting…"].waitUntilExists(timeout: 5), "橫幅不是重新連線中:\(banner.label)")
        XCTAssertFalse(app.buttons["conversation.retry"].exists, "斷網不該出現「再試一次」")
        XCTAssertEqual(app.navigationBars.staticTexts.allElementsBoundByIndex.map(\.label), [], "離線時頂端也不該有副標題")

        let list = app.conversationList
        list.swipeDown()
        list.swipeUp()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.descendants(matching: .any)["spaces.tab.demo/w1:t1"].firstMatch.waitUntilExists(timeout: 10), "斷網後點返回沒有回到列表")
    }
}
