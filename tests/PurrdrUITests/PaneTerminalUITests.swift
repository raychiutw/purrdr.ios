import XCTest

/// Pane 終端機:Demo 主機的 Pane(回顯 shell,控制字元以 `^C`、`^[` 顯示)。
final class PaneTerminalUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 從 Agent 對話標題列的終端機鈕，打開該 Agent 自己的 Pane(#37 故事 43)。
    @MainActor
    private func openTerminal(_ app: XCUIApplication) -> XCUIElement {
        app.openConversation(paneID: "w1:p1")
        app.openConversationTerminal()
        let screen = app.descendants(matching: .any)["terminal.screen"].firstMatch
        XCTAssertTrue(screen.waitUntilExists(timeout: 10), "沒有打開終端機")
        return screen
    }

    /// 按鍵列左右滑(#1119):不論從哪一顆鍵開始、快滑或按著慢拖,按鍵列都要跟著手指捲動,不能卡在半途。
    /// 量法:「end」鍵的 minX 位移(按鍵列是 HStack,畫面外的鍵仍有真實座標)。起手點用視窗座標,不依賴會捲出畫面的鍵。
    @MainActor
    func testKeyBarScrollsFromAnyKeyAndNeverSticks() {
        let app = XCUIApplication.launchUITesting()
        _ = openTerminal(app)
        let end = app.buttons["terminal.key.end"].firstMatch
        XCTAssertTrue(end.exists, "沒有 end 鍵")
        let window = app.windows.firstMatch.frame
        let barY = app.buttons["terminal.key.paste"].firstMatch.frame.midY

        func point(_ x: CGFloat) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: barY))
        }
        func drag(_ fromX: CGFloat, _ toX: CGFloat, hold: TimeInterval = 0, velocity: XCUIGestureVelocity) {
            point(fromX).press(forDuration: hold, thenDragTo: point(toX), withVelocity: velocity, thenHoldForDuration: 0)
        }
        func rewind() {
            for _ in 0..<3 { drag(window.width * 0.1, window.width * 0.6, velocity: .fast) }
        }

        // 把某顆鍵捲進畫面(捲過頭就拉回;小幅拖避免慣性衝過頭)。
        let paste = app.buttons["terminal.key.paste"].firstMatch
        func bringIntoView(_ key: XCUIElement) {
            rewind()
            var guardCount = 0
            while !(key.isHittable && key.frame.midX < paste.frame.minX - 24) && guardCount < 12 {
                if key.frame.midX > window.width / 2 {
                    drag(window.width * 0.45, window.width * 0.3, velocity: .default)
                } else {
                    drag(window.width * 0.3, window.width * 0.45, velocity: .default)
                }
                guardCount += 1
            }
            XCTAssertTrue(key.isHittable && key.frame.midX < paste.frame.minX - 24, "\(key.identifier) 鍵捲不進畫面")
        }

        // 每一顆會捲動的鍵(含長按連發的方向鍵)都當起手點,以它的實際座標慢拖(慢到足以先過長按門檻)。
        for id in ["esc", "tab", "enter", "ctrl", "alt", "shift", "left", "down", "up", "right", "slash"] {
            let key = app.buttons["terminal.key.\(id)"].firstMatch
            bringIntoView(key)
            let x = key.frame.midX
            let before = end.frame.minX
            let distance = min(120, x - 5)
            drag(x, x - distance, velocity: .slow)
            let moved = before - end.frame.minX
            XCTAssertGreaterThan(moved, distance / 2, "從 \(id)(x=\(x))起手慢拖 \(distance)pt,按鍵列只捲了 \(moved)pt(卡住)")
        }

        // 方向鍵上按著 0.6 秒(進入連發)再拖,放手後按鍵列仍要能捲。
        let left = app.buttons["terminal.key.left"].firstMatch
        bringIntoView(left)
        let leftX = left.frame.midX
        drag(leftX, leftX - 60, hold: 0.6, velocity: .slow)
        let before = end.frame.minX
        drag(window.width * 0.45, window.width * 0.2, velocity: .default)
        XCTAssertLessThan(end.frame.minX, before - 40, "長按方向鍵再拖之後,按鍵列沒有捲動(卡住)")
    }

    private let fullScreenChromeIDs = ["composer.attach", "conversation.working", "conversation.suggestion", "stopBar"]

    /// 標題選單的按鈕:有選單時標題是導覽列上的按鈕,label 就是標題文字。
    @MainActor
    private func titleMenu(_ app: XCUIApplication, title: String) -> XCUIElement {
        app.navigationBars.buttons[title].firstMatch
    }

    /// Claude Code 狀態列預設收起(#931):Demo shell 輸入 `statusbar` 畫出輸入框與狀態列。
    /// 進入時沒有摘要(認不出)→ 畫出後是收起的摘要 → 點開展開、點「收起」縮回 → 離開再回來又是收起。
    @MainActor
    private func statusBarStartsCollapsedAndExpandsInPlace(_ app: XCUIApplication) {
        let screen = openTerminal(app)
        let summary = app.buttons["terminal.statusBar.summary"].firstMatch
        XCTAssertFalse(summary.exists, "認不出狀態列時不該有摘要")
        screen.expectValue(containing: "demo@purrdr ledger %")
        screen.tap()
        XCTAssertTrue(app.waitForKeyboard(timeout: 5), "點終端機後沒有升起鍵盤")
        app.typeEnglish("statusbar\n")
        XCTAssertTrue(summary.waitUntilExists(timeout: 10), "狀態列出現後沒有摘要")
        XCTAssertEqual(summary.value as? String, "Collapsed, No warnings")
        XCTAssertGreaterThanOrEqual(summary.frame.height.rounded(), 44)
        XCTAssertFalse(app.element("terminal.statusBar.card").exists, "預設要收起")

        summary.tap()
        XCTAssertTrue(app.element("terminal.statusBar.card").waitUntilExists(timeout: 5), "點摘要後沒有展開")
        let collapse = app.buttons["terminal.statusBar.collapse"].firstMatch
        XCTAssertTrue(collapse.exists)
        XCTAssertGreaterThanOrEqual(collapse.frame.height.rounded(), 44)
        // 展開時終端機內容往上推、不被卡片蓋住:輸入框那行(❯)仍在畫面文字裡,且卡片在鍵盤列上方。
        screen.expectValue(containing: "❯")
        collapse.tap()
        XCTAssertTrue(UITestWait.until(timeout: 5) { !app.element("terminal.statusBar.card").exists }, "點「收起」後沒有縮回")

        // 離開再回來:從收起開始(先展開再離開,驗證不記住)。
        summary.tap()
        XCTAssertTrue(app.element("terminal.statusBar.card").waitUntilExists(timeout: 5))
        app.tapToolbarItem("chat.open", overflowLabel: "Chat")
        XCTAssertTrue(app.conversationBar.waitUntilExists(timeout: 10))
        app.openConversationTerminal()
        XCTAssertTrue(app.descendants(matching: .any)["terminal.screen"].firstMatch.waitUntilExists(timeout: 10))
        XCTAssertFalse(app.element("terminal.statusBar.card").exists, "回來時狀態列要是收起的")
    }

    /// 終端機全螢幕(#920):用「工作中」的聊天(notes,聊天裡一定有工作中膠囊與停止列)才測得出終端機畫面沒有這些;
    /// 停止從標題選單走,停下後副標題變成完成。
    @MainActor
    private func fullScreenTerminalHasNoChatChromeAndTitleMenuStops(_ app: XCUIApplication) {
        app.openConversation(paneID: "w3:p1")
        // 前提:聊天裡確實有這些元素,下面的「不存在」才不是恆真。
        for id in ["composer.attach", "conversation.working", "stopBar"] {
            XCTAssertTrue(app.element(id).waitUntilExists(timeout: 10), "前提:聊天裡該有 \(id)")
        }
        app.openConversationTerminal()
        let screen = app.descendants(matching: .any)["terminal.screen"].firstMatch
        XCTAssertTrue(screen.waitUntilExists(timeout: 10), "沒有打開終端機")
        XCTAssertTrue(app.waitForTerminalHeader(containing: "Working", timeout: 10), "副標題不是工作中:\(app.terminalHeader)")
        for id in fullScreenChromeIDs {
            XCTAssertFalse(app.element(id).exists, "終端機畫面不該有 \(id)")
        }

        let menu = titleMenu(app, title: "Sync notes to Markdown")
        XCTAssertTrue(menu.waitUntilExists(timeout: 5), "標題不是選單按鈕:\(app.terminalHeader)")
        menu.tap()
        // 系統選單的項目不帶 identifier,以標題找。
        let stop = app.buttons["Stop"].firstMatch
        XCTAssertTrue(stop.waitUntilExists(timeout: 5), "標題選單沒有「停止」")
        stop.tap()
        XCTAssertTrue(app.waitForTerminalHeader(containing: "Done", timeout: 15), "停止後副標題沒變成完成:\(app.terminalHeader)")
    }

    /// 狀態列收起/展開(#931)與全螢幕終端機(#920)併成一次啟動(同旗標、同入口,AGENTS.md 精簡規則):
    /// 先在 ledger 的終端機驗狀態列,再回聊天、返回列表,接著開 notes 的聊天驗全螢幕與標題選單停止。
    /// 被併條目:`testStatusBarStartsCollapsedAndExpandsInPlace`、`testFullScreenTerminalHasNoChatChromeAndTitleMenuStops`。
    @MainActor
    func testStatusBarThenFullScreenTerminal() {
        let app = XCUIApplication.launchUITesting()
        XCTContext.runActivity(named: "狀態列預設收起、就地展開") { _ in
            statusBarStartsCollapsedAndExpandsInPlace(app)
        }
        XCTContext.runActivity(named: "回到聊天、返回列表") { _ in
            // 狀態列測試最後停在 ledger 的終端機:先回對話,再返回列表,下一段才能從列表開 notes。
            app.tapToolbarItem("chat.open", overflowLabel: "Chat")
            XCTAssertTrue(app.conversationBar.waitUntilExists(timeout: 10), "回到對話失敗")
            app.buttons["BackButton"].firstMatch.tap()
        }
        XCTContext.runActivity(named: "全螢幕終端機沒有聊天元件、標題選單停止") { _ in
            fullScreenTerminalHasNoChatChromeAndTitleMenuStops(app)
        }
    }

    /// 標題選單的建議(#920):ledger 完成且有建議;點了把文字填進聊天輸入框並切回聊天。
    @MainActor
    func testTitleMenuUsesSuggestionAndReturnsToChat() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1")
        // 註記與建議卡不同時出現:先略過註記。
        XCTAssertTrue(app.element("youShouldKnow.note").waitUntilExists(timeout: 15), "ledger 沒有註記")
        app.buttons["youShouldKnow.dismiss"].tap()
        let allow = app.alerts.firstMatch.buttons["Allow"].firstMatch
        XCTAssertTrue(allow.waitUntilExists(timeout: 5), "略過註記沒有詢問同意")
        allow.tap()
        XCTAssertTrue(app.element("conversation.suggestion").waitUntilExists(timeout: 15), "前提:聊天裡該有建議卡")

        app.openConversationTerminal()
        XCTAssertTrue(app.descendants(matching: .any)["terminal.screen"].firstMatch.waitUntilExists(timeout: 10), "沒有打開終端機")
        XCTAssertTrue(app.waitForTerminalHeader(containing: "Done", timeout: 10), app.terminalHeader)
        XCTAssertFalse(app.element("conversation.suggestion").exists, "終端機畫面不該有建議卡")

        let menu = titleMenu(app, title: "Tidy up the CSV export")
        XCTAssertTrue(menu.waitUntilExists(timeout: 5), "標題不是選單按鈕:\(app.terminalHeader)")
        menu.tap()
        let use = app.buttons["Add a test for CSV export with commas in the memo"].firstMatch
        XCTAssertTrue(use.waitUntilExists(timeout: 5), "標題選單沒有建議")
        use.tap()
        let text = app.element("composer.text")
        XCTAssertTrue(text.waitUntilExists(timeout: 10), "使用建議後沒有切回聊天")
        XCTAssertEqual(text.value as? String, "Add a test for CSV export with commas in the memo", "建議沒有填進輸入框")
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    /// 同一次啟動串起終端機的基本行為:連線與狀態、往回捲、鍵盤接管、按鍵列、Ctrl 鎖定(#374 瘦身;原本各自啟動)。
    /// 順序刻意排好:先捲動(還沒打字)，再打字，之後的步驟接著前面輸入的內容往下斷言。
    @MainActor
    func testTerminalBehaviorsThenReturningFromBackgroundReappliesControl() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingOversizedClipboard])
        let screen = openTerminal(app)

        step("連線後標題列下方顯示狀態") {
            screen.expectValue(containing: "demo@purrdr ledger %")
            // 連上後副標題是 Agent 狀態(#920);ledger 是完成。
            XCTAssertTrue(app.waitForTerminalHeader(containing: "Done", timeout: 10), "狀態不對:\(app.terminalHeader)")
            XCTAssertTrue(app.terminalHeader.contains("Tidy up the CSV export"), "標題不對:\(app.terminalHeader)")
        }

        // 進來多半只是要看(#918):連上後不自動取得焦點、不升起鍵盤,點終端機才升起。
        step("進入終端機鍵盤未升起") {
            let input = app.descendants(matching: .any)["terminal.input"].firstMatch
            XCTAssertTrue(input.waitUntilExists(timeout: 5), "沒有終端機輸入元件")
            XCTAssertEqual(input.value(forKey: "hasKeyboardFocus") as? Bool, false, "進入時輸入元件不該是焦點")
            XCTAssertFalse(app.keyboards.firstMatch.exists, "進入時不該升起鍵盤")
            XCTAssertEqual(app.buttons["terminal.key.keyboard"].firstMatch.label, "Show Keyboard")
            // 按鍵列常駐(#991):鍵盤收起也看得到整排,最右邊是鍵盤鈕。
            let esc = app.buttons["terminal.key.esc"].firstMatch
            XCTAssertTrue(esc.isHittable, "鍵盤收起時按鍵列要在")
            let paste = app.buttons["terminal.key.paste"].firstMatch
            XCTAssertTrue(paste.isHittable, "鍵盤收起時貼上鍵要在")
            let keyboardButton = app.buttons["terminal.key.keyboard"].firstMatch
            XCTAssertGreaterThanOrEqual(keyboardButton.frame.width.rounded(), 44)
            XCTAssertGreaterThanOrEqual(keyboardButton.frame.height.rounded(), 44)
            XCTAssertGreaterThan(keyboardButton.frame.minX, paste.frame.minX, "鍵盤鈕要在列尾最右邊")
            // 頂列字級按鈕(#991):iPhone 上從聊天進來的 Pane,系統把整組頂列按鈕收進 More(改版前就這樣,
            // 實證見 PR);收進去後項目標題是「Aa」(文字 label 的內容)。寬版面沒溢出時直接是按鈕,標籤是 Text Size。
            // 工具列上顯示「Aa」由登入 Shell 的 UI 測試以文字辨識守住(那裡沒有溢出)。
            let overflow = app.buttons["OverflowBarButtonItem"].firstMatch
            if overflow.exists {
                overflow.tap()
                XCTAssertTrue(app.buttons["Aa"].firstMatch.waitUntilExists(timeout: 5), "More 選單裡沒有 Aa")
                app.buttons["Aa"].firstMatch.tap()
                XCTAssertTrue(app.buttons["Larger Text"].firstMatch.waitUntilExists(timeout: 5), "字級選單沒有放大")
                app.buttons["Larger Text"].firstMatch.tap()
            } else {
                XCTAssertEqual(app.buttons["terminal.fontSize"].firstMatch.label, "Text Size")
            }
        }

        // Demo 的 Pane 依 terminal.scroll 捲主機端 scrollback;打字後回到最新(#88 故事 17、19)。
        step("手指往下滑回看先前的輸出，點終端機升起鍵盤、打字後回到最新") {
            screen.expectValue(containing: "Wrote export/ledger-2026-11.csv")
            XCTAssertFalse((screen.value as? String)?.contains("python export.py") == true, "一開始就看得到最上面，測不出捲動")
            for _ in 0..<8 where (screen.value as? String)?.contains("python export.py") != true {
                screen.swipeDown()
            }
            screen.expectValue(containing: "python export.py")
            // 回到最新(#922):離開最新才出現,與聊天同一顆鈕(identifier 不同、標籤相同);點了一次回到最新並消失。
            let latest = app.buttons["terminal.jumpToLatest"].firstMatch
            XCTAssertTrue(latest.waitUntilExists(timeout: 5), "往上捲後沒有「回到最新」")
            XCTAssertEqual(latest.label, "Jump to Latest")
            latest.tap()
            screen.expectValue(containing: "Wrote export/ledger-2026-11.csv")
            XCTAssertTrue(UITestWait.until(timeout: 5) { !latest.exists }, "回到最新後按鈕沒有消失")
            for _ in 0..<8 where (screen.value as? String)?.contains("python export.py") != true {
                screen.swipeDown()
            }
            screen.expectValue(containing: "python export.py")
            // 慣性捲動中點一下只停止(不升起鍵盤):剛滑完可能還在滑,那時再點一次。
            screen.tap()
            if !app.waitForKeyboard(timeout: 3) { screen.tap() }
            XCTAssertTrue(app.waitForKeyboard(timeout: 5), "點終端機後沒有升起鍵盤")
            XCTAssertEqual(app.buttons["terminal.key.keyboard"].firstMatch.label, "Hide Keyboard")
            app.typeEnglish("l")
            screen.expectValue(containing: "demo@purrdr ledger % l")
        }

        step("按鍵列每顆都有標籤且至少 44pt") {
            let expected = [
                "esc": "Escape", "tab": "Tab", "enter": "Return", "ctrl": "Control", "alt": "Alt", "shift": "Shift",
                "left": "Left Arrow", "down": "Down Arrow", "up": "Up Arrow", "right": "Right Arrow",
                "slash": "Slash", "hyphen": "Hyphen", "pipe": "Vertical Bar", "tilde": "Tilde",
                "home": "Home", "end": "End",
            ]
            for (id, label) in expected {
                let key = app.buttons["terminal.key.\(id)"].firstMatch
                XCTAssertTrue(key.exists, "沒有 \(id) 鍵")
                XCTAssertEqual(key.label, label)
                // 捲動容器裡的座標會有 1e-13 等級的浮點誤差。
                XCTAssertGreaterThanOrEqual(key.frame.width.rounded(), 44, "\(id) 鍵太窄")
                XCTAssertGreaterThanOrEqual(key.frame.height.rounded(), 44, "\(id) 鍵太矮")
            }
            // 貼上與收起鍵盤是列尾兩顆獨立的鈕。
            XCTAssertEqual(app.buttons["terminal.key.paste"].firstMatch.label, "Paste")
            XCTAssertEqual(app.buttons["terminal.key.keyboard"].firstMatch.label, "Hide Keyboard")
            for id in ["paste", "keyboard"] {
                let key = app.buttons["terminal.key.\(id)"].firstMatch
                XCTAssertTrue(key.exists, "沒有 \(id) 鈕")
                XCTAssertGreaterThanOrEqual(key.frame.width.rounded(), 44, "\(id) 鈕太窄")
                XCTAssertGreaterThanOrEqual(key.frame.height.rounded(), 44, "\(id) 鈕太矮")
            }
            // 最窄的寬度下 Esc、Tab、Enter、Ctrl 不用捲就看得到(Enter 與 Shift 加入後,Alt 起要捲)。
            for id in ["esc", "tab", "enter", "ctrl"] {
                XCTAssertTrue(app.buttons["terminal.key.\(id)"].firstMatch.isHittable, "\(id) 要不捲就點得到")
            }
        }

        // 鍵盤輸入由 Purrdr 的輸入元件接管(#136):它是焦點，打字、按鍵列、收起與叫出鍵盤照常。
        step("鍵盤輸入由終端機輸入元件接管") {
            let input = app.descendants(matching: .any)["terminal.input"].firstMatch
            XCTAssertTrue(input.waitUntilExists(timeout: 5), "沒有終端機輸入元件")
            XCTAssertEqual(input.value(forKey: "hasKeyboardFocus") as? Bool, true, "輸入元件要是焦點")

            app.typeEnglish("s")  // 前一段已打了 l
            screen.expectValue(containing: "demo@purrdr ledger % ls")
            app.buttons["terminal.key.esc"].firstMatch.tap()
            screen.expectValue(containing: "ls^[")

            let keyboard = app.buttons["terminal.key.keyboard"].firstMatch
            keyboard.tap()
            XCTAssertEqual(keyboard.label, "Show Keyboard")
            XCTAssertEqual(input.value(forKey: "hasKeyboardFocus") as? Bool, false, "收起鍵盤後輸入元件不是焦點")
            XCTAssertTrue(app.buttons["terminal.key.esc"].firstMatch.isHittable, "收起鍵盤後按鍵列要常駐(#991)")
            keyboard.tap()
            XCTAssertEqual(input.value(forKey: "hasKeyboardFocus") as? Bool, true, "叫出鍵盤後輸入元件回到焦點")
            XCTAssertTrue(app.buttons["terminal.key.esc"].firstMatch.isHittable, "叫出鍵盤後按鍵列仍在(#991)")
            app.typeEnglish("x")
            screen.expectValue(containing: "ls^[x")
        }

        step("Ctrl 鎖定不只靠顏色，送出 ^C 後放開") {
            let ctrl = app.buttons["terminal.key.ctrl"].firstMatch
            ctrl.tap()
            // VoiceOver 讀得到「Locked」並帶 selected 特性(畫面上另有「•」,由按鍵本身的文字呈現)。
            XCTAssertEqual(ctrl.value as? String, "Locked")
            XCTAssertTrue(ctrl.isSelected, "Ctrl 鎖定要有 selected 特性")

            app.typeEnglish("c")
            screen.expectValue(containing: "^C")
            XCTAssertEqual(ctrl.value as? String, "Off", "送出後 Ctrl 要放開")
        }

        // 按鍵列的 Enter(#1119):貼上或收起軟體鍵盤後也能送出;送出 Return 後 shell 多一行提示。
        step("按鍵列 Enter 送出 Return") {
            func promptCount() -> Int {
                ((screen.value as? String) ?? "").components(separatedBy: "demo@purrdr ledger %").count - 1
            }
            let before = promptCount()
            let enter = app.buttons["terminal.key.enter"].firstMatch
            XCTAssertTrue(enter.isHittable, "Enter 鍵要點得到")
            enter.tap()
            XCTAssertTrue(UITestWait.until(timeout: 10) { promptCount() > before }, "按 Enter 後 shell 沒有新的提示行")
        }

        // 貼上失敗的說明顯示在終端機上方、不彈 alert(#625、#626):`-uiTestingOversizedClipboard` 讓剪貼簿一開始就超過貼上上限
        // (旗標只放剪貼簿內容,前面的按鍵列步驟只讀貼上鍵的 label、不按)。
        step("超量貼上顯示頁內說明、不彈 alert") {
            app.buttons["terminal.key.paste"].firstMatch.tap()
            let notice = app.descendants(matching: .any)["terminal.notice"].firstMatch
            XCTAssertTrue(notice.waitUntilExists(timeout: 10), "貼上失敗沒有顯示頁內說明")
            XCTAssertFalse(app.alerts.firstMatch.exists, "貼上失敗不該彈 alert")
            app.buttons["Dismiss"].firstMatch.tap()
            XCTAssertTrue(notice.waitUntilGone(timeout: 5), "說明沒有關掉")
        }

        // 長按「選取文字」(#896、#1072):Demo 主機沒宣告 terminal_replay,走主機 pane.read;文字頁內容含畫面文字、結尾沒有空白列。
        step("長按選取文字開出文字頁") {
            screen.press(forDuration: 1.0)
            let select = app.buttons["terminal.selectText"].firstMatch
            XCTAssertTrue(select.waitUntilExists(timeout: 5), "長按沒有出現「Select Text」")
            select.tap()
            let text = app.descendants(matching: .any)["terminal.selectText.text"].firstMatch
            XCTAssertTrue(text.waitUntilExists(timeout: 10), "沒有開出選取文字頁")
            let value = (text.value as? String) ?? ""
            // Demo 主機沒有宣告 terminal_replay,來源是主機的 pane.read(Agent 畫面);本機 buffer 路徑由 TerminalTextSelectionTests 守。
            XCTAssertTrue(value.contains("All set."), "文字頁沒有畫面內容:\(value)")
            app.buttons["terminal.selectText.done"].firstMatch.tap()
            XCTAssertTrue(text.waitUntilGone(timeout: 5), "文字頁沒有關掉")
        }

        // 只在畫面顯示時持有 Pane 的尺寸(#357):進背景(鎖定也是)放開控制,回到前景自動以手機的格數重新接上,不必按「重新連線」。
        step("進背景再回前景自動接回") {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "沒有進背景")
            app.activate()

            XCTAssertTrue(app.waitForTerminalHeader(containing: "Done", timeout: 10), "回到前景沒有自動接回:\(app.terminalHeader)")
            XCTAssertFalse(app.buttons["terminal.reconnect"].exists, "自己放開的，回來不該要使用者按「重新連線」")
            screen.expectValue(containing: "demo@purrdr ledger %")
        }

        // 聊天與終端機互切(#919):終端機頂列的聊天鈕回到對話,對話頂列的終端機鈕再進來。
        step("聊天鈕回到對話,終端機鈕再進終端機") {
            // 標題成為選單後頂列變擠,聊天鈕可能收進「More」溢出選單。
            app.tapToolbarItem("chat.open", overflowLabel: "Chat")
            XCTAssertTrue(app.descendants(matching: .any)["composer.text"].firstMatch.waitUntilExists(timeout: 10), "按聊天鈕沒有回到對話")
            XCTAssertTrue(screen.waitUntilGone(timeout: 10), "回到對話後終端機畫面還在")
            app.openConversationTerminal()
            XCTAssertTrue(screen.waitUntilExists(timeout: 10), "按終端機鈕沒有再進終端機")
        }
    }
}
