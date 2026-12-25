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

    /// 按鍵列在最大字級下一樣不重疊、不切鍵(#1504)。
    @MainActor
    func testKeyBarKeysDoNotOverlapAtAccessibilitySize() {
        let app = XCUIApplication.launchUITesting(contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        _ = openTerminal(app)
        app.expectKeyBarKeysDoNotOverlap()
        // 不縮字:鍵面隨字級變寬(預設字級約 65pt),放得下最寬的「shift」。
        XCTAssertGreaterThan(app.buttons["terminal.key.esc"].firstMatch.frame.width, 150, "最大字級下鍵面沒有跟著變寬")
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
            // 拖到最前面(畫面不再變)為止。
            app.scrollUntil(maxDrags: 3, drag: { drag(window.width * 0.1, window.width * 0.6, velocity: .fast) }, done: { false })
        }

        // 把某顆鍵捲進畫面(捲過頭就拉回;小幅拖避免慣性衝過頭)。
        let paste = app.buttons["terminal.key.paste"].firstMatch
        func bringIntoView(_ key: XCUIElement) {
            rewind()
            func inView() -> Bool { key.isHittable && key.frame.midX < paste.frame.minX - 24 }
            app.scrollUntil(maxDrags: 12, drag: {
                if key.frame.midX > window.width / 2 {
                    drag(window.width * 0.45, window.width * 0.3, velocity: .default)
                } else {
                    drag(window.width * 0.3, window.width * 0.45, velocity: .default)
                }
            }, done: inView)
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

    /// 隱藏 CLI 自己畫的狀態列(#1378):Demo 的 Claude Code Pane 最底有 11 列(狀態列、agents 窗格),主機判讀回報列數。
    /// 預設隱藏:那 11 列的上緣剛好貼在蓋在底部的狀態摘要與按鍵列上緣(整段在它們底下被蓋住、裁掉);
    /// 在「Aa」選單關掉後那 11 列在摘要上方露出來,再打開又藏起來(開關存在這支裝置)。
    @MainActor
    private func hidesCLIStatusBarByDefaultAndSwitchesOff(_ app: XCUIApplication, screen: XCUIElement, summary: XCUIElement) {
        let hiddenRows = 11  // DemoHost.demoBottomRows.count
        // 畫面最底 11 列的上緣;列高 = 畫面高度 / 列數(Demo 畫面填滿所有列,accessibilityValue 的行數就是列數)。
        func hiddenAreaTop() -> Double {
            let rows = ((screen.value as? String) ?? "").components(separatedBy: "\n").count
            return screen.frame.maxY - Double(hiddenRows) * screen.frame.height / Double(rows)
        }
        // 蓋在底部的容器(狀態摘要加按鍵列)的上緣:摘要上方有 1pt 分隔線。
        func overlayTop() -> Double { summary.frame.minY - 1 }
        XCTAssertEqual(hiddenAreaTop(), overlayTop(), accuracy: 2.5, "預設隱藏:最底 11 列該剛好在狀態摘要與按鍵列底下")

        app.buttons["terminal.fontSize"].firstMatch.tap()
        // 系統選單的項目不帶 identifier,以標題找。
        let toggle = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Hide Claude Code Status Bar")).firstMatch
        XCTAssertTrue(toggle.waitUntilExists(timeout: 5), "「Aa」選單沒有隱藏 CLI 狀態列的開關")
        toggle.tap()
        XCTAssertTrue(
            UITestWait.until(timeout: 5) { hiddenAreaTop() < overlayTop() - 20 },
            "關掉隱藏後最底 11 列沒有露出來:\(hiddenAreaTop()) vs \(overlayTop())")
        app.buttons["terminal.fontSize"].firstMatch.tap()
        XCTAssertTrue(toggle.waitUntilExists(timeout: 5))
        toggle.tap()
        XCTAssertTrue(
            UITestWait.until(timeout: 5) { abs(hiddenAreaTop() - overlayTop()) < 2.5 }, "再打開隱藏後最底 11 列沒有藏回去")
    }

    private let fullScreenChromeIDs = ["composer.attach", "conversation.working", "conversation.suggestion", "stopBar"]

    /// Claude Code 狀態列預設收起(#931、ADR-0037):狀態列由主機判讀,Demo 的 Claude Code 預設就有。
    /// 進入後是收起的摘要 → 點開展開、點「收起」縮回 → 離開再回來又是收起。
    @MainActor
    private func statusBarStartsCollapsedAndExpandsInPlace(_ app: XCUIApplication) {
        let screen = openTerminal(app)
        let summary = app.buttons["terminal.statusBar.summary"].firstMatch
        screen.expectValue(containing: "demo@purrdr ledger %")
        XCTAssertTrue(summary.waitUntilExists(timeout: 10), "主機判讀的狀態列沒有出現摘要")
        XCTAssertEqual(summary.value as? String, "Collapsed, No warnings")
        XCTAssertGreaterThanOrEqual(summary.frame.height.rounded(), 44)
        XCTAssertFalse(app.element("terminal.statusBar.card").exists, "預設要收起")
        hidesCLIStatusBarByDefaultAndSwitchesOff(app, screen: screen, summary: summary)

        summary.tap()
        XCTAssertTrue(app.element("terminal.statusBar.card").waitUntilExists(timeout: 5), "點摘要後沒有展開")
        let collapse = app.buttons["terminal.statusBar.collapse"].firstMatch
        XCTAssertTrue(collapse.exists)
        XCTAssertGreaterThanOrEqual(collapse.frame.height.rounded(), 44)
        // 展開時終端機內容往上推、不被卡片蓋住:終端機畫面文字仍在。
        screen.expectValue(containing: "demo@purrdr ledger %")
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
    /// 頂列沒有標題與副標題,右上只有「聊天」與字級(#1193)。
    @MainActor
    private func fullScreenTerminalHasNoChatChromeAndNoTitle(_ app: XCUIApplication) {
        app.openConversation(paneID: "w3:p1")
        // 前提:聊天裡確實有這些元素,下面的「不存在」才不是恆真。
        for id in ["composer.attach", "conversation.working", "stopBar"] {
            XCTAssertTrue(app.element(id).waitUntilExists(timeout: 10), "前提:聊天裡該有 \(id)")
        }
        app.openConversationTerminal()
        let screen = app.descendants(matching: .any)["terminal.screen"].firstMatch
        XCTAssertTrue(screen.waitUntilExists(timeout: 10), "沒有打開終端機")
        for id in fullScreenChromeIDs {
            XCTAssertTrue(app.element(id).waitUntilGone(timeout: 5), "終端機畫面不該有 \(id)")
        }
        // 沒有標題與副標題(含狀態文字);右上只留「聊天」與字級,沒有關閉鈕。
        let header = app.terminalHeader
        for text in ["Sync notes to Markdown", "Working", "Connected"] {
            XCTAssertFalse(header.contains(text), "終端機頂列不該有標題或副標題 \(text):\(header)")
        }
        XCTAssertTrue(app.buttons["chat.open"].firstMatch.exists, "頂列沒有聊天鈕")
        // 右上也有同一個 Context 用量環(#1500),點了開同一個用量 sheet;只讀 Context,不含方案用量。
        let ring = app.buttons["conversation.usage"].firstMatch
        XCTAssertTrue(ring.waitUntilExists(timeout: 5), "終端機頂列沒有用量環")
        XCTAssertFalse(ring.label.contains("Weekly") || ring.label.contains("5 Hours"), "用量環只該是 Context:\(ring.label)")
        ring.tap()
        XCTAssertTrue(app.element("conversation.panel").waitUntilExists(timeout: 5), "終端機的用量環沒有開出用量 sheet")
        app.buttons["panel.close"].tap()
        XCTAssertTrue(app.element("conversation.panel").waitUntilGone(timeout: 5))
        XCTAssertTrue(app.buttons["terminal.fontSize"].firstMatch.exists, "頂列沒有字級鈕")
        XCTAssertFalse(app.buttons["terminal.close"].firstMatch.exists, "從聊天進來的終端機不該有關閉鈕")
    }

    /// 狀態列收起/展開(#931)與全螢幕終端機(#920)併成一次啟動(同旗標、同入口,精簡規則見 scripts/ui-test.sh 檔頭):
    /// 先在 ledger 的終端機驗狀態列,再回聊天、返回列表,接著開 notes 的聊天驗全螢幕、沒有標題。
    /// 被併條目:`testStatusBarStartsCollapsedAndExpandsInPlace`、`testFullScreenTerminalHasNoChatChromeAndTitleMenuStops`(標題選單隨標題移除,#1193)。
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
        XCTContext.runActivity(named: "全螢幕終端機沒有聊天元件、沒有標題") { _ in
            fullScreenTerminalHasNoChatChromeAndNoTitle(app)
        }
    }

    /// 聊天與終端機是同一頁的兩種模式(#1193):終端機模式按返回回聊天列表;每個聊天各記一個模式,換聊天互不影響;
    /// 切回聊天後再開就是聊天。
    @MainActor
    func testModeIsRememberedPerChatAndBackReturnsToList() {
        let app = XCUIApplication.launchUITesting()
        let ledger = app.element(chatRowID("w1:p1", host: "demo"))
        let weather = app.element(chatRowID("w2:p1", host: "demo"))
        let screen = app.descendants(matching: .any)["terminal.screen"].firstMatch

        _ = openTerminal(app)
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.reveal(ledger), "終端機模式按返回沒有回到聊天列表")

        // 另一個聊天沒有記錄:開聊天。
        app.openConversation(paneID: "w2:p1")
        XCTAssertFalse(screen.exists, "沒有記錄的聊天該開聊天,不是終端機")
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.reveal(weather))

        // 回到 ledger:上次是終端機。
        XCTAssertTrue(app.reveal(ledger))
        ledger.tap()
        XCTAssertTrue(screen.waitUntilExists(timeout: 10), "重開 ledger 沒有顯示上次的終端機模式")

        // 切回聊天後返回再開:是聊天。
        app.tapToolbarItem("chat.open", overflowLabel: "Chat")
        XCTAssertTrue(app.conversationBar.waitUntilExists(timeout: 10))
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.reveal(ledger))
        ledger.tap()
        XCTAssertTrue(app.conversationBar.waitUntilExistsAndSettled(timeout: 15), "切回聊天後重開該顯示聊天")
        XCTAssertFalse(screen.exists)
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
            // 從聊天進來的終端機頂列沒有標題與副標題(#1193)。
            XCTAssertFalse(app.terminalHeader.contains("Tidy up the CSV export"), "不該有標題:\(app.terminalHeader)")
            XCTAssertFalse(app.terminalHeader.contains("Done"), "不該有副標題:\(app.terminalHeader)")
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
            app.scrollUntil(in: screen, maxDrags: 16, drag: { screen.swipeDown() }, done: { (screen.value as? String)?.contains("python export.py") == true })
            screen.expectValue(containing: "python export.py")
            // 回到最新(#922):離開最新才出現,與聊天同一顆鈕(identifier 不同、標籤相同);點了一次回到最新並消失。
            let latest = app.buttons["terminal.jumpToLatest"].firstMatch
            XCTAssertTrue(latest.waitUntilExists(timeout: 5), "往上捲後沒有「回到最新」")
            XCTAssertEqual(latest.label, "Jump to Latest")
            latest.tap()
            screen.expectValue(containing: "Wrote export/ledger-2026-11.csv")
            XCTAssertTrue(UITestWait.until(timeout: 5) { !latest.exists }, "回到最新後按鈕沒有消失")
            // 之後要點終端機升起鍵盤:慣性捲動中的點擊只會停住捲動,所以這裡用拖到底停住再放開的拖曳,沒有慣性。
            // 已知失敗(#1683,app 行為待修):即使沒有慣性,回看歷史後第一下點終端機也不會升起鍵盤、第二下才會;
            // 舊寫法「沒升起就再點一次」把它蓋住了。這裡只點一次,修好 app 之前這一步會紅。
            app.scrollUntil(in: screen, maxDrags: 16, drag: {
                screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(
                    forDuration: 0.05, thenDragTo: screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
            }, done: { (screen.value as? String)?.contains("python export.py") == true })
            screen.expectValue(containing: "python export.py")
            screen.tap()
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

        step("按鍵列相鄰的鍵不重疊(#1504)") {
            app.expectKeyBarKeysDoNotOverlap()
        }

        // 鍵盤輸入由 Purrdr 的輸入元件接管(#136):它是焦點，打字、按鍵列、收起與叫出鍵盤照常。
        step("鍵盤輸入由終端機輸入元件接管") {
            let input = app.descendants(matching: .any)["terminal.input"].firstMatch
            XCTAssertTrue(input.waitUntilExists(timeout: 5), "沒有終端機輸入元件")
            XCTAssertTrue(input.wait(timeout: 5) { $0.hasKeyboardFocus }, "輸入元件要是焦點")

            app.typeEnglish("s")  // 前一段已打了 l
            screen.expectValue(containing: "demo@purrdr ledger % ls")
            app.buttons["terminal.key.esc"].firstMatch.tap()
            screen.expectValue(containing: "ls^[")

            let keyboard = app.buttons["terminal.key.keyboard"].firstMatch
            keyboard.tap()
            XCTAssertEqual(keyboard.label, "Show Keyboard")
            XCTAssertTrue(input.wait(timeout: 5) { !$0.hasKeyboardFocus }, "收起鍵盤後輸入元件不是焦點")
            XCTAssertTrue(app.buttons["terminal.key.esc"].firstMatch.isHittable, "收起鍵盤後按鍵列要常駐(#991)")
            keyboard.tap()
            XCTAssertTrue(input.wait(timeout: 5) { $0.hasKeyboardFocus }, "叫出鍵盤後輸入元件回到焦點")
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
            @MainActor func promptCount() -> Int {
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

extension XCUIApplication {
    /// 按鍵列(#1504):貼上與收起鍵盤不能蓋住左邊捲動區的鍵。依 x 排序後,相鄰兩顆的 frame 不相交,
    /// 且每顆至少 44×44。捲出可視範圍的鍵(frame 在捲動區外)不比對,只比對目前看得到的。
    @MainActor
    func expectKeyBarKeysDoNotOverlap(file: StaticString = #filePath, line: UInt = #line) {
        let ids = ["esc", "tab", "enter", "ctrl", "alt", "shift", "left", "down", "up", "right",
                   "slash", "hyphen", "pipe", "tilde", "home", "end", "paste", "keyboard"]
        let frames = ids.compactMap { id -> (String, CGRect)? in
            let key = buttons["terminal.key.\(id)"].firstMatch
            return key.exists ? (id, key.frame) : nil
        }.sorted { $0.1.minX < $1.1.minX }
        for (id, frame) in frames {
            XCTAssertGreaterThanOrEqual(frame.width.rounded(), 44, "\(id) 鍵太窄 \(frame)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.height.rounded(), 44, "\(id) 鍵太矮 \(frame)", file: file, line: line)
        }
        // 捲出捲動區的鍵(minX 已在貼上鍵右側或與之相接)被裁掉、看不到,不比對;看得到的鍵不能被貼上鍵切到一半。
        let paste = frames.first { $0.0 == "paste" }!.1
        let scrollKeys = frames.filter { $0.0 != "paste" && $0.0 != "keyboard" }
        let shown = scrollKeys.filter { $0.1.minX < paste.minX - 1 }
        for (id, frame) in shown {
            XCTAssertLessThanOrEqual(frame.maxX, paste.minX + 0.5, "\(id) 被貼上鍵蓋住:\(frame) / \(paste)", file: file, line: line)
        }
        for (a, b) in zip(shown, shown.dropFirst()) {
            XCTAssertLessThanOrEqual(a.1.maxX, b.1.minX + 0.5, "\(a.0) 與 \(b.0) 重疊:\(a.1) / \(b.1)", file: file, line: line)
        }
        let keyboard = frames.first { $0.0 == "keyboard" }!.1
        XCTAssertLessThanOrEqual(paste.maxX, keyboard.minX + 0.5, "貼上鍵與收起鍵盤鍵重疊", file: file, line: line)
    }
}
