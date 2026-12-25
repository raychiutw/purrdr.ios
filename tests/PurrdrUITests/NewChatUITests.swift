import XCTest

/// 新增對話(#272,原型 purrdr-screens 定案版:主機、Agent、資料夾、第一則訊息),走 Demo 主機：新增聊天是 push(#621),
/// 資料夾瀏覽每往下一層也是 push,Demo 拒絕開始並說明。
final class NewChatUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func openNewChat() -> XCUIApplication {
        let app = XCUIApplication.launchUITesting()
        app.openNewChat()
        let sheet = app.element("newChat.page")
        XCTAssertTrue(sheet.waitUntilExists(timeout: 10), "沒有開出新增對話")
        return app
    }

    /// 瀏覽 Demo 家目錄 → ledger → 空的 reports(說明沒有子資料夾，不是錯誤)→ 點路徑、點「上一層」 → 再進去 → ✓ 使用這個資料夾:
    /// 一次就回到新增聊天頁(不逐層彈回),資料夾顯示在「選擇其他資料夾…」那一列;再選既有 Workspace 開始 → 新增 Tab。
    /// 最後再開一次新增聊天選 Shell(#845):不顯示第一則訊息,在既有 Workspace 開始後直接進新 pane 的 Pane 終端機。
    @MainActor
    func testChooseFolderOnHostReturnsInOneStepThenStartInExistingWorkspaceAddsATab() {
        let app = openNewChat()
        let start = app.buttons["newChat.start"]
        app.scrollIntoView(start, search: .down)
        XCTAssertFalse(start.isEnabled, "還沒選 Workspace 時不能開始")
        let disabledStartWidth = start.frame.width
        let chooseFolder = app.buttons["newChat.chooseFolder"]
        XCTAssertTrue(app.scrollIntoView(chooseFolder, search: .both, limit: 8, timeout: 5), "沒有「選擇其他資料夾…」")
        XCTAssertFalse(app.textFields["newChat.folder"].exists, "主機服務夠新時主畫面不放資料夾欄")
        chooseFolder.tap()
        let ledger = app.buttons["folderPicker.row.ledger"]
        XCTAssertTrue(ledger.waitUntilExists(timeout: 10), "資料夾瀏覽沒有列出家目錄的 ledger")
        XCTAssertTrue(app.buttons["folderPicker.row.notes"].exists)
        XCTAssertFalse(app.buttons["newChat.back"].exists, "資料夾瀏覽左上是系統返回,不是表單的確認返回")

        ledger.tap()
        let reports = app.buttons["folderPicker.row.reports"]
        XCTAssertTrue(reports.waitUntilExists(timeout: 5))
        reports.tap()
        XCTAssertTrue(app.descendants(matching: .any)["folderPicker.empty"].firstMatch.waitUntilExists(timeout: 5), "空資料夾沒有說明")
        XCTAssertFalse(app.descendants(matching: .any)["folderPicker.error"].firstMatch.exists, "空資料夾不是錯誤")

        // 點路徑的上一段回到 ledger;再進 reports,按「上一層」也回到 ledger(還在同一頁,不是離開瀏覽)。
        app.buttons["folderPicker.crumb.1"].tap()
        XCTAssertTrue(app.buttons["folderPicker.row.reports"].waitUntilExists(timeout: 5), "點麵包屑沒有回到 ledger")
        app.buttons["folderPicker.row.reports"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["folderPicker.empty"].firstMatch.waitUntilExists(timeout: 5))
        let up = app.buttons["folderPicker.up"]
        XCTAssertTrue(up.isHittable, "沒有「上一層」")
        XCTAssertEqual(up.label, "Up One Level")
        XCTAssertGreaterThanOrEqual(up.frame.height, 44, "「上一層」可點範圍不足 44pt")
        up.tap()
        XCTAssertTrue(app.buttons["folderPicker.row.reports"].waitUntilExists(timeout: 5), "「上一層」沒有回到 ledger")
        XCTAssertTrue(app.navigationBars["ledger"].exists, "標題不是目前的資料夾")
        XCTAssertFalse(app.textFields["folderPicker.path"].exists, "選資料夾只靠瀏覽點選,瀏覽頁不放輸入路徑欄")
        app.buttons["folderPicker.row.reports"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["folderPicker.empty"].firstMatch.waitUntilExists(timeout: 5), "點 reports 沒有進到空資料夾")
        app.buttons["folderPicker.use"].tap()

        // 一次回到新增聊天頁:資料夾瀏覽整個不在了(不是退到上一層資料夾)。
        XCTAssertTrue(app.element("newChat.page").waitUntilExists(timeout: 10), "沒有直接回到新增聊天頁")
        XCTAssertFalse(app.buttons["folderPicker.use"].exists, "✓ 之後資料夾瀏覽還在")
        XCTAssertFalse(app.buttons["folderPicker.row.ledger"].exists && app.buttons["folderPicker.row.reports"].exists, "✓ 之後還停在資料夾瀏覽的某一層")
        XCTAssertTrue(app.scrollIntoView(chooseFolder, search: .both, limit: 8, timeout: 5))
        let chosen = app.staticTexts["newChat.chosenFolder"]
        XCTAssertTrue(chosen.waitUntilExists(timeout: 5), "選過的資料夾沒有顯示在那一列")
        XCTAssertEqual(chosen.label, "/Users/demo/ledger/reports")
        // 第一則訊息還沒打就能開始;按鈕大小和不能按的時候一樣。
        app.scrollIntoView(start, search: .down)
        XCTAssertTrue(start.isEnabled, "選好資料夾就該能開始,不必先打訊息")
        XCTAssertEqual(start.frame.width, disabledStartWidth, accuracy: 1, "開始按鈕能不能按大小不同")
        let message = app.textViews["newChat.message"].exists ? app.textViews["newChat.message"] : app.textFields["newChat.message"]
        app.scrollIntoView(message, search: .down)
        // 剛好捲進畫面的欄位會貼著底部,被 tab bar 上方的「Demo Mode · End Demo」膠囊蓋住:點下去點到膠囊、跳出結束 Demo 的確認,
        // 欄位永遠聚焦不了。再往上推到畫面上半部才點。
        app.scrollUntil(maxDrags: 4, drag: { app.swipeUp(velocity: .slow) },
                        done: { message.frame.maxY <= app.windows.firstMatch.frame.height * 0.6 })
        // 捲動還在減速時點下去只會停住捲動、不會聚焦:等位置穩定再點,取得焦點才輸入。
        message.waitUntilFrameStops()
        XCTAssertTrue(app.focusTextField(message), "第一則訊息欄沒有取得焦點")
        message.typeEnglish("Fix the CSV quoting")
        // 回到表單後列表停在上方,「開始」在下面(lazy,不在 accessibility tree):先捲到看得到。
        app.scrollIntoView(start, search: .down)
        XCTAssertTrue(start.waitUntilExists(timeout: 5), "表單沒有「開始」")
        XCTAssertTrue(start.isEnabled)

        // 選主機上開著的 Workspace ledger:沿用它的資料夾,Workspace 名稱欄消失;訊息已填,開始 → 在 ledger 新增 Tab 並啟動 agent。
        let sheet = app.element("newChat.page")
        let ledgerWorkspace = app.buttons["newChat.placement.w1"]
        XCTAssertTrue(app.scrollIntoView(ledgerWorkspace, search: .up, timeout: 10), "沒有列出開著的 Workspace ledger")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "捲動清單後鍵盤還蓋著下半頁")
        ledgerWorkspace.tap()
        XCTAssertTrue(app.descendants(matching: .any)["newChat.placement.footer"].firstMatch.waitUntilExists(timeout: 5), "選了既有 Workspace 沒有說明")
        // 選了既有 Workspace 只剩 Tab 名稱可填,收合列的標題就是「Tab Name」。
        let names = app.buttons["Tab Name"].firstMatch
        XCTAssertTrue(app.scrollIntoView(names, search: .down, timeout: 5), "沒有「Tab Name」")
        let tabName = app.textFields["newChat.tabName"]
        names.tap()
        // 列表是 lazy:展開後欄位在畫面外時不在 accessibility tree,往下捲到看得到。
        XCTAssertTrue(app.scrollIntoView(tabName, search: .both, limit: 8, timeout: 10), "展開「Tab Name」沒有出現 Tab 名稱欄")
        XCTAssertFalse(app.textFields["newChat.workspaceName"].exists, "既有 Workspace 沒有 Workspace 名稱欄")
        XCTAssertTrue(tabName.waitUntilExists(timeout: 5), "既有 Workspace 沒有 Tab 名稱欄")
        app.scrollIntoView(start, search: .down)
        XCTAssertTrue(start.isEnabled)
        // 剛捲進畫面的按鈕會被「Demo Mode · End Demo」膠囊蓋住:往上推到膠囊上方才點。
        let demoExit = app.buttons["demo.exit"]
        app.scrollUntil(maxDrags: 4, drag: { app.swipeUp(velocity: .slow) },
                        done: { !demoExit.exists || start.frame.maxY <= demoExit.frame.minY })
        start.waitUntilFrameStops()
        start.tap()

        XCTAssertTrue(sheet.waitUntilGone(timeout: 15), "開始後新增聊天沒有收掉")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.reveal(app.descendants(matching: .any)[chatRowID("w1:p2")].firstMatch), "新 Tab 的 Agent 沒有出現在列表")

        startShellInLedger(app)
    }

    /// 再開一次新增聊天,選 Shell,在既有 Workspace ledger 開始。
    @MainActor
    private func startShellInLedger(_ app: XCUIApplication) {
        let sheet = app.element("newChat.page")
        app.openNewChat()
        XCTAssertTrue(sheet.waitUntilExists(timeout: 10), "沒有開出新增對話")
        let shell = app.buttons["Shell"]
        XCTAssertTrue(app.scrollIntoView(shell, search: .both, limit: 8, timeout: 5), "Agent 選項最後沒有 Shell")
        shell.tap()
        XCTAssertFalse(app.textViews["newChat.message"].exists || app.textFields["newChat.message"].exists, "選 Shell 不該有第一則訊息")

        let ledgerWorkspace = app.buttons["newChat.placement.w1"]
        XCTAssertTrue(app.scrollIntoView(ledgerWorkspace, search: .up, timeout: 10), "沒有列出既有的 Workspace ledger")
        ledgerWorkspace.tap()
        let start = app.buttons["newChat.start"]
        app.scrollIntoView(start, search: .down)
        XCTAssertTrue(start.isEnabled, "選 Shell 與既有 Workspace 後應該能開始")
        start.tap()

        XCTAssertTrue(sheet.waitUntilGone(timeout: 15), "開始後新增聊天沒有收掉")
        XCTAssertTrue(app.descendants(matching: .any)["terminal.screen"].firstMatch.waitUntilExists(timeout: 10), "沒有進到新 pane 的終端機")
    }

    /// 最大輔助字級(spec #1555 User Story 25):字級真的變大(模式列變高),兩條路的主要操作仍看得到、點得到、不被截斷。
    @MainActor
    func testTwoPathsStayUsableAtAccessibilityTextSize() {
        let app = XCUIApplication.launchUITesting(contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        app.openNewChat()
        XCTAssertTrue(app.element("newChat.page").waitUntilExists(timeout: 10), "沒有開出新增對話")
        let oldSession = app.buttons["Old Session"].firstMatch
        XCTAssertTrue(oldSession.waitUntilExists(timeout: 10), "沒有「舊的 session」選項")
        // 先確認字級真的生效:預設字級的勾選列約 44pt,最大輔助字級文字會放大、列明顯變高。
        XCTAssertGreaterThan(oldSession.frame.height, 60, "字級沒有變大,後面的斷言會恆真")

        oldSession.tap()
        XCTAssertTrue(app.element("newChat.sessions").waitUntilExists(timeout: 10), "舊的 session 沒有列出整台主機的清單")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'newChat.session.'")).firstMatch.waitUntilExists(timeout: 5), "清單沒有 session 列")

        app.buttons["New Chat"].firstMatch.tap()
        let chooseFolder = app.buttons["newChat.chooseFolder"]
        XCTAssertTrue(app.scrollIntoView(chooseFolder, search: .both, limit: 12, timeout: 10), "最大字級下沒有「選擇其他資料夾…」")
        chooseFolder.tap()
        XCTAssertTrue(app.buttons["folderPicker.row.ledger"].waitUntilExists(timeout: 10), "最大字級下資料夾瀏覽沒有列出資料夾")
        XCTAssertTrue(app.buttons["folderPicker.use"].isHittable, "最大字級下 ✓ 點不到")
    }
}
