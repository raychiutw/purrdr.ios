import XCTest

/// 日常組(#374、spec #367):每條使用者主流程一個煙霧檢查，串成幾條連續操作，每條只啟動一次 app。
/// 目標 5 分鐘內跑完；細節與分支在各功能自己的 UI 類別(完整組)與 model 測試。
/// 每一段以 `step` 標出名稱，失敗時看得出卡在哪一段；`continueAfterFailure = false`,一段失敗就停。
final class DailySmokeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        app.buttons["BackButton"].firstMatch.tap()
    }

    /// 聊天 tab 徽章 → 列表 → 聊天(送出、slash、`!` 指令、權限膠囊)→ 變更頁 → 終端機 → 跨聊天「需要你」橫幅(#530)→ 返回後列表置頂段落(#531)
/// → 從段落開「需要你」的 weather-app:subagent 卡展開、回答 Bash 權限。
    /// 帶 `-demoNeedsYouLater`:打開第一個聊天 3 秒後 notes 變成需要你(weather-app 一開始就需要你,不觸發橫幅)。
    @MainActor
    func testListAndChat() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingSimulatedVideo, .uiTestingLargeImageClipboard, .demoNeedsYouLater])
        let ledger = app.element("spaces.tab.demo/w1:t1")

        // 放在第一步(開任何聊天之前):`-demoNeedsYouLater` 要開聊天 3 秒後才多一個需要你,所以現在只有 weather-app。
        step("聊天 tab 的 badge 是需要你的 Agent 數") {
            let tab = app.tabBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Chats")).firstMatch
            XCTAssertTrue(tab.waitUntilExists(timeout: 10))
            // badge 可能念在標籤尾端,也可能是元素的 value。
            let shows = UITestWait.until(timeout: 15) { tab.exists && (tab.label.contains("1") || (tab.value as? String)?.contains("1") == true) }
            XCTAssertTrue(shows, "聊天 tab 沒有標示 1 個需要你:\(tab.label) / \(String(describing: tab.value))")
        }
        step("列表看到 Demo 的 Agent") {
            XCTAssertTrue(app.reveal(ledger), "沒有看到 Demo 主機的 Agent")
            XCTAssertTrue(ledger.label.contains("Done"), "列沒有狀態文字:\(ledger.label)")
            XCTAssertTrue(ledger.label.contains("On Demo, ledger"), "列的朗讀句沒有主機與 workspace:\(ledger.label)")
            // 第一次載入既有的動態只當基準(完成的 ledger、一開始就需要你的 weather-app 都不是未看過)。
            // 否定斷言只在句子格式確定存在時才有意義:有正向案例(下面 notes 句首是 New Activity),這裡先確認句子以 Tab 名稱開頭。
            // 字重本身無法由 UI 測試讀取,由截圖(PR 證據)與單元層(`ChatSeenTests`、`ChatRowContent.showsNewActivity`)證明。
            XCTAssertTrue(ledger.label.hasPrefix("Tab 1, "), "列的朗讀句格式不對:\(ledger.label)")
            XCTAssertFalse(ledger.label.contains("New Activity"), "第一次載入時既有的完成不該算未看過:\(ledger.label)")
        }
        step("釘選:長按釘選、左滑取消、左滑釘選、長按取消(#1226)") {
            XCTAssertFalse(app.element("pinned.header").exists, "沒有釘選時不該有已釘選組")
            // 每次都重新查詢列(釘選後列移到已釘選組,舊的查詢結果可能指到舊位置)。
            @MainActor func row() -> XCUIElement { app.element("spaces.tab.demo/w1:t1") }
            XCTAssertTrue(app.reveal(row()))
            row().press(forDuration: 1.0)
            let pin = app.buttons["Pin"].firstMatch
            XCTAssertTrue(pin.waitUntilExists(timeout: 10), "長按選單沒有「Pin」")
            pin.tap()
            XCTAssertTrue(app.element("pinned.header").waitUntilExists(timeout: 10), "釘選後沒有已釘選組")
            XCTAssertTrue(UITestWait.until(timeout: 10) { row().label.contains("Pinned") }, "釘選後列的朗讀句沒有「Pinned」:\(row().label)")
            // 左滑(往右撥)取消釘選。
            row().swipeRight()
            let unpin = app.buttons["Unpin"].firstMatch
            XCTAssertTrue(unpin.waitUntilExists(timeout: 10), "左滑沒有「Unpin」")
            unpin.tap()
            XCTAssertTrue(app.element("pinned.header").waitUntilGone(timeout: 10), "取消釘選後已釘選組還在")
            // 左滑釘選。
            XCTAssertTrue(app.reveal(row()), "取消釘選後列不見了")
            row().swipeRight()
            let swipePin = app.buttons["Pin"].firstMatch
            XCTAssertTrue(swipePin.waitUntilExists(timeout: 10), "左滑沒有「Pin」")
            swipePin.tap()
            XCTAssertTrue(app.element("pinned.header").waitUntilExists(timeout: 10), "左滑釘選後沒有已釘選組")
            // 長按取消,回到沒有釘選。
            row().press(forDuration: 1.0)
            let menuUnpin = app.buttons["Unpin"].firstMatch
            XCTAssertTrue(menuUnpin.waitUntilExists(timeout: 10), "長按選單沒有「Unpin」")
            menuUnpin.tap()
            XCTAssertTrue(app.element("pinned.header").waitUntilGone(timeout: 10), "長按取消後已釘選組還在")
            XCTAssertTrue(app.reveal(ledger), "取消釘選後列不見了")
        }
        step("標成已讀、標成未讀(#1721)") {
            @MainActor func row() -> XCUIElement { app.element("spaces.tab.demo/w1:t1") }
            XCTAssertTrue(app.reveal(row()))
            // ledger 從沒打開過、有 Agent 的回覆:算未讀(狀態是完成)。
            row().press(forDuration: 1.0)
            let read = app.buttons["Mark as Read"].firstMatch
            XCTAssertTrue(read.waitUntilExists(timeout: 10), "未讀的列選單沒有「Mark as Read」")
            read.tap()
            XCTAssertTrue(UITestWait.until(timeout: 10) { row().label.contains("Idle") }, "標成已讀後列沒有變閒置:\(row().label)")
            row().press(forDuration: 1.0)
            let unread = app.buttons["Mark as Unread"].firstMatch
            XCTAssertTrue(unread.waitUntilExists(timeout: 10), "已讀的列選單沒有「Mark as Unread」")
            unread.tap()
            XCTAssertTrue(UITestWait.until(timeout: 10) { row().label.contains("New Activity") && row().label.contains("Done") }, "標成未讀後列沒有「New Activity」與完成:\(row().label)")
        }
        step("即時動態:長按選聊天、設定頁列出並移除、再回來選單變回「顯示」(#1228)") {
            XCTAssertFalse(app.element("liveActivity.hint").exists, "UI 測試視為已看過說明提示,不該擋在列表最上面")
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")))
            app.element("spaces.tab.demo/w1:t1").press(forDuration: 1.0)
            let show = app.buttons["Show in Live Activity"].firstMatch
            XCTAssertTrue(show.waitUntilExists(timeout: 10), "長按選單沒有「Show in Live Activity」")
            show.tap()
            app.openSettingsPage("liveActivity")
            XCTAssertTrue(app.element("settings.liveActivity.choice.0").waitUntilExists(timeout: 10), "設定頁沒有列出選的聊天")
            XCTAssertTrue(app.element("settings.liveActivity.limit").label.contains("1 of 3"), "上限提示沒有「1 of 3」:\(app.element("settings.liveActivity.limit").label)")
            app.buttons["settings.liveActivity.remove.0"].firstMatch.tap()
            XCTAssertTrue(app.element("settings.liveActivity.choice.0").waitUntilGone(timeout: 10), "移除後還在列表")
            XCTAssertTrue(app.element("settings.liveActivity.empty").waitUntilExists(timeout: 10), "沒有選任何聊天時沒有說明")
            app.buttons["BackButton"].firstMatch.tap()
            app.openTab(.chats)
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")), "回到聊天 tab 後列不見了")
            app.element("spaces.tab.demo/w1:t1").press(forDuration: 1.0)
            XCTAssertTrue(app.buttons["Show in Live Activity"].firstMatch.waitUntilExists(timeout: 10), "移除後選單沒有變回「Show in Live Activity」")
            // 關掉選單:點選單以外的地方(畫面正中央落在選單項目上,會誤按到釘選)。
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            XCTAssertTrue(app.reveal(ledger), "關掉選單後列不見了")
        }
        step("搜尋篩選列表") {
            let search = app.revealChatSearch()
            XCTAssertTrue(search.waitUntilExists(timeout: 5), "沒有搜尋欄")
            search.tap()
            search.typeEnglishAndConfirm("weather", expecting: "weather")
            XCTAssertTrue(app.element("spaces.tab.demo/w2:t1").waitUntilExists(timeout: 5))
            XCTAssertTrue(ledger.waitUntilGone(timeout: 5), "不符合的列仍在")
            search.typeEnglish(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7) + "\n")
            XCTAssertTrue(ledger.waitUntilExists(timeout: 5), "清掉搜尋後列表沒有回來")
            app.cancelSearchIfActive()
        }
        step("Spaces:搜尋 workspace、沒有檢視切換") {
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w3:t1")), "Spaces 沒有 notes 的列")
            let search = app.revealChatSearch()
            XCTAssertTrue(search.waitUntilExists(timeout: 5), "Spaces 檢視沒有搜尋欄")
            search.tap()
            search.typeEnglishAndConfirm("weather", expecting: "weather")
            XCTAssertTrue(app.element("spaces.tab.demo/w2:t1").waitUntilExists(timeout: 5), "搜尋 workspace 名稱找不到 weather-app")
            XCTAssertTrue(app.element("spaces.tab.demo/w3:t1").waitUntilGone(timeout: 5), "不符合的 workspace 仍在")
            search.typeEnglishAndConfirm("zzz", expecting: "weatherzzz")
            XCTAssertTrue(app.element("agentList.noMatches").waitUntilExists(timeout: 5), "Spaces 搜尋不到時沒有說明")
            let clear = app.buttons["Clear text"].firstMatch
            XCTAssertTrue(clear.waitUntilExists(timeout: 5), "搜尋欄沒有清除鈕")
            clear.tap()
            XCTAssertTrue(app.element("spaces.tab.demo/w3:t1").waitUntilExists(timeout: 5), "清掉搜尋後 Spaces 沒有回來")
            app.cancelSearchIfActive()
            // 聊天只有 Spaces(#501):沒有 Agents／Spaces 切換。
            XCTAssertFalse(app.buttons["agentList.mode"].exists, "聊天不該有檢視切換鈕")
        }
        step("聊天排序:需要你優先(預設)與最近活動") {
            let weather = app.element("spaces.tab.demo/w2:t1")
            let notes = app.element("spaces.tab.demo/w3:t1")
            XCTAssertTrue(app.reveal(weather) && app.reveal(notes) && app.reveal(ledger), "列表沒有三個 Demo 聊天")
            // notes 會在一段時間後才變成需要你:先等它的狀態,斷言才不依賴時機。
            XCTAssertTrue(UITestWait.until(timeout: 15) { notes.label.contains("Needs You") }, "notes 沒有變成需要你:\(notes.label)")
            // 預設:需要你的(weather-app、notes〔時間為空〕)在完成(ledger)前面。
            XCTAssertLessThan(weather.frame.minY, ledger.frame.minY, "預設排序:需要你的聊天沒有在完成前面")
            // 未看過的動態:notes 是在 app 裡才轉成需要你(未看過,朗讀「New Activity」);weather-app 一開始就需要你(基準,不算)。
            XCTAssertTrue(UITestWait.until(timeout: 10) { notes.label.hasPrefix("New Activity, Tab 1") }, "notes 新變成需要你,朗讀句該有 New Activity:\(notes.label)")
            XCTAssertTrue(weather.label.hasPrefix("Tab 1, ") && weather.label.contains("Needs You"), "weather-app 朗讀句格式不對:\(weather.label)")
            XCTAssertFalse(weather.label.contains("New Activity"), "一開始就需要你的 weather-app 不該算未看過:\(weather.label)")
            XCTAssertLessThan(notes.frame.minY, ledger.frame.minY, "預設排序:需要你的聊天沒有在完成前面")
            app.buttons["toolbar.currentHost"].firstMatch.tap()
            let recent = app.buttons["Recent Activity"].firstMatch
            XCTAssertTrue(recent.waitUntilExists(timeout: 5), "電腦圖示選單沒有聊天排序")
            recent.tap()
            // 最近活動:最近有訊息的 ledger 排到需要你的前面(不再依狀態)。
            XCTAssertTrue(UITestWait.until(timeout: 5) { ledger.exists && notes.exists && ledger.frame.minY < notes.frame.minY }, "最近活動排序沒有照最近訊息排")
        }
        step("打開聊天並送出") {
            XCTAssertTrue(app.reveal(ledger))
            ledger.tap()
            let text = app.element("composer.text")
            XCTAssertTrue(text.waitUntilExists(timeout: 10), "沒有輸入框")
            // 輸入列兩態(#512):聚焦與打一句短話都維持一列、沒有模型膠囊;換行才展開。
            XCTAssertFalse(app.element("composer.model").exists, "收合時不該有模型膠囊")
            text.tap()
            text.typeEnglish("Add a header row too?")
            XCTAssertFalse(app.element("composer.model").exists, "聚焦與一行內的字不該展開輸入列")
            app.element("composer.send").tap()
            app.dismissKeyboard()
            let reply = app.descendants(matching: .any).matching(identifier: "conversation.agent")
                .matching(NSPredicate(format: "label CONTAINS 'This is the demo host'")).firstMatch
            XCTAssertTrue(reply.waitUntilExists(timeout: 15), "對話紀錄沒有接上 agent 的回覆")
        }
        step("slash 選單") {
            let text = app.element("composer.text")
            text.tap()
            text.typeEnglish("/")
            XCTAssertTrue(app.element("slash.menu").waitUntilExists(timeout: 10), "打 / 沒有出現選單")
            text.typeEnglish("check")
            let row = app.element("slash.row.demo-kit:check-diff")
            XCTAssertTrue(row.waitUntilExists(timeout: 5))
            row.tap()
            XCTAssertEqual(text.value as? String, "/demo-kit:check-diff ")
        }
        step("`!` 指令") {
            let text = app.element("composer.text")
            text.clearAndType("!ls Sources")
            XCTAssertTrue(app.element("composer.shellHint").waitUntilExists(timeout: 5), "沒有 shell 模式提示")
            app.element("composer.send").tap()
            XCTAssertTrue(app.element("conversation.shell").waitUntilExists(timeout: 15), "對話紀錄沒有接上 shell 區塊")
            app.dismissKeyboard()
        }
        step("附加影片(#474)") {
            // 相簿挑選器在另一個行程;`-uiTestingSimulatedVideo` 讓「影片」直接給一支小影片。
            app.element("composer.attach").tap()
            XCTAssertTrue(app.element("attach.panel").waitUntilExists(timeout: 5), "沒有附加面板")
            let video = app.element("attach.video")
            XCTAssertTrue(video.waitUntilExists(timeout: 5), "附加面板沒有「影片」")
            // 沒有相簿權限(預設 `.denied`)時面板仍有按鈕(原 testAttachPanelWithoutPhotoAccessShowsOnlyButtons;沒照片的 model 由 RecentPhotoPagerTests.emptyAlbum 守)。
            XCTAssertTrue(app.element("attach.photos").exists, "附加面板沒有「照片」")
            video.tap()
            XCTAssertTrue(app.element("composer.attachment.0").waitUntilExists(timeout: 20), "挑影片後輸入列沒有附件卡")
            XCTAssertTrue(app.element("composer.videoPreparation").waitUntilGone(timeout: 10), "影片準備中的進度沒有結束")
            app.element("composer.attachment.remove.0").tap()
            XCTAssertTrue(app.element("composer.attachment.0").waitUntilGone(timeout: 5), "移除後附件卡還在")
            app.dismissKeyboard()
        }
        step("貼上大照片(#687)") {
            // `-uiTestingLargeImageClipboard`:剪貼簿是 12MP 的 JPEG 原始資料;貼上後畫面不卡、加成附件卡。
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            // 附加面板沒有「貼上」:從輸入框的系統「貼上」選單貼。
            let text = app.element("composer.text")
            text.tap()
            XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有叫出來")
            text.press(forDuration: 1.0)
            let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Paste")).firstMatch
            XCTAssertTrue(paste.waitUntilExists(timeout: 5), "輸入框沒有「Paste」")
            paste.tap()
            // 系統的貼上許可不一定出現:等許可或附件其中一個。
            _ = UITestWait.until(timeout: 10) {
                app.element("composer.attachment.0").existsWithoutIdle || ["Allow Paste", "允許貼上"].contains { springboard.buttons[$0].existsWithoutIdle }
            }
            for label in ["Allow Paste", "允許貼上"] where springboard.buttons[label].exists {
                springboard.buttons[label].tap()
            }
            XCTAssertTrue(app.element("composer.attachment.0").waitUntilExists(timeout: 20), "貼上大照片沒有加成附件卡")
            app.element("composer.attachment.remove.0").tap()
            XCTAssertTrue(app.element("composer.attachment.0").waitUntilGone(timeout: 5), "移除後附件卡還在")
            app.dismissKeyboard()
        }
        step("長按 Agent 回覆 → 回覆(#1525)→ 複製(#1523;放在貼上大照片之後,複製會覆蓋剪貼簿)") {
            let reply = app.descendants(matching: .any).matching(identifier: "conversation.agent")
                .matching(NSPredicate(format: "label CONTAINS 'This is the demo host'")).firstMatch
            reply.press(forDuration: 1.0)
            let replyItem = app.buttons["Reply"].firstMatch
            XCTAssertTrue(replyItem.waitUntilExists(timeout: 5), "訊息選單沒有「Reply」")
            replyItem.tap()
            let composer = app.element("composer.text")
            XCTAssertTrue(app.waitForKeyboard(), "回覆後輸入列沒有取得焦點")
            composer.expectValue(containing: "> This is the demo host", timeout: 5)
            composer.clearDraft()
            app.dismissKeyboard()
            reply.press(forDuration: 1.0)
            let copy = app.buttons["Copy"].firstMatch
            XCTAssertTrue(copy.waitUntilExists(timeout: 5), "長按 Agent 回覆沒有出現訊息選單的「Copy」")
            XCTAssertTrue(app.buttons["Share"].firstMatch.exists, "訊息選單沒有「Share」")
            copy.tap()
            XCTAssertTrue(copy.waitForNonExistence(timeout: 3), "選單沒有收起")
        }
        step("長按使用者訊息 → 選擇(#1526)") {
            let mine = app.descendants(matching: .any).matching(identifier: "conversation.user")
                .matching(NSPredicate(format: "label CONTAINS 'Add a header row too?'")).firstMatch
            XCTAssertTrue(app.revealInConversation(mine), "沒有剛送出的使用者訊息")
            mine.press(forDuration: 1.0)
            let select = app.buttons["Select"].firstMatch
            XCTAssertTrue(select.waitUntilExists(timeout: 5), "長按使用者訊息沒有訊息選單的「Select」")
            select.tap()
            XCTAssertTrue(app.menuItems["Copy"].firstMatch.waitUntilExists(timeout: 5), "選擇後沒有出現文字選單")
            app.tap()
        }
        step("用量環與「⋯」→ 權限模式") {
            XCTAssertTrue(app.conversationBar.waitUntilExists(timeout: 10), "沒有聊天頂列")
            // 用量環的 VoiceOver 句子只取 Context(#1500);要讀到數字(不接受空環的「Usage」)。
            let ring = app.buttons["conversation.usage"].firstMatch
            XCTAssertTrue(UITestWait.until(timeout: 15) { ring.label.hasPrefix("Usage: Context ") }, "用量環句子不是 Context:\(ring.label)")
            XCTAssertFalse(ring.label.contains("Weekly") || ring.label.contains("5 Hours"), "用量環不該取方案用量:\(ring.label)")
            ring.tap()
            XCTAssertTrue(app.element("conversation.panel").waitUntilExists(timeout: 5), "點用量環沒有開出面板")
            XCTAssertTrue(app.element("usage.sheet.context").waitUntilExists(timeout: 5), "面板沒有 Context 卡片")
            let contextLabel = app.element("usage.sheet.context").label
            XCTAssertTrue(contextLabel.hasPrefix("Context, "), "Context 圓環卡的 VoiceOver 句子不對:\(contextLabel)")
            for removed in ["panel.model", "panel.permissionMode", "panel.todos", "panel.backgroundAgents"] {
                XCTAssertFalse(app.element(removed).exists, "面板只放用量與 Context,不該有 \(removed)(#712)")
            }
            XCTAssertFalse(app.buttons["Accept Edits"].firstMatch.exists, "面板不該有權限模式")
            app.buttons["panel.close"].tap()
            XCTAssertTrue(app.element("conversation.panel").waitUntilGone(timeout: 5), "面板沒有關閉")
            app.conversationMoreItem("menu.permissionMode").tap()
            XCTAssertTrue(app.element("menu.sheet.permissionMode").waitUntilExists(timeout: 5), "「⋯」→ 權限模式沒有開出 sheet")
            let accept = app.buttons["Accept Edits"].firstMatch
            XCTAssertTrue(accept.waitUntilExists(timeout: 10), "sheet 裡沒有 Accept Edits")
            accept.tap()
            XCTAssertTrue(app.element("menu.sheet.permissionMode").waitUntilGone(timeout: 15), "切換成功後 sheet 沒有自動關閉")
            XCTAssertTrue(app.conversationMoreItem("menu.permissionMode").label.contains("Accept Edits"), "「⋯」的權限模式副標沒有顯示 Accept Edits")
            // 收起「⋯」選單,下一步才能重新打開。
            app.dismissConversationMenu()
        }
        step("模型選擇 sheet 與推理強度子頁(#384)") {
            // 輸入列收合時沒有模型膠囊:從「⋯」→ 模型與推理強度開同一張 sheet(#515)。
            app.conversationMoreItem("menu.model").tap()
            XCTAssertTrue(app.element("model.picker").waitUntilExists(timeout: 15), "sheet 裡沒有模型勾選列")
            let effortRow = app.element("model.effort")
            // 模型清單比半高的 sheet 長時,推理強度列在畫面外(清單是 lazy 的):先捲到位。
            XCTAssertTrue(app.scrollIntoView(effortRow, timeout: 10), "sheet 裡沒有推理強度列")
            effortRow.tap()
            XCTAssertTrue(app.element("effort.picker").waitUntilExists(timeout: 15), "子頁沒有層級勾選列")
            let high = app.buttons.matching(NSPredicate(format: "label CONTAINS 'High' AND NOT label CONTAINS 'Extra'")).firstMatch
            XCTAssertTrue(high.waitUntilExists(timeout: 5), "子頁沒有 High 層級")
            high.tap()
            XCTAssertTrue(high.wait(for: NSPredicate(format: "isSelected == true"), timeout: 10), "點層級沒有打勾")
            // 返回確認推理強度並回到模型列。
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.element("model.picker").waitUntilExists(timeout: 15), "返回後沒有回到模型列")
            // Ultracode(#1448):Demo 的 Claude 聊天由主機回報、切換走主機;開關從關變開。
            let ultracode = app.switches["model.ultracode"]
            XCTAssertTrue(app.scrollIntoView(ultracode, timeout: 10), "sheet 裡沒有 Ultracode 開關")
            XCTAssertEqual(ultracode.value as? String, "0", "Ultracode 一開始應該是關的")
            // 列的中央是文字,開關在最右邊:點右側才會翻開關。
            ultracode.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            XCTAssertTrue(ultracode.wait(for: NSPredicate(format: "value == '1'"), timeout: 15), "點開關後 Ultracode 沒有變成開(value=\(String(describing: ultracode.value)) enabled=\(ultracode.isEnabled) failure=\(app.element("model.failure").exists) lock=\(app.element("model.ultracode.lock").exists))")
            app.element("model.close").tap()
            XCTAssertTrue(app.element("model.picker").waitUntilGone(timeout: 5), "xmark 沒有關閉 sheet")
            app.dismissKeyboard()
        }
        step("變更頁") {
            app.conversationMoreItem("changes.open").tap()
            let summary = app.descendants(matching: .any)["changes.summary"].firstMatch
            XCTAssertTrue(summary.waitUntilExists(timeout: 10), "沒有變更清單")
            back(app)
        }
        step("終端機:同頁的兩種模式,返回回列表,重開記住上次模式(#1193)") {
            app.openConversationTerminal()
            XCTAssertTrue(app.descendants(matching: .any)["terminal.screen"].firstMatch.waitUntilExists(timeout: 10), "沒有打開終端機")
            // 頂列沒有標題與副標題,右上只有「聊天」與字級;聊天頂列的終端機鈕念「Terminal」。
            XCTAssertFalse(app.terminalHeader.contains("Tidy up the CSV export"), "終端機頂列不該有標題:\(app.terminalHeader)")
            // 終端機畫面一出現就立刻查頂列會在工具列還沒掛好時落空(偶發):等它出現,不用 `.exists` 單次取樣。
            XCTAssertTrue(app.buttons["terminal.fontSize"].firstMatch.waitUntilExists(timeout: 10), "終端機頂列沒有字級鈕")
            XCTAssertFalse(app.buttons["terminal.close"].firstMatch.exists, "從聊天進來的終端機不該有關閉鈕")
            // 終端機模式按返回直接回聊天列表(不是回聊天)。
            back(app)
            XCTAssertTrue(app.reveal(ledger), "終端機模式按返回沒有回到聊天列表")
            // 重新點開同一個聊天:顯示上次的模式(終端機)。
            ledger.tap()
            XCTAssertTrue(app.descendants(matching: .any)["terminal.screen"].firstMatch.waitUntilExists(timeout: 10), "重開聊天沒有顯示上次的終端機模式")
            // 互切(#919):終端機頂列的聊天鈕回到該 Agent 的對話,聊天頂列的終端機鈕念「Terminal」。
            // AX 字級時聊天鈕可能收進「More」溢出選單,所以走 tapToolbarItem。
            app.tapToolbarItem("chat.open", overflowLabel: "Chat")
            XCTAssertTrue(app.conversationBar.waitUntilExists(timeout: 10), "點聊天鈕後沒有回到對話")
            let toTerminal = app.buttons["terminal.open"].firstMatch
            XCTAssertTrue(toTerminal.waitUntilExists(timeout: 5), "回到對話後沒有終端機鈕")
            XCTAssertEqual(toTerminal.label, "Terminal", "終端機鈕的 VoiceOver 標籤")
        }
        step("別的聊天變成需要你:橫幅出現,點了開 notes 的聊天") {
            let open = app.buttons["needsYou.banner.open"]
            XCTAssertTrue(open.waitUntilExists(timeout: 20), "別的聊天變成需要你後沒有橫幅")
            XCTAssertTrue(open.label.hasPrefix("notes"), "橫幅沒有寫出 notes:\(open.label)")
            open.tap()
            // 聊天頂端沒有標題(#739):橫幅已寫出 notes,這裡確認聊天畫面出現。
            XCTAssertTrue(app.conversationBar.waitUntilExists(timeout: 10), "點橫幅後沒有開出 notes 聊天")
            XCTAssertTrue(app.element("needsYou.banner").waitUntilGone(timeout: 5), "已經在那個聊天,橫幅該消失")
        }
        step("返回後需要你的聊天排在列表前面,沒有獨立的「需要你」段落(#1225)") {
            back(app)
            let notes = app.element("spaces.tab.demo/w3:t1")
            XCTAssertTrue(app.reveal(notes), "返回後列表沒有 notes")
            XCTAssertTrue(notes.label.contains("Needs You"), "notes 沒有需要你的狀態:\(notes.label)")
            XCTAssertTrue(notes.label.contains("Just now"), "最新轉變成需要你的 notes 沒有「剛剛」標記:\(notes.label)")
            // 剛打開過 notes 的聊天:看過了,不再是未看過(Tab 名稱回一般字重)。
            XCTAssertTrue(notes.label.hasPrefix("Tab 1, "), "notes 朗讀句格式不對(開過後句首不該再有 New Activity):\(notes.label)")
            XCTAssertFalse(notes.label.contains("New Activity"), "打開過的 notes 不該還是未看過:\(notes.label)")
            XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "spaces.tab.demo/w2:t1").count, 1, "weather-app 在列表中只該出現一次")
        }
        // 接在最後(會改 weather-app 的狀態):從「需要你」段落打開 weather-app,subagent 卡、回答 Bash 權限。
        step("從列表開 weather-app:subagent 卡展開") {
            app.element("spaces.tab.demo/w2:t1").tapWhenReady()
            XCTAssertTrue(app.staticTexts["Check how the widget refreshes"].waitUntilExists(timeout: 10), "沒有 subagent 卡")
            let subagentCard = app.element("conversation.subagent").firstMatch
            XCTAssertTrue(subagentCard.waitUntilExistsAndSettled(timeout: 5), "沒有 subagent 卡片")
            // 問題卡是列表的一列(#680),列表從底部開啟時 subagent 卡可能在「需要你」橫幅底下:先捲到不被蓋住再點。
            XCTAssertTrue(app.revealInConversation(subagentCard), "subagent 卡被橫幅蓋住,捲不出來")
            subagentCard.tap()
            XCTAssertTrue(app.element("conversation.subagent.result").waitUntilExists(timeout: 5), "點卡片沒有展開結果")
        }
        step("在手機核准 Bash 權限(#762)") {
            // Claude Code 的權限請求經 hook 綁請求識別碼送到手機(#762、#807)。
            let card = app.element("approval.card")
            XCTAssertTrue(card.waitUntilExists(timeout: 10), "沒有核准卡")
            // 核准卡在對話列表裡,展開結果後要捲到動作看得到才點。
            let allow = app.element("approval.allowOnce")
            XCTAssertTrue(app.revealInConversation(allow), "捲不到核准卡的「允許一次」")
            // 輸入列送出的文字當拒絕理由(#976):核准等待中輸入列上方說明,送出後卡片收掉、輸入框清空。
            XCTAssertTrue(app.element("composer.denyReasonHint").waitUntilExists(timeout: 5), "核准等待中輸入列沒有「當拒絕理由」的說明")
            XCTAssertTrue(app.element("composer.denyReasonHint.cancel").exists, "說明上沒有改回一般訊息的按鈕")
            let text = app.element("composer.text")
            XCTAssertTrue(text.waitUntilExists(timeout: 5), "沒有輸入框")
            text.tap()
            text.typeEnglish("use rg instead")
            app.element("composer.send").tap()
            XCTAssertTrue(app.element("composer.denyReasonHint").waitUntilGone(timeout: 10), "送出後說明還在")
            // 回答後核准卡立刻收掉(沒有「已回答」結果樣式),對話最底也不留回音(#1593)。
            XCTAssertTrue(card.waitUntilGone(timeout: 10), "回答後核准卡還在")
            XCTAssertFalse(app.element("approval.resolution").exists, "回答後不該再有結果樣式")
            XCTAssertFalse(allow.exists || app.element("approval.deny").exists, "回答後選項按鈕應該收掉")
            XCTAssertFalse(app.element("prompt.answered").exists || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "You chose")).firstMatch.exists, "回答後最底不該留「你選了…」回音")
        }
        step("內容不完整的核准卡沒有允許、可以拒絕(#1703)") {
            let text = app.element("composer.text")
            text.tapWhenReady()
            text.typeEnglish("ask partial")
            app.element("composer.send").tap()
            app.dismissKeyboard()
            let deny = app.element("approval.deny")
            XCTAssertTrue(app.revealInConversation(deny), "捲不到不完整核准卡的「拒絕」")
            XCTAssertTrue(app.element("approval.warning").exists, "沒有說明看到的不是全部")
            XCTAssertFalse(app.element("approval.allowOnce").exists, "內容不完整不該能允許")
            deny.tap()
            XCTAssertTrue(app.element("approval.card").waitUntilGone(timeout: 10), "拒絕後核准卡還在")
        }
        step("只停一個背景子 Agent:寫出是哪一個,確認後停那一個(#1722)") {
            let text = app.element("composer.text")
            text.tapWhenReady()
            text.typeEnglish("ask subagents")
            app.element("composer.send").tap()
            app.dismissKeyboard()
            app.conversationMoreItem("menu.backgroundAgents").tap()
            app.buttons["subagent.stop.0"].firstMatch.tapWhenReady()
            XCTAssertTrue(app.staticTexts["Stop “Review the export tests”?"].waitUntilExists(timeout: 10), "確認沒有寫出是哪一個")
            app.buttons["subagent.stop.confirm"].firstMatch.tap()
            let result = app.element("subagent.stop.result")
            XCTAssertTrue(result.wait(for: NSPredicate(format: "label CONTAINS 'Stopped “Review the export tests”'"), timeout: 15), "沒有停止結果")
            app.buttons["sheet.close"].firstMatch.tapWhenReady()
        }
        step("離線內容:看得到讀過的聊天,清除前先確認(#1724)") {
            app.buttons["BackButton"].firstMatch.tapWhenReady()
            app.openSettingsPage("offlineContent")
            XCTAssertTrue(app.element("settings.offline.toggle").waitUntilExists(timeout: 10), "沒有「保留離線內容」開關")
            let chats = app.element("settings.offline.chats")
            XCTAssertTrue(UITestWait.until(timeout: 10) { chats.exists && !chats.label.hasSuffix("0") && chats.label.contains(where: \.isNumber) }, "沒有列出讀過的聊天數:\(chats.label)")
            app.buttons["settings.offline.clear"].firstMatch.tap()
            let confirm = app.buttons["Clear"].firstMatch
            XCTAssertTrue(confirm.waitUntilExists(timeout: 10), "清除前沒有確認")
            confirm.tap()
            XCTAssertTrue(UITestWait.until(timeout: 10) { chats.label.hasSuffix("0") }, "清除後聊天數不是 0:\(chats.label)")
            let toggle = app.switches["settings.offline.toggle"].firstMatch
            toggle.tapSwitchControl()
            let turnOff = app.buttons["Turn Off and Delete"].firstMatch
            XCTAssertTrue(turnOff.waitUntilExists(timeout: 10), "關閉前沒有確認")
            turnOff.tap()
            XCTAssertTrue(UITestWait.until(timeout: 10) { toggle.value as? String == "0" }, "確認後開關沒有關上")
        }
    }

    /// 5 個 tab(#390):設定、主機、檔案、流量各自是 tab;新增聊天在聊天 tab 右上;帳號(未登入是登入頁)四個以上的 tab 都有;
    /// 沒有「⋯」選單;對話隱藏 tab bar、返回後回來。
    @MainActor
    func testTabsAndSignedOutAccount() {
        // `-uiTestingNoMember`:沒登入,Apple／Google 按鈕直接登入假後台;登入頁查無會員(404 member_not_found),加入頁照舊新建(#453)。
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingNoMember, .demoDeviceApproval, .uiTestingFileManagementOff])

        // 新裝置核准(#904):開 app 就有一支新裝置在等。輸入 6 位數:先錯一次(說明不符)、再輸入新裝置畫面上的數字允許。
        step("新裝置核准:輸入數字、錯一次、允許") {
            let field = DeviceApprovalUITests.openSheet(app)
            let allow = app.buttons["deviceApproval.allow"]
            field.typeText("12345")
            XCTAssertFalse(allow.isEnabled, "只有 5 位數就能允許")
            field.typeText("6")
            XCTAssertTrue(UITestWait.until(timeout: 5) { allow.isEnabled }, "輸入 6 位數後不能允許")
            allow.tap()
            XCTAssertTrue(app.descendants(matching: .any)["deviceApproval.notice"].waitUntilExists(timeout: 10), "輸入錯的數字沒有說明")
            field.tap()
            field.typeText("482913")
            XCTAssertTrue(UITestWait.until(timeout: 5) { allow.isEnabled })
            allow.tap()
            XCTAssertTrue(app.buttons["deviceApproval.allow"].waitUntilGone(timeout: 10), "允許後畫面沒有收起來")
        }

        step("沒有「⋯」選單,右上依 tab 不同") {
            XCTAssertTrue(app.buttons["toolbar.newChat"].firstMatch.waitUntilExists(timeout: 10), "聊天 tab 沒有新增聊天")
            XCTAssertFalse(app.buttons["toolbar.more"].exists, "不該再有「⋯」選單")
            app.openTab(.files)
            // 檔案管理沒開(預設):第一次進檔案 tab 自動跳出同意畫面(#1251);按「之後再說」後改顯示開啟鈕,
            // 按鈕再開同一份同意畫面,同意後留在檔案 tab 並載入檔案。
            // 同意畫面是半高 sheet,按鈕在下面(列表是 lazy):往上拉成全高才找得到。
            let summary = app.descendants(matching: .any)["fileManagement.consent.summary"].firstMatch
            XCTAssertTrue(summary.waitUntilExists(timeout: 10), "第一次進檔案 tab 沒有自動跳出同意畫面")
            let later = app.buttons["fileManagement.consent.later"].firstMatch
            // 拉不到全高時(偶發)再拉一次。
            XCTAssertTrue(UITestWait.until(timeout: 15) { if !later.exists { summary.swipeUp() }; return later.exists }, "同意畫面沒有「之後再說」")
            later.tap()
            XCTAssertTrue(later.waitUntilGone(timeout: 10), "「之後再說」後同意畫面沒收起來")
            let enable = app.buttons["files.switchedOff.enable"].firstMatch
            XCTAssertTrue(enable.waitUntilExists(timeout: 10), "「之後再說」後沒有開啟檔案管理的按鈕")
            enable.tap()
            let summaryAgain = app.descendants(matching: .any)["fileManagement.consent.summary"].firstMatch
            XCTAssertTrue(summaryAgain.waitUntilExists(timeout: 10), "按下開啟沒有跳出同意畫面")
            let agree = app.buttons["fileManagement.consent.agree"].firstMatch
            XCTAssertTrue(UITestWait.until(timeout: 15) { if !agree.exists { summaryAgain.swipeUp() }; return agree.exists }, "同意畫面沒有「同意並開啟」")
            agree.tap()
            XCTAssertTrue(app.buttons["files.upload"].firstMatch.waitUntilExists(timeout: 10), "同意後檔案 tab 沒有上傳")
            XCTAssertFalse(app.buttons["toolbar.account"].firstMatch.exists, "檔案 tab 不放帳號鈕(#852)")
            XCTAssertFalse(app.buttons["toolbar.newChat"].exists, "檔案 tab 不該有新增聊天")
            // 資料夾是 push(#620):進一層、tab bar 還在、左上「<」回第一層。
            let ledger = app.buttons["files.row.ledger"].firstMatch
            XCTAssertTrue(ledger.waitUntilExists(timeout: 10), "檔案 tab 沒有列出家目錄")
            ledger.tap()
            XCTAssertTrue(app.navigationBars["ledger"].waitUntilExists(timeout: 10), "沒有推進下一層")
            XCTAssertTrue(app.tabBars.firstMatch.exists, "下一層沒有保留 tab bar")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["files.row.ledger"].firstMatch.waitUntilExists(timeout: 10), "返回沒有回到第一層")
            // 主機檔案管理(#1137):點檔案以 QuickLook 預覽(經 files.download 分塊下載),關閉後回到列表;允許的根目錄只看、附可拷貝的指令。
            let readme = app.descendants(matching: .any)["files.row.README.md"].firstMatch
            // 列可能在「結束 Demo」膠囊或 tab bar 後面:捲出來再點沒被蓋住的部分。
            XCTAssertTrue(app.reveal(readme), "家目錄沒有 README.md")
            app.tapUncovered(readme)
            let preview = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "README")).firstMatch
            XCTAssertTrue(preview.waitUntilExists(timeout: 15), "點檔案沒有以 QuickLook 預覽")
            let done = preview.buttons["Done"].firstMatch
            (done.exists ? done : preview.buttons.firstMatch).tap()
            let allowedFolders = app.buttons["files.allowedFolders"].firstMatch
            XCTAssertTrue(app.scrollIntoView(allowedFolders, search: .up, limit: 4, timeout: 10), "預覽關閉後沒有回到列表")
            allowedFolders.tap()
            XCTAssertTrue(app.element("files.allowed.command").waitUntilExists(timeout: 10), "沒有顯示允許的資料夾與設定指令")
            app.buttons["files.allowed.done"].firstMatch.tap()
            app.openHostDetail()
            XCTAssertFalse(app.buttons["toolbar.account"].firstMatch.exists, "設定 tab 不放帳號鈕(#848)")
            // Demo 模式中設定 tab 的主機清單只有範例主機:只有範例狀態與登入 Shell,沒有「移除範例主機」;結束只靠退出膠囊(#392、#434、#741)。
            XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "主機 tab 沒有連線狀態")
            XCTAssertFalse(app.buttons["hosts.demo.remove"].exists, "範例主機不該再有「移除範例主機」")
            XCTAssertFalse(app.buttons["hosts.demo.addOwn"].exists, "範例主機頁不該有新增主機的入口")
            // 刻意偏離設計稿(#434):範例主機保留「登入 Shell」,App Review 用它開 Demo 的模擬終端機。
            XCTAssertTrue(app.overviewRow("hosts.tool.loginShell").exists, "範例主機沒有保留登入 Shell")
            app.openTab(.traffic)
            XCTAssertTrue(app.element("dataUsage.page").waitUntilExists(timeout: 10), "流量 tab 沒有網路流量頁")
            XCTAssertFalse(app.buttons["toolbar.account"].firstMatch.exists, "流量 tab 不放帳號鈕(#852)")
            XCTAssertFalse(app.buttons["hosts.add"].exists, "流量 tab 右上不放動作")
        }
        step("五個 tab 是聊天、Bot、檔案、流量、設定,沒有主機 tab;帳號頁在設定 tab 裡,返回回到設定根頁(#852)") {
            XCTAssertTrue(app.tabBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Settings")).firstMatch.exists, "沒有設定 tab")
            XCTAssertFalse(app.tabBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Hosts")).firstMatch.exists, "不該再有主機 tab")
            // 用量顯示(已用／剩餘)只在「所有主機用量」頁(ADR-0028)。
            app.openSettingsTab()
            let allUsage = app.buttons["hosts.allUsage"].firstMatch
            XCTAssertTrue(app.scrollIntoView(allUsage, search: .down) || allUsage.exists, "設定根頁沒有所有主機用量(#389)")
            allUsage.tap()
            XCTAssertTrue(app.element("crossHostUsage.display").waitUntilExists(timeout: 10), "所有主機用量沒有用量顯示的「已用／剩餘」(#389)")
            // 「!」說明鈕(#1153):頁頂點開單一路徑說明頁,按「完成」關閉、回到原處。
            let help = app.buttons["help.usageReading"]
            XCTAssertTrue(help.waitUntilExists(timeout: 5), "用量頁沒有「!」說明鈕")
            help.tap()
            XCTAssertTrue(app.element("help.sheet.usageReading").waitUntilExists(timeout: 5), "點「!」沒有開出說明頁")
            app.buttons["help.done"].tap()
            XCTAssertTrue(app.element("help.sheet.usageReading").waitUntilGone(timeout: 5), "按「完成」說明頁沒有關閉")
            back(app)
            app.openSettingsTab()
            // 根頁往下捲過(上一步把列捲到「結束 Demo」膠囊上方),帳號卡在畫面外時是 lazy,先捲回最上面。
            let accountCard = app.buttons["settings.accountCard"].firstMatch
            XCTAssertTrue(app.scrollIntoView(accountCard, search: .up) || accountCard.exists, "返回後沒有回到設定根頁")
        }
        step("新增聊天") {
            app.openNewChat()
            let page = app.element("newChat.page")
            XCTAssertTrue(page.waitUntilExists(timeout: 10), "沒有開出新增聊天")
            XCTAssertTrue(app.tabBars.firstMatch.exists, "新增聊天是 push,tab bar 要保留")
            XCTAssertTrue(app.element("newItem.host.demo").exists, "新增聊天第一格不是主機")
            // 有輸入時離開先確認(action sheet):留在頁面;確認放棄才離開。
            // 第一步是「新的聊天／舊的 session」;切到舊的 session 讀到整台主機的清單,再切回來打第一則訊息。
            let mode = app.element("newChat.mode")
            XCTAssertTrue(mode.waitUntilExists(timeout: 5), "新增聊天沒有「新的聊天／舊的 session」")
            app.buttons["Old Session"].tap()
            XCTAssertTrue(app.element("newChat.sessions").waitUntilExists(timeout: 10), "舊的 session 沒有列出整台主機的清單")
            XCTAssertFalse(app.buttons["newChat.chooseFolder"].exists, "舊的 session 不問資料夾")
            app.buttons["New Chat"].firstMatch.tap()
            XCTAssertTrue(app.buttons["newChat.chooseFolder"].waitUntilExists(timeout: 5) || app.scrollIntoView(app.buttons["newChat.chooseFolder"], search: .down), "切回新的聊天沒有 Workspace 清單")
            let message = app.textViews["newChat.message"].exists ? app.textViews["newChat.message"] : app.textFields["newChat.message"]
            app.scrollIntoView(message, search: .down)
            XCTAssertTrue(app.focusTextField(message), "第一則訊息欄沒有取得焦點")
            message.typeEnglish("ledger")
            // 鍵盤動畫中的點擊可能落空(#972):等鍵盤停下再點一次。
            XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有停下")
            let discard = app.buttons["Discard"].firstMatch
            XCTAssertTrue(app.buttons["newChat.back"].tap(expecting: discard), "有輸入時離開沒有先確認")
            // 從工具列按鈕展開的確認是錨在按鈕上的選單(系統不放取消鈕):點旁邊等於繼續編輯;有取消鈕時點它。
            let keep = app.buttons["Keep Editing"].firstMatch
            if keep.exists { keep.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45)).tap() }
            XCTAssertTrue(discard.waitUntilGone(timeout: 5), "確認沒有收起")
            XCTAssertTrue(page.exists, "選了繼續編輯還是離開了")
            XCTAssertTrue(app.buttons["newChat.back"].tap(expecting: discard), "再次離開沒有先確認")
            discard.tap()
            XCTAssertTrue(page.waitUntilGone(timeout: 5), "確認放棄後新增聊天沒有離開")
        }
        step("對話隱藏 tab bar,返回後回來") {
            app.openConversation(paneID: "w1:p1")
            XCTAssertTrue(app.tabBars.firstMatch.waitUntilGone(timeout: 5), "對話裡不該有 tab bar")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.tabBars.firstMatch.waitUntilExists(timeout: 5), "返回後 tab bar 沒有回來")
        }
        step("未登入點帳號卡開登入 sheet,先選登入或加入會員") {
            app.openAccount()
            XCTAssertTrue(app.element("account.signedOut").waitUntilExists(timeout: 10), "沒登入沒有顯示選擇頁")
            XCTAssertTrue(app.buttons["account.entry.signIn"].exists, "沒有「登入」")
            XCTAssertTrue(app.buttons["account.entry.join"].exists, "沒有「加入會員」")
            XCTAssertFalse(app.buttons["member.signIn.apple"].exists, "選擇前不該先看到 Apple 登入鈕")
            // 登入、加入是單一 sheet(#1263):左上是關閉,不是設定堆疊的返回。
            XCTAssertTrue(app.buttons["member.signIn.cancel"].exists, "登入 sheet 沒有左上關閉")
        }
        step("列尾 > 推入登入頁,系統返回第一下就回到選擇頁") {
            app.buttons["account.entry.signIn"].tap()
            XCTAssertTrue(app.element("account.entry.signInPage").waitUntilExists(timeout: 5), "沒有推入登入頁")
            app.buttons["BackButton"].firstMatch.tap()
            XCTAssertTrue(app.element("account.signedOut").waitUntilExists(timeout: 5), "第一下返回沒有回到選擇頁")
        }
        step("登入頁查無會員:擋下並問要不要加入,確認才進加入流程") {
            app.buttons["account.entry.signIn"].tap()
            XCTAssertTrue(app.buttons["member.signIn.apple"].waitUntilExists(timeout: 5), "沒有登入頁")
            app.buttons["member.signIn.apple"].tap()

            XCTAssertTrue(app.alerts["No Member Found"].waitUntilExists(timeout: 10), "查無會員沒有擋下並詢問")
            XCTAssertFalse(app.element("account.join.paywall").exists, "查無會員不該直接進加入流程")
            app.alerts["No Member Found"].buttons["member.notFound.join"].firstMatch.tap()
        }
        step("加入會員:略過 Plus,第 3 步只說明到設定分頁開通知,完成頁是會員已建立") {
            // 上一步按了「加入」已在加入第 1 步(不再回選擇頁)。
            XCTAssertTrue(app.buttons["member.signIn.apple"].waitUntilExists(timeout: 5), "加入第 1 步沒有 Apple 註冊鈕")
            XCTAssertEqual(app.staticTexts["member.entry.step"].label, "Step 1 of 3")
            XCTAssertTrue(app.buttons["BackButton"].firstMatch.exists, "第 1 步左上應是系統返回")
            app.buttons["member.signIn.apple"].tap()

            XCTAssertTrue(app.element("account.join.paywall").waitUntilExists(timeout: 10), "建立會員後沒有進開通 Plus")
            XCTAssertEqual(app.staticTexts["member.entry.step"].label, "Step 2 of 3")
            XCTAssertFalse(app.buttons["BackButton"].firstMatch.isHittable, "第 2 步起左上不是返回")
            XCTAssertTrue(app.buttons["member.signIn.cancel"].exists, "第 2 步起左上應是關閉(關掉 sheet)")
            app.buttons["account.join.secondary"].tap()

            // 通知不需要 Plus(#675):略過 Plus 後通知頁照常可用,不鎖定、不再要求開通 Plus。
            XCTAssertTrue(app.element("account.join.notifications").waitUntilExists(timeout: 5), "略過 Plus 後沒有可用的通知頁")
            XCTAssertFalse(app.element("account.join.notificationsLocked").exists, "略過 Plus 後通知不該鎖定")
            XCTAssertTrue(app.element("account.join.notificationsHint").exists, "第 3 步應說明到設定分頁開通知")
            XCTAssertTrue(app.staticTexts["Open Settings, choose a host, and turn on notifications there."].exists)
            // 設定根頁有「App 鎖」的就地開關(#1266,識別碼 settings.appLock):只排除它這一個,其餘任何開關出現都算失敗。
            // App 鎖的 Toggle 在 accessibility tree 有兩個節點:外層 settings.appLock 與沒有識別碼的內層開關(最多一個)。
            // 其餘任何開關(尤其是逐台主機的通知開關)出現都算失敗。
            let stray = app.switches.allElementsBoundByIndex.filter { $0.identifier != "settings.appLock" && !$0.identifier.isEmpty }
            XCTAssertTrue(stray.isEmpty, "加入流程不再逐台畫主機通知開關;多出:\(stray.map(\.identifier))")
            XCTAssertLessThanOrEqual(app.switches.matching(identifier: "").count, 1, "沒有識別碼的開關只能是 App 鎖的內層開關")
            XCTAssertEqual(app.staticTexts["member.entry.step"].label, "Step 3 of 3")
            XCTAssertTrue(app.buttons["account.join.primary"].label.contains("Continue"))
            XCTAssertFalse(app.staticTexts["Notifications need Purrdr Plus. You chose to activate it later, so this step is skipped for now."].exists)
            app.buttons["account.join.secondary"].tap()

            XCTAssertTrue(app.element("account.join.doneCreated").waitUntilExists(timeout: 5), "略過 Plus 的完成頁不是「會員已建立」")
            app.buttons["account.join.primary"].tap()
            // 加入完成:sheet 關閉、回到開啟它的設定根頁(不在設定堆疊推帳號頁)。
            XCTAssertTrue(app.element("account.join.doneCreated").waitUntilGone(timeout: 10), "開始使用後 sheet 沒有關閉")
            XCTAssertTrue(app.buttons["settings.accountCard"].firstMatch.waitUntilExists(timeout: 10), "開始使用後沒有回到設定根頁")
        }
        step("返回設定根頁,帳號卡還在") {
            app.closeAccountSheet()
            XCTAssertTrue(app.buttons["settings.accountCard"].firstMatch.waitUntilExists(timeout: 5), "返回後沒有回到設定根頁")
        }
    }

    /// Purrdr Plus 會員：帳號頁、通知、通知裝置。
    @MainActor
    func testPlusMemberAccount() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember, .seedHost])
        step("主機 tab 的通知開關在首頁(#742),有 Plus 時不鎖定") {
            app.openHostDetail()
            app.openHostNotifications()
            let toggle = app.switches["hosts.notifications.toggle"]
            XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 10, timeout: 10), "有 Plus 時通知子頁沒有通知開關")
            XCTAssertFalse(app.buttons["hosts.tool.notifications.locked"].exists, "有 Plus 不該鎖定通知")
            app.goBackOnePage()
            app.goBackOnePage()
        }
        step("帳號頁與通知裝置") {
            // 帳號在設定 tab 根頁的帳號卡(#852)。
            app.openAccountSheet()
            let card = app.element("account.plusCard.status")
            XCTAssertTrue(card.waitUntilExists(timeout: 10), "帳號頁沒有 Plus 卡")
            XCTAssertTrue(card.label.contains("Active"), "有 Plus 的卡不是已開通:\(card.label)")
            let link = app.element("member.pushDevices")
            XCTAssertTrue(app.scrollSheet("sheet.account", to: link, search: .down, timeout: 10), "帳號頁沒有通知裝置入口")
            link.tap()
            let device = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'account.pushDevice.' AND label CONTAINS 'Studio iPad'")).firstMatch
            XCTAssertTrue(device.waitUntilExists(timeout: 10), "通知裝置子頁沒有 Studio iPad")
        }
        step("帳號頁沒有主機通知;回主機首頁開通知,種類清單依後台;SSH 主機也經主機服務,只給 HTTPS 的種類同樣可開(#710、#742、#932)") {
            back(app)
            XCTAssertFalse(app.element("account.notifications").exists, "帳號頁不該有通知列")
            app.closeAccountSheet()
            app.openHostDetail()
            app.openHostNotifications()
            let host = PushSettingsUITests.seededHost
            let toggle = app.switches["hosts.notifications.toggle"]
            XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 10, timeout: 10), "主機首頁沒有通知開關")
            // 開關還 disabled(支援狀態載入中)時點擊無效且不報錯:等可用再點(#972)。
            let install = app.alerts.buttons["settings.push.install"].firstMatch
            XCTAssertTrue(toggle.tapSwitch(expecting: install), "沒有先確認安裝外掛")
            install.tap()
            toggle.expectValue("Notifications On")
            let kinds = app.element("hosts.notifications.kinds")
            XCTAssertTrue(app.scrollIntoView(kinds, search: .down, limit: 6, timeout: 5), "開啟後沒有通知種類")
            let daily = app.switches["hosts.push.\(host).kind.daily_limit_reached"]
            XCTAssertTrue(app.scrollIntoView(daily, search: .down, limit: 6, timeout: 10), "後台清單的「每日上限已達」沒有開關")
            XCTAssertTrue(daily.isEnabled)
            let queue = app.switches["hosts.push.\(host).kind.queue_paused"]
            XCTAssertTrue(app.scrollIntoView(queue, search: .down, limit: 4, timeout: 5), "只給 HTTPS 的種類沒有列出")
            XCTAssertTrue(queue.isEnabled, "SSH 主機也經主機服務,只給 HTTPS 的種類應該可以開(#932)")
            XCTAssertFalse(app.element("hosts.push.\(host).kind.queue_paused.reason").exists, "可以開的種類不該有停用說明")
        }
    }

    /// 模擬上架版(Purrdr Plus 編譯開關關閉,#678):帳號頁有登入與設定,沒有 Plus 卡、付費牆入口與主機同步,也沒有主機通知(#742);
    /// 帳號頁看得到今日上限、主機通知區沒有,主機首頁沒有主機同步;新增主機引導最後一頁照常有通知開關。
    @MainActor
    func testStoreBuildAccount() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusOff, .uiTestingMember, .seedHost])
        step("帳號頁沒有 Plus 卡與主機同步,也沒有通知列,仍有通知裝置與設定") {
            app.openAccountSheet()
            XCTAssertTrue(app.element("member.pushDevices").exists || app.scrollSheet("sheet.account", to: app.element("member.pushDevices"), search: .both, timeout: 5), "上架版帳號頁沒有通知裝置")
            XCTAssertFalse(app.element("account.notifications").exists, "帳號頁不該有通知列(通知在主機首頁)")
            // 今日推播上限是帳號層級,只在帳號頁一處(ADR-0028;#1147,尚未跑過)。
            let dailyLimit = app.descendants(matching: .any)["hosts.push.usage"].firstMatch
            XCTAssertTrue(dailyLimit.waitUntilExists(timeout: 10) || app.scrollSheet("sheet.account", to: dailyLimit, search: .both, timeout: 5), "帳號頁沒有今日上限")
            XCTAssertTrue(dailyLimit.label.contains("23") && dailyLimit.label.contains("100"), "今日上限列內容不對:\(dailyLimit.label)")
            XCTAssertFalse(app.element("account.plusCard").exists, "上架版不該有 Plus 卡")
            XCTAssertFalse(app.element("account.plusCard.status").exists, "上架版不該有 Plus 卡")
            XCTAssertFalse(app.buttons["account.plusCard.primary"].exists, "上架版不該有開通 Plus 的按鈕")
            XCTAssertFalse(app.element("account.locked.hostSync").exists, "上架版不該有鎖定的主機同步列")
            XCTAssertFalse(app.switches["settings.hostSync"].exists, "上架版不該有主機同步開關")
            XCTAssertFalse(app.element("account.locked.notifications").exists, "通知只需登入,不該鎖定")
            app.closeAccountSheet()
            XCTAssertTrue(app.tabBars.firstMatch.waitUntilExists(timeout: 5), "關閉後 tab bar 沒有回來")
        }
        step("主機首頁的通知區沒有今日上限(只在帳號頁),也沒有主機同步與付費牆") {
            app.openHostDetail()
            app.openHostNotifications()
            XCTAssertFalse(app.descendants(matching: .any)["hosts.push.usage"].firstMatch.exists, "主機通知區不該重複今日上限")
            app.goBackOnePage()
            XCTAssertFalse(app.element("hosts.sync").exists || app.element("hosts.sync.signIn").exists, "上架版主機首頁不該有主機同步")
            XCTAssertFalse(app.element("plus.benefits").exists, "上架版不該有付費牆")
        }
        step("新增主機引導最後一頁照常有通知開關") {
            app.openSettingsTab()
            let add = app.buttons["hosts.add"]
            XCTAssertTrue(add.waitUntilExists(timeout: 5))
            add.tap()
            app.buttons["guide.option.macOS"].tapWhenReady()
            app.buttons["guide.option.ssh"].tapWhenReady()
            app.buttons["guide.option.tailscale"].tapWhenReady()
            app.buttons["guide.next"].tapWhenReady()
            let address = app.textFields["guide.field.address"]
            XCTAssertTrue(address.waitUntilExists(timeout: 5))
            address.tap()
            address.typeEnglish("studio-mac")
            let username = app.textFields["guide.field.username"]
            username.tap()
            username.typeEnglish("ray")
            app.buttons["guide.next"].tapWhenReady()
            let save = app.buttons["guide.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 15), "沒有通過連線測試")
            save.tap()
            app.continuePastHostServiceCheck()
            XCTAssertTrue(app.buttons["guide.done"].waitUntilExists(timeout: 5))
            XCTAssertTrue(app.element("guide.notifications").waitUntilExists(timeout: 10), "上架版最後一頁沒有通知開關")
            XCTAssertFalse(app.element("guide.signIn").exists, "已登入不該要求登入")
            app.buttons["guide.done"].tap()
        }
    }

    /// 數據用量;最後(會改選取中主機)接兩個主機值(#390):在檔案 tab 換「選取中主機」不改聊天 tab 的「目前主機」篩選。
    @MainActor
    func testDataUsageThenFilesHostMenuDoesNotChangeChatFilter() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .seedUnreachableHost, .seedDataUsage])
        step("主機 tab 總頁:狀態、用量區、這台主機的入口(#392)") {
            // 兩台主機同時存在時選取中的不一定是 Studio Mac(連不上的 Build Box 沒有用量):在設定明確點 Studio Mac(不改選取中主機)。
            app.openSettingsTab()
            let studioRow = app.settingsHostRow("Studio Mac")
            XCTAssertTrue(studioRow.waitUntilExists(timeout: 10))
            XCTAssertFalse(studioRow.label.contains("through"), "主機清單列不該再有連線方式:\(studioRow.label)")
            let buildBoxRow = app.settingsHostRow("Build Box")
            XCTAssertTrue(buildBoxRow.waitUntilExists(timeout: 10))
            XCTAssertFalse(buildBoxRow.label.contains("through"), "主機清單列不該再有連線方式:\(buildBoxRow.label)")
            app.openHostDetail("Build Box")
            // 連線方式列(#1417):右側文字是方式名稱,VoiceOver 的完整句子在 value。
            let buildBoxConnection = app.element("hosts.connection")
            XCTAssertTrue(buildBoxConnection.wait(timeout: 30) { (($0.value as? String) ?? "").contains("Couldn’t connect through Tailscale (SSH)") }, "Build Box 詳細頁沒有寫明連不上的連線方式:\(String(describing: buildBoxConnection.value))")
            XCTAssertFalse(((buildBoxConnection.value as? String) ?? "").contains("Connected through"), "連不上的 Build Box 不該顯示已連線")
            app.goBackOnePage()
            app.openHostDetail("Studio Mac")
            let studioConnection = app.element("hosts.connection")
            XCTAssertTrue(studioConnection.wait(timeout: 10) { (($0.value as? String) ?? "").contains("Connected through Tailscale (SSH)") }, "Studio Mac 詳細頁沒有連線方式:\(String(describing: studioConnection.value))")
            XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "沒有連線狀態")
            // 用量(#743、#1267):主機首頁沒有用量區與圓環卡,用量只有設定根頁的「用量」頁。
            XCTAssertFalse(app.element("usage.card.claudeCode.fiveHour").exists, "主機首頁不該有用量圓環卡(#1267)")
            XCTAssertFalse(app.element("usage.agent").exists, "主機首頁不該有用量區的 Agent 選擇")
            XCTAssertFalse(app.buttons["usage.capture.claudeCode"].exists, "首頁還有單獨用量頁的入口(#743)")
            // 沒有 Plus 也能用通知(#675):不再鎖定;沒登入帳號時通知區是「需要登入帳號」(#742)。
            XCTAssertFalse(app.buttons["hosts.tool.notifications.locked"].exists, "通知不再需要 Plus,不該鎖定")
            app.openHostNotifications()
            XCTAssertTrue(app.scrollIntoView(app.buttons["hosts.notifications.signIn"], search: .down, limit: 10, timeout: 5), "沒登入時通知區沒有「需要登入帳號」")
            app.goBackOnePage()
            app.flingToBottom()
            XCTAssertTrue(app.scrollIntoView(app.buttons["hosts.tool.loginShell"].firstMatch, search: .up, limit: 12, timeout: 5), "首頁沒有登入 Shell")
        }
        step("主機的 Agent 設定在首頁:關掉 Codex 後用量區不再列、新增聊天不再出現 Codex(#477、#742)") {
            // 啟用開關在主機頁 Agent 區的列上(#1148、#1354)。
            app.openHostAgentsList()
            let codex = app.switches["hosts.agents.codex"]
            XCTAssertTrue(app.scrollIntoView(codex, search: .both, limit: 10, timeout: 10), "Agent 列表頁沒有 Codex 開關")
            XCTAssertTrue(codex.waitUntilExistsAndSettled(timeout: 5), "Codex 開關沒有穩定")
            XCTAssertEqual(codex.value as? String, "1", "既有主機升級後應預設開啟目前顯示用量的 Codex")
            // 啟用 Agent 就是同意(#1486):開關下沒有子開關、同意畫面,只有一句狀態。
            XCTAssertFalse(app.element("hostStatus.codexTitle.state").exists, "Codex 下不該再有標題設定(#1486)")
            // 等開關位置穩定再點,並以 value 確認真的關掉(#716)。
            XCTAssertTrue(app.scrollIntoView(codex, search: .up, limit: 12, timeout: 10), "回不到 Codex 開關")
            XCTAssertTrue(codex.waitUntilExistsAndSettled(timeout: 5), "Codex 開關沒有穩定")
            XCTAssertTrue(codex.setSwitch(to: "0"), "Codex 開關沒有關掉")
            // 結果看用量頁(#1267):回到設定根頁,關掉的 Codex 不在,Claude 還在。
            app.goBackOnePage()
            app.openUsagePage()
            XCTAssertTrue(app.scrollIntoView(app.element("usage.card.claudeCode.fiveHour"), search: .up, limit: 12, timeout: 10), "Claude 用量被一起關掉了")
            XCTAssertFalse(app.scrollIntoView(app.element("usage.card.codex.fiveHour"), search: .up, limit: 12), "關掉 Codex 後用量頁還列著它")
            app.goBackOnePage()
            app.openHostDetail("Studio Mac")
        }
        step("主機頁(#855、#1272):名稱與外觀是子頁、連線方式是第 3 層、移除主機只有最底一個入口") {
            let nameAndAppearance = app.element("hosts.nameAndAppearance")
            app.flingToBottom()
            XCTAssertTrue(app.scrollIntoView(nameAndAppearance, search: .both, limit: 12, timeout: 5), "主機頁沒有名稱與外觀")
            nameAndAppearance.tap()
            XCTAssertTrue(app.scrollIntoView(app.buttons["hostEditor.icon.board"], search: .down, limit: 8, timeout: 5), "名稱與外觀頁沒有圖示")
            back(app)
            let connection = app.buttons["hosts.connection"]
            XCTAssertTrue(app.scrollIntoView(connection, search: .up, limit: 24, timeout: 10), "首頁沒有連線設定")
            app.bringIntoVisibleBand(connection)
            connection.tap()
            // 連線方式頁(設定第 3 層,#1269):清單、新增入口;只有一組時沒有自動備援開關。
            XCTAssertTrue(app.navigationBars["Connection Methods"].waitUntilExists(timeout: 5), "沒有開出連線方式頁")
            XCTAssertTrue(app.buttons["connections.add"].exists, "連線方式頁沒有「新增連線方式」")
            XCTAssertFalse(app.switches["connections.failover"].exists, "只有一組連線方式時不該有自動備援開關")
            let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'connections.row.'"))
            XCTAssertEqual(rows.count, 1, "種子主機應該只有一組連線方式")
            rows.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Connection Settings"].waitUntilExists(timeout: 5), "沒有推入連線設定頁")
            XCTAssertFalse(app.textFields["hostEditor.name"].exists, "連線設定不該有名稱欄")
            // 編輯單組連線(#1375、設定第 4 層):沒有連線方式三選一、沒有「⋯」選單,左上只有系統返回鈕。
            XCTAssertFalse(app.descendants(matching: .any)["hostEditor.method.https"].firstMatch.exists, "編輯單組連線不該列連線方式")
            XCTAssertFalse(app.buttons["connections.detail.menu"].exists, "編輯單組連線左上不該有「⋯」選單")
            // 存檔前要先測試連線(沒改任何東西時儲存是停用的)。
            let test = app.buttons["hostEditor.test"]
            XCTAssertTrue(app.scrollIntoView(test, search: .down, limit: 8, timeout: 5), "連線設定沒有測試連線")
            test.tap()
            let save = app.buttons["hostEditor.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 5), "連線設定右上沒有儲存")
            XCTAssertTrue(UITestWait.until(timeout: 20) { save.isEnabled }, "測試連線後儲存仍是停用")
            save.tap()
            // 儲存後 sheet 收起、回到連線方式頁,再返回那台主機的詳細頁。
            XCTAssertTrue(app.navigationBars["Connection Settings"].waitUntilGone(timeout: 5), "儲存後沒有退出連線設定頁")
            XCTAssertTrue(app.navigationBars["Connection Methods"].waitUntilExists(timeout: 5), "儲存後沒有回到連線方式頁")
            // 新增第 2 組(Tailscale SSH):在 sheet 內測試連線、存檔;出現一次性的自動備援提問,開啟後有開關。
            app.buttons["connections.add"].tap()
            XCTAssertTrue(app.navigationBars["Add Connection Method"].waitUntilExists(timeout: 5), "沒有開出新增連線方式 sheet")
            app.descendants(matching: .any)["hostEditor.method.tailscaleSSH"].firstMatch.tapWhenReady()
            let address = app.textFields["hostEditor.address"]
            XCTAssertTrue(app.scrollIntoView(address, search: .down, timeout: 5), "新增連線方式沒有位址欄")
            XCTAssertTrue(app.focusTextField(address), "位址欄沒有取得焦點")
            address.typeEnglish("backup-mac")
            let keyboardDone = app.buttons["hostEditor.keyboardDone"]
            if keyboardDone.exists { keyboardDone.tap() }
            let account = app.textFields["hostEditor.username"]
            if account.exists {
                XCTAssertTrue(app.scrollIntoView(account, search: .down, limit: 6, timeout: 5), "帳號欄捲不到")
                XCTAssertTrue(app.focusTextField(account), "帳號欄沒有取得焦點")
                account.typeEnglish("demo")
            }
            if keyboardDone.exists { keyboardDone.tap() }
            let addTest = app.buttons["hostEditor.test"]
            XCTAssertTrue(app.scrollIntoView(addTest, search: .down, limit: 8, timeout: 5), "新增連線方式沒有測試連線")
            addTest.tap()
            XCTAssertTrue(UITestWait.until(timeout: 20) { save.isEnabled }, "新增連線方式測試後儲存仍是停用")
            save.tap()
            XCTAssertTrue(app.navigationBars["Add Connection Method"].waitUntilGone(timeout: 5), "儲存後沒有關掉新增 sheet")
            XCTAssertEqual(rows.count, 2, "新增後應該有兩組連線方式")
            app.buttons["connections.failoverPrompt.on"].tapWhenReady()
            let failover = app.switches["connections.failover"]
            XCTAssertTrue(app.scrollIntoView(failover, search: .down, limit: 6, timeout: 5), "有兩組連線方式卻沒有自動備援開關")
            XCTAssertEqual(failover.value as? String, "1", "按「開啟自動備援」後開關沒有打開")
            // 兩組以上:每列右側常駐系統的排序圖示(不必先按「編輯」),拖拉就能調優先順序。
            let handles = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Reorder'"))
            XCTAssertTrue(UITestWait.until(timeout: 5) { handles.count >= 2 }, "兩組以上的連線方式沒有排序圖示")
            // 長按一列:選單有「編輯」與「改用這組」(不是目前使用的那組才有),選了就改用它。
            rows.element(boundBy: 1).press(forDuration: 1.0)
            XCTAssertTrue(app.buttons["Edit"].firstMatch.waitUntilExists(timeout: 5), "長按選單沒有「編輯」")
            app.buttons["Use This One"].firstMatch.tapWhenReady()
            XCTAssertTrue(rows.element(boundBy: 1).label.contains("In Use"), "啟用後第 2 組沒有標示使用中")
            // 刪除現在不是使用中的那一組:長按選單 → 移除 → 確認;只剩一組時開關消失。
            rows.element(boundBy: 0).press(forDuration: 1.0)
            app.buttons["Delete Connection"].firstMatch.tapWhenReady()
            app.buttons["Delete Connection"].firstMatch.tapWhenReady()
            XCTAssertTrue(UITestWait.until(timeout: 5) { rows.count == 1 }, "刪除後沒有剩一組連線方式")
            XCTAssertTrue(failover.waitUntilGone(timeout: 5), "只剩一組時自動備援開關還在")
            app.goBackOnePage()
            XCTAssertTrue(connection.waitUntilExists(timeout: 5), "儲存後沒有回到主機詳細頁")
            XCTAssertTrue(app.scrollIntoView(app.buttons["hosts.delete"], search: .down, limit: 14, timeout: 5), "首頁最底沒有移除主機")
        }
        step("主機服務頁(P12、#1264):第 3 層,版本在頁內,沒有已配對裝置或更新說明的第 4 層") {
            let service = app.element("hosts.hostService")
            XCTAssertTrue(app.scrollIntoView(service, search: .up, limit: 14, timeout: 5), "主機頁沒有主機服務列")
            service.tap()
            XCTAssertTrue(app.element("hosts.hostService.page").waitUntilExists(timeout: 10), "沒有開出主機服務頁")
            XCTAssertTrue(app.scrollIntoView(app.element("hostStatus.hostService.version"), search: .down, limit: 12, timeout: 10), "主機服務頁沒有版本")
            XCTAssertFalse(app.element("hosts.pairedDevices.page").exists, "已配對裝置不該再是獨立的一頁")
            app.goBackOnePage()
            XCTAssertTrue(app.element("hosts.hostService").waitUntilExists(timeout: 5), "返回後沒有回到主機頁")
        }
        step("數據用量摘要") {
            app.openTab(.traffic)
            XCTAssertTrue(app.element("dataUsage.page").waitUntilExists(timeout: 10), "沒有數據用量頁")
            XCTAssertTrue(app.element("dataUsage.today").waitUntilExists(timeout: 5), "沒有今天的用量")
        }
        step("檔案 tab 換選取中主機不改聊天的目前主機篩選") {
            app.openTab(.chats)
            app.filterHosts("Studio Mac")
            XCTAssertTrue(app.buttons["toolbar.currentHost"].firstMatch.waitForLabel(containing: "Showing: Studio Mac", timeout: 5))

            app.openTab(.files)
            let picker = app.buttons["files.host"].firstMatch
            XCTAssertTrue(picker.waitUntilExists(timeout: 10), "檔案 tab 沒有主機選單")
            picker.tap()
            XCTAssertTrue(app.buttons["hostMenu.addHost"].firstMatch.waitUntilExists(timeout: 5), "主機選單沒有新增主機…")
            XCTAssertFalse(app.buttons["All Hosts"].exists, "檔案 tab 的主機選單不該列所有主機")
            app.buttons["Build Box"].firstMatch.tap()
            XCTAssertTrue(app.buttons["files.host"].firstMatch.waitForLabel(containing: "Build Box", timeout: 5))

            app.openTab(.chats)
            XCTAssertTrue(app.buttons["toolbar.currentHost"].firstMatch.waitForLabel(containing: "Showing: Studio Mac", timeout: 5), "換選取中主機不該改聊天的目前主機")
        }
    }

    /// 第一次開啟(歡迎頁,沒有主機):導覽頁的「開啟 Demo 模式」進 Demo → 每個 tab 都有退出膠囊 → 確認後回導覽頁 →
    /// 聊天空狀態、新增主機引導沒有 Demo 入口 → 帳號與設定的開關開啟再關閉(#741)。
    @MainActor
    func testWelcomeNoHostsGuideAndDemo() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingNoHosts, .showWelcome, .demoAgentSources])
        step("導覽頁:新增主機是主按鈕,Demo 是文字連結") {
            XCTAssertTrue(app.descendants(matching: .any)["sheet.welcome"].waitUntilExists(timeout: 10), "沒有歡迎頁")
            // 準備事項的主機包含 Windows(#26 已支援、#35)。
            let host = app.descendants(matching: .any)["welcome.requirement.host"].firstMatch
            XCTAssertTrue(host.waitUntilExists(timeout: 5), "沒有主機的準備事項")
            XCTAssertTrue(host.label.contains("Windows"), "沒提到 Windows:\(host.label)")
            XCTAssertTrue(host.label.contains("Linux"), host.label)
            XCTAssertTrue(app.buttons["welcome.addHost"].exists, "導覽頁沒有「Add Host」主按鈕")
            XCTAssertEqual(app.buttons["welcome.demo"].label, "Start Demo Mode")
            app.buttons["welcome.demo"].tap()
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")), "沒有回到列表")
        }
        step("「＋」各分頁只給自己的種類(#1712、#1739)") {
            app.buttons["toolbar.newChat"].firstMatch.tapWhenReady()
            XCTAssertTrue(app.element("newItem.project").waitUntilExists(timeout: 10), "聊天分頁的「＋」沒有選單")
            XCTAssertTrue(app.element("newItem.chat").exists, "選單少了新聊天")
            XCTAssertFalse(app.element("newItem.bot").exists || app.element("newItem.bot_group").exists, "聊天分頁不該有 Bot")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).tap()
            XCTAssertTrue(app.element("newItem.project").waitUntilGone(timeout: 5), "選單沒有收起")
            app.openTab(.bots)
            app.buttons["toolbar.newChat"].firstMatch.tapWhenReady()
            XCTAssertTrue(app.element("newItem.bot_group").waitUntilExists(timeout: 10), "Bot 分頁的「＋」沒有選單")
            XCTAssertTrue(app.element("newItem.bot").exists, "選單少了 Bot")
            XCTAssertFalse(app.element("newItem.project").exists, "Bot 分頁不該有專案")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).tap()
            XCTAssertTrue(app.element("newItem.bot_group").waitUntilGone(timeout: 5), "選單沒有收起")
            app.openTab(.chats)
        }
        step("其他來源的對話:列上寫明來源,長按沒有改名與關閉(#1601)") {
            let row = app.element("spaces.tab.demo/orca:demo-1")
            XCTAssertTrue(app.reveal(row), "沒有 Orca 那一列")
            XCTAssertTrue(row.label.contains("Orca"), "VoiceOver 沒念到來源:\(row.label)")
            let herdr = app.element("spaces.tab.demo/w1:t1")
            XCTAssertTrue(app.reveal(herdr), "沒有 herdr 那一列")
            XCTAssertTrue(herdr.label.contains("On Demo, ledger, herdr"), "有兩種來源時 herdr 的列也要標示(#1701):\(herdr.label)")
            XCTAssertTrue(app.reveal(row))
            row.press(forDuration: 1.2)
            XCTAssertTrue(app.buttons["Pin"].firstMatch.waitUntilExists(timeout: 5), "沒有釘選")
            XCTAssertFalse(app.buttons["Rename Tab…"].exists || app.buttons["Close Tab…"].exists, "不該有改名與關閉 Tab")
            // 點列表下方的空白收起(最頂端是動態島,點了不會收);收完才點得到底下的列。
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).tap()
            XCTAssertTrue(app.buttons["Pin"].firstMatch.waitUntilGone(timeout: 5), "選單沒有收起")
            XCTAssertTrue(UITestWait.until(timeout: 5) { row.isHittable }, "選單收起後點不到列")
        }
        step("Agent 之間的訊息是卡片、點開看全文;沒事可報是淡色一行;有建議的下一句(#1727、#1728)") {
            app.element("spaces.tab.demo/orca:demo-1").tapWhenReady()
            let quiet = app.element("conversation.quiet")
            XCTAssertTrue(quiet.waitUntilExists(timeout: 10), "沒有「沒有要回報的事」")
            let merged = app.buttons.matching(identifier: "conversation.agentMail")
                .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Docs Bot", "Review Bot")).firstMatch
            XCTAssertTrue(app.reveal(merged), "沒有收成一張的訊息卡")
            XCTAssertTrue(merged.label.contains("2 messages"), merged.label)
            merged.tapWhenReady()
            XCTAssertTrue(app.element("agentMail.copy").waitUntilExists(timeout: 5), "全文沒有拷貝鈕")
            XCTAssertTrue(app.staticTexts["No duplicate entries are left."].exists, "沒有全文")
            app.element("sheet.close").tap()
            XCTAssertTrue(app.element("agentMail.copy").waitUntilGone(timeout: 5), "全文沒有收起")
            let sent = app.buttons.matching(identifier: "conversation.agentMail")
                .matching(NSPredicate(format: "label BEGINSWITH %@", "To Review Bot")).firstMatch
            XCTAssertTrue(sent.exists, "沒有寄出的卡")
            // 只有一封時寄件者在標題之外,內文區也要有:最大字級的標題會被截掉。
            sent.tapWhenReady()
            XCTAssertTrue(app.staticTexts["agentMail.sender"].waitUntilExists(timeout: 5), "全文內容區沒有寄件者")
            app.element("sheet.close").tap()
            XCTAssertTrue(app.element("agentMail.copy").waitUntilGone(timeout: 5), "全文沒有收起")
        }
        step("其他來源的對話:可以讀、送訊息與停止、看用量,沒有附件與終端機(#1602、#1605、#1712)") {
            let reply = app.element("conversation.agent")
            XCTAssertTrue(reply.waitUntilExists(timeout: 10), "沒有讀到對話")
            XCTAssertFalse(app.element("composer.attach").exists, "不該有附件")
            XCTAssertFalse(app.element("terminal.open").exists, "不該有終端機")
            // 用量環與面板和 herdr 的聊天一樣:context 與這段對話帳號的方案用量(#1712)。
            app.buttons["conversation.usage"].firstMatch.tapWhenReady()
            XCTAssertTrue(app.element("usage.sheet.context").waitUntilExists(timeout: 10), "沒有 context 用量")
            XCTAssertTrue(app.reveal(app.element("usage.sheet.fiveHour")), "沒有方案用量")
            app.element("panel.close").tapWhenReady()
            XCTAssertTrue(app.element("usage.sheet.fiveHour").waitUntilGone(timeout: 5), "用量面板沒有收起")
            let text = app.element("composer.text")
            XCTAssertTrue(text.waitUntilExists(timeout: 5), "沒有輸入框")
            let suggestion = app.element("conversation.suggestion")
            XCTAssertTrue(suggestion.waitUntilExists(timeout: 5), "沒有建議提示詞")
            suggestion.tap()
            XCTAssertEqual(text.value as? String, "Add the harvest months too.")
            app.element("composer.send").tap()
            app.dismissKeyboard()
            let stop = app.element("composer.stop")
            XCTAssertTrue(stop.waitUntilExists(timeout: 15), "送出後應該在工作、有停止鈕")
            stop.tap()
            XCTAssertTrue(stop.waitUntilGone(timeout: 15), "停止後停止鈕應該收起")
            // 回答核准與提問(#1606):只有主機給的選項,沒有固定的「允許一次」「拒絕」;提問不能取消。
            text.tap()
            text.typeEnglish("ask approval")
            app.element("composer.send").tap()
            app.dismissKeyboard()
            let allow = app.element("approval.option.0")
            XCTAssertTrue(app.reveal(allow), "沒有核准卡")
            XCTAssertFalse(app.element("approval.allowOnce").exists || app.element("approval.deny").exists, "不該有固定的按鈕")
            allow.tap()
            let basil = app.element("question.option.0")
            XCTAssertTrue(app.reveal(basil), "沒有接著的提問")
            XCTAssertFalse(app.element("question.cancel").exists || app.element("question.discuss").exists, "這種提問只能回答")
            basil.tap()
            XCTAssertTrue(app.element("composer.text").waitUntilExists(timeout: 10), "答完沒有回到輸入列")
            app.goBackOnePage()
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")), "沒有回到列表")
        }
        step("只有終端機的來源 Agent:直接開終端機,照手機寬度排;電腦收回控制就照電腦寬度畫,接管拿回來(#1607、#1712)") {
            app.element("spaces.tab.demo/orca:demo-2").tapWhenReady()
            let screen = app.element("terminal.screen")
            XCTAssertTrue(screen.waitUntilExists(timeout: 10), "沒有直接打開終端機")
            XCTAssertTrue(screen.wait(timeout: 10) { ($0.value as? String)?.contains("plan-beds") == true }, "畫面沒畫出來")
            XCTAssertFalse(app.element("chat.open").exists, "讀不了對話,不該能切到聊天")
            let panner = app.scrollViews["terminal.panner"]
            // 剛開啟時格數可能還在量,會短暫照主機的格數排:等它收起,不在那一瞬間斷言。
            XCTAssertTrue(panner.waitUntilGone(timeout: 10), "照手機寬度排時不該要左右捲")
            // Demo 以 Tab 鍵模擬電腦收回控制。
            app.element("terminal.key.tab").tapWhenReady()
            let takeOver = app.element("terminal.takeOver")
            XCTAssertTrue(takeOver.waitUntilExists(timeout: 10), "電腦改了尺寸沒有提供接管")
            XCTAssertTrue(screen.wait(timeout: 10) { ($0.value as? String)?.contains("HARVEST") == true }, "寬畫面右側的欄位沒畫出來")
            XCTAssertTrue(panner.exists, "寬畫面沒有可捲動的容器")
            let left = screen.frame.minX
            panner.swipeLeft()
            XCTAssertTrue(UITestWait.until(timeout: 5) { screen.frame.minX < left }, "畫面沒有往左捲")
            takeOver.tap()
            XCTAssertTrue(UITestWait.until(timeout: 10) { !panner.exists && !takeOver.exists }, "接管後沒有回到手機寬度")
            app.goBackOnePage()
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")), "沒有回到列表")
        }
        step("群組聊天:輸入框寫明群組,打字後說明整個群組都看得到,送得出去(#1698)") {
            // 群組成員在 Bot 分頁,第二行寫種類(#1739)。
            XCTAssertFalse(app.element("spaces.tab.demo/orca:demo-3").exists, "群組成員不該在聊天分頁")
            app.openTab(.bots)
            let row = app.element("spaces.tab.demo/orca:demo-3")
            XCTAssertTrue(app.reveal(row), "沒有群組成員那一列")
            XCTAssertTrue(row.label.contains("Bot Group"), "沒寫是 Bot 群組:\(row.label)")
            row.tapWhenReady()
            let text = app.element("composer.text")
            XCTAssertTrue(text.waitUntilExists(timeout: 10), "沒有輸入框")
            XCTAssertTrue(text.label.contains("Garden Crew"), "VoiceOver 沒念到群組:\(text.label)")
            XCTAssertFalse(app.element("composer.attach").exists, "群組聊天不該有附件")
            XCTAssertFalse(app.element("composer.groupHint").exists, "還沒打字時由輸入框的提示說明")
            // 判斷不出這段對話用哪個帳號:說明,不顯示 0%(#1712)。
            app.buttons["conversation.usage"].firstMatch.tapWhenReady()
            XCTAssertTrue(app.reveal(app.element("usage.sheet.unknownAccount")), "沒有判斷不出帳號的說明")
            XCTAssertFalse(app.element("usage.sheet.fiveHour").exists, "判斷不出帳號不該顯示方案用量")
            app.element("panel.close").tapWhenReady()
            XCTAssertTrue(app.element("usage.sheet.unknownAccount").waitUntilGone(timeout: 5), "用量面板沒有收起")
            text.tap()
            text.typeEnglish("Friday is mine.")
            XCTAssertTrue(app.element("composer.groupHint").waitUntilExists(timeout: 5), "打字後沒有群組說明")
            app.element("composer.send").tap()
            app.dismissKeyboard()
            let reply = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'the group didn’t actually get this'")).firstMatch
            XCTAssertTrue(reply.waitUntilExists(timeout: 10), "送出後沒有回覆")
            app.goBackOnePage()
            XCTAssertTrue(app.reveal(row), "返回沒有回到 Bot 列表")
        }
        step("建立 Bot → 開聊天 → 返回 Bot 列表(#1738)") {
            app.buttons["toolbar.newChat"].firstMatch.tapWhenReady()
            app.element("newItem.bot").tapWhenReady()
            let name = app.textFields["newItem.name"]
            XCTAssertTrue(name.waitUntilExists(timeout: 10), "沒有名字欄")
            name.tap()
            name.typeEnglish("Gardener")
            // 表單沒有聊天輸入列,捲動就收起鍵盤。
            app.swipeUp()
            XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "鍵盤沒有收起")
            let submit = app.buttons["newItem.submit"]
            XCTAssertTrue(app.reveal(submit), "沒有送出鈕")
            submit.tapWhenReady()
            XCTAssertTrue(app.element("composer.text").waitUntilExists(timeout: 15), "新增 Bot 後沒有打開對話")
            app.goBackOnePage()
            let created = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "spaces.tab.demo/", "Gardener")).firstMatch
            XCTAssertTrue(app.reveal(created), "返回後 Bot 列表沒有新的 Bot")
            app.openTab(.chats)
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")), "沒有回到列表")
        }
        step("每個 tab 都有結束 Demo 的膠囊;主機 tab 沒有「移除範例主機」") {
            for tab in [AppTab.chats, .bots, .files, .traffic, .settings] {
                app.openTab(tab)
                XCTAssertTrue(app.demoExitCapsule.waitUntilExists(timeout: 10), "\(tab.rawValue) 沒有結束 Demo 的膠囊")
            }
            // 最後一列要能捲到膠囊上方並點到(#995):Daily 只檢查 #987 撞到的設定 tab(預設字級);四個 tab 在 AX5 由 DemoModeUITests 檢查。
            app.assertLastRowClearsDemoCapsule(.settings)
            XCTAssertFalse(app.buttons["hosts.demo.remove"].exists, "不該再有「移除範例主機」")
        }
        step("退出先確認,取消不退出;確認後沒有主機,回導覽頁") {
            app.openTab(.chats)
            app.demoExitCapsule.tapWhenReady()
            XCTAssertTrue(app.alerts.firstMatch.waitUntilExists(timeout: 5), "結束 Demo 沒有先確認")
            app.alerts.buttons.matching(NSPredicate(format: "label == 'Keep Looking'")).firstMatch.tap()
            XCTAssertTrue(app.demoExitCapsule.exists, "取消後不該退出")
            app.endDemoMode()
            XCTAssertTrue(app.descendants(matching: .any)["sheet.welcome"].waitUntilExists(timeout: 10), "沒有主機時退出沒有回導覽頁")
            XCTAssertTrue(app.demoExitCapsule.waitUntilGone(timeout: 5), "退出後膠囊還在")
            app.buttons["sheet.close"].firstMatch.tapWhenReady()
        }
        step("空狀態與新增主機引導沒有 Demo 入口") {
            app.openTab(.chats)
            XCTAssertTrue(app.descendants(matching: .any)["agentList.noHosts"].waitUntilExists(timeout: 10), "退出後沒有回到空狀態")
            XCTAssertFalse(app.buttons["agentList.tryDemo"].exists, "空狀態不該有 Demo 入口")
            app.buttons["agentList.addHost"].tap()
            XCTAssertTrue(app.buttons["guide.option.macOS"].waitUntilExists(timeout: 5), "沒有開出新增主機引導")
            XCTAssertFalse(app.buttons["guide.tryDemo"].exists, "新增主機引導不該有 Demo 入口")
            app.navigationBars.buttons.element(boundBy: 0).tap()  // 左上系統返回鈕離開引導,沒有另外的 Cancel(#622)
            XCTAssertTrue(app.buttons["hosts.add"].waitUntilExists(timeout: 5), "沒有回到主機清單")
            XCTAssertTrue(app.element("hosts.noHost").exists, "沒有已存主機時主機 tab 不該自動出現範例主機")
        }
        step("帳號與設定的 Demo 模式開關:開啟要確認,Demo 中保持開啟,關閉要確認") {
            app.openSettingsPage("demoMode")
            let toggle = app.switches["settings.demoMode"]
            XCTAssertTrue(toggle.waitUntilExists(timeout: 5), "Demo 模式頁沒有開關")
            toggle.expectValue("0")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()  // 點開關本體(列的右側)
            app.alerts.buttons["settings.demoMode.start"].firstMatch.tapWhenReady()
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")), "開啟後沒有範例對話")
            app.openSettingsPage("demoMode")
            let on = app.switches["settings.demoMode"]
            XCTAssertTrue(on.waitUntilExists(timeout: 5))
            on.expectValue("1")
            on.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            app.alerts.buttons["settings.demoMode.end"].firstMatch.tapWhenReady()
            XCTAssertTrue(app.descendants(matching: .any)["sheet.welcome"].waitUntilExists(timeout: 10), "從帳號頁關閉後沒有回導覽頁")
        }
    }
}


extension XCUIElement {
    /// 在搜尋欄打字後等欄位真的收到完整內容(`expecting`)才繼續:避免篩選斷言在輸入還沒落地前就查(偶發的「不符合的列仍在」)。
    @MainActor
    func typeEnglishAndConfirm(_ text: String, expecting expected: String, file: StaticString = #filePath, line: UInt = #line) {
        typeEnglish(text)
        XCTAssertTrue(UITestWait.until(timeout: 5) { (self.value as? String) == expected },
                      "搜尋欄內容不是「\(expected)」:\(String(describing: value))", file: file, line: line)
    }
}

extension XCUIApplication {
    /// 搜尋啟用時導覽列換成搜尋欄與取消:取消後才看得到頂列(已經收起就不動)。
    @MainActor
    func cancelSearchIfActive() {
        guard !chatListReady.isHittable else { return }
        let cancel = navigationBars.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close', 'Dismiss'}")).firstMatch
        // 搜尋啟用中才會走到這裡,取消鈕一定要在(或頂列已經回來)。
        XCTAssertTrue(UITestWait.until(timeout: 5) { cancel.existsWithoutIdle || chatListReady.isHittable }, "搜尋啟用中卻沒有取消鈕")
        if cancel.exists { cancel.tap() }
        _ = chatListReady.waitUntilExists(timeout: 5)
    }
}
