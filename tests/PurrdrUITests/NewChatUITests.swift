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
        // 資料夾欄在列表下方(lazy,不在 accessibility tree),先往上捲才看得到。
        let sheet = app.element("newChat.page")
        XCTAssertTrue(sheet.waitUntilExists(timeout: 10), "沒有開出新增對話")
        // 第一個欄位多了「放在哪裡」(#537):資料夾欄更靠下,往上拉到看得到為止。
        for _ in 0..<4 where !app.textFields["newChat.folder"].exists { sheet.swipeUp() }
        XCTAssertTrue(app.textFields["newChat.folder"].waitUntilExists(timeout: 5), "新增對話沒有資料夾欄")
        return app
    }

    /// 瀏覽 Demo 家目錄 → ledger → 空的 reports(說明沒有子資料夾，不是錯誤)→ 上一層 → 再進去 → 使用這個資料夾 → 回到表單並填好。
    @MainActor
    func testChooseFolderOnHostFillsFormThenStartInExistingWorkspaceAddsATab() {
        let app = openNewChat()
        let start = app.buttons["newChat.start"]
        app.scrollIntoView(start, search: .down)
        XCTAssertFalse(start.isEnabled, "資料夾空白時不能開始")
        // 0.56.0 起 Agent 多了幾種、表單多了權限模式一組列:先選資料夾(資料夾欄在畫面上、沒有鍵盤),回到表單再打第一則訊息,
        // 免得鍵盤蓋住資料夾區。
        let chooseFolder = app.buttons["newChat.chooseFolder"]
        XCTAssertTrue(app.scrollIntoView(chooseFolder, search: .both, limit: 8, timeout: 5), "捲不到「在主機上選資料夾」")
        chooseFolder.tap()
        let ledger = app.buttons["folderPicker.row.ledger"]
        XCTAssertTrue(ledger.waitUntilExists(timeout: 10), "資料夾瀏覽沒有列出家目錄的 ledger")
        XCTAssertTrue(app.buttons["folderPicker.row.notes"].exists)
        // 資料夾瀏覽是 push:表單被推走,左上是系統返回。
        XCTAssertFalse(app.textFields["newChat.folder"].exists, "資料夾瀏覽應該 push 在表單上")
        XCTAssertFalse(app.buttons["newChat.back"].exists, "資料夾瀏覽左上是系統返回,不是表單的確認返回")

        ledger.tap()
        let reports = app.buttons["folderPicker.row.reports"]
        XCTAssertTrue(reports.waitUntilExists(timeout: 5))
        reports.tap()
        XCTAssertTrue(app.descendants(matching: .any)["folderPicker.empty"].firstMatch.waitUntilExists(timeout: 5), "空資料夾沒有說明")
        XCTAssertFalse(app.descendants(matching: .any)["folderPicker.error"].firstMatch.exists, "空資料夾不是錯誤")

        // 比照檔案頁：點麵包屑的上一段回到 ledger(沒有「上一層」按鈕)。
        XCTAssertFalse(app.buttons["folderPicker.up"].exists)
        app.buttons["folderPicker.crumb.1"].tap()
        XCTAssertTrue(app.buttons["folderPicker.row.reports"].waitUntilExists(timeout: 5), "點麵包屑沒有回到 ledger")
        // 系統返回也回到上一層(ledger → 家目錄 → ledger)。
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["folderPicker.row.ledger"].waitUntilExists(timeout: 5), "左上返回沒有回到家目錄")
        ledger.tap()
        XCTAssertTrue(app.buttons["folderPicker.row.reports"].waitUntilExists(timeout: 5))
        app.buttons["folderPicker.row.reports"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["folderPicker.empty"].firstMatch.waitUntilExists(timeout: 5))
        app.buttons["folderPicker.use"].tap()

        let folder = app.textFields["newChat.folder"]
        XCTAssertTrue(app.element("newChat.page").waitUntilExists(timeout: 10), "沒有回到表單")
        for _ in 0..<4 where !folder.exists { app.swipeUp() }
        XCTAssertTrue(folder.waitUntilExists(timeout: 5), "表單沒有資料夾欄")
        XCTAssertEqual(folder.value as? String, "/Users/demo/ledger/reports")
        let message = app.textViews["newChat.message"].exists ? app.textViews["newChat.message"] : app.textFields["newChat.message"]
        app.scrollIntoView(message, search: .down)
        // 剛好捲進畫面的欄位會貼著底部,被 tab bar 上方的「Demo Mode · End Demo」膠囊蓋住:點下去點到膠囊、跳出結束 Demo 的確認,
        // 欄位永遠聚焦不了。再往上推到畫面上半部才點。
        for _ in 0..<4 where message.frame.maxY > app.windows.firstMatch.frame.height * 0.6 {
            app.swipeUp(velocity: .slow)
        }
        // 捲動還在減速時點下去只會停住捲動、不會聚焦:等位置穩定,點到真的取得焦點才輸入。
        message.waitUntilFrameStops()
        XCTAssertTrue(app.focusTextField(message), "第一則訊息欄沒有取得焦點")
        message.typeEnglish("Fix the CSV quoting")
        // 回到表單後列表停在上方,「開始」在下面(lazy,不在 accessibility tree):先捲到看得到。
        app.scrollIntoView(start, search: .down)
        XCTAssertTrue(start.waitUntilExists(timeout: 5), "表單沒有「開始」")
        XCTAssertTrue(start.isEnabled)

        // 既有 Workspace(#537):第一個欄位選 ledger 後資料夾欄消失(沿用它的資料夾)、Workspace 名稱欄消失;
        // 訊息已填,開始 → Demo 在 ledger 新增 Tab 並啟動 agent,sheet 關閉,新 Tab 的 Agent 出現在列表。
        let sheet = app.element("newChat.page")
        // 選項是勾選列(#313 同做法),以標籤找:Workspace 名稱加資料夾。
        let ledgerWorkspace = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'ledger'")).firstMatch
        XCTAssertTrue(app.scrollIntoView(ledgerWorkspace, search: .up, timeout: 10), "沒有列出既有的 Workspace ledger")
        XCTAssertTrue(app.buttons["New Workspace"].exists, "沒有「新的 Workspace」")
        ledgerWorkspace.tap()

        XCTAssertTrue(app.descendants(matching: .any)["newChat.placement.footer"].firstMatch.waitUntilExists(timeout: 5), "選了既有 Workspace 沒有說明")
        XCTAssertTrue(UITestWait.until(timeout: 5) { !app.textFields["newChat.folder"].exists }, "選了既有 Workspace 不需要資料夾")
        XCTAssertFalse(app.textFields["newChat.workspaceName"].exists, "既有 Workspace 沒有 Workspace 名稱欄")
        let tabName = app.textFields["newChat.tabName"]
        app.scrollIntoView(tabName, search: .down)
        XCTAssertTrue(tabName.waitUntilExists(timeout: 5), "既有 Workspace 沒有 Tab 名稱欄")
        app.scrollIntoView(start, search: .down)
        XCTAssertTrue(start.isEnabled)
        start.tap()

        XCTAssertTrue(sheet.waitUntilGone(timeout: 15), "開始後新增聊天沒有收掉")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.reveal(app.descendants(matching: .any)[chatRowID("w1:p2")].firstMatch), "新 Tab 的 Agent 沒有出現在列表")
    }

    /// 選 Shell(#845):不顯示第一則訊息,在既有 Workspace 開始後直接進新 pane 的 Pane 終端機。
    @MainActor
    func testStartShellInExistingWorkspaceOpensPaneTerminal() {
        let app = openNewChat()
        let sheet = app.element("newChat.page")
        let shell = app.buttons["Shell"]
        XCTAssertTrue(app.scrollIntoView(shell, search: .both, limit: 8, timeout: 5), "Agent 選項最後沒有 Shell")
        shell.tap()
        XCTAssertFalse(app.textViews["newChat.message"].exists || app.textFields["newChat.message"].exists, "選 Shell 不該有第一則訊息")

        let ledgerWorkspace = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'ledger'")).firstMatch
        XCTAssertTrue(app.scrollIntoView(ledgerWorkspace, search: .up, timeout: 10), "沒有列出既有的 Workspace ledger")
        ledgerWorkspace.tap()
        let start = app.buttons["newChat.start"]
        app.scrollIntoView(start, search: .down)
        XCTAssertTrue(start.isEnabled, "選 Shell 與既有 Workspace 後應該能開始")
        start.tap()

        XCTAssertTrue(sheet.waitUntilGone(timeout: 15), "開始後新增聊天沒有收掉")
        XCTAssertTrue(app.descendants(matching: .any)["terminal.screen"].firstMatch.waitUntilExists(timeout: 10), "沒有進到新 pane 的終端機")
    }
}
