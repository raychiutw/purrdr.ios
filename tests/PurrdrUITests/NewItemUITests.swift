import XCTest

/// 在其他對話來源新增專案、Bot、Bot 群組(#1712)。示範的對話來源,一次啟動走完。
final class NewItemUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testCreateProjectBotAndGroup() {
        let app = XCUIApplication.launchUITesting(flags: [.demoAgentSources])
        // 聊天分頁:示範主機能開聊天與專案。
        choose("newItem.project", on: .chats, in: app)

        // 加入其他資料夾:當場新增一個再加入。
        app.element("newItem.addFolder").tapWhenReady()
        XCTAssertTrue(app.navigationBars["Add Project"].waitUntilExists(timeout: 10), "資料夾頁的標題不是「Add Project」")
        let folderName = app.textFields["folderPicker.newName"]
        XCTAssertTrue(app.reveal(folderName), "沒有新增資料夾欄")
        folderName.tap()
        folderName.typeEnglish("beds")
        app.element("folderPicker.create").tapWhenReady()
        dismissKeyboard(in: app)
        let add = app.buttons["folderPicker.add"]
        XCTAssertTrue(app.reveal(add), "沒有加入鈕")
        XCTAssertTrue(add.wait(timeout: 10) { $0.label.contains("beds") }, "加入鈕沒寫資料夾名稱:\(add.label)")
        add.tap()
        XCTAssertTrue(app.element("newItem.chosenFolder").waitUntilExists(timeout: 10), "選好的資料夾沒顯示在表單")

        // 開新的 Workspace 要取名字。
        let workspaceName = app.textFields["newItem.workspaceName"]
        XCTAssertTrue(app.reveal(workspaceName), "沒有 Workspace 名稱欄")
        workspaceName.tap()
        workspaceName.typeEnglish("planting")
        dismissKeyboard(in: app)

        // 第一則訊息沒送到:放回輸入框。
        let message = app.element("newItem.message")
        XCTAssertTrue(app.reveal(message), "沒有第一則訊息欄")
        message.tap()
        message.typeEnglish("Please lose this one")
        dismissKeyboard(in: app)
        submit(in: app)
        let composer = app.element("composer.text")
        XCTAssertTrue(composer.waitUntilExists(timeout: 15), "沒有打開新對話")
        XCTAssertTrue(composer.wait(timeout: 10) { ($0.value as? String) == "Please lose this one" }, "訊息沒有放回輸入框")
        app.goBackOnePage()

        // Bot 與 Bot 群組在 Bot 分頁新增(#1739)。
        choose("newItem.bot", on: .bots, in: app)
        let name = app.textFields["newItem.name"]
        XCTAssertTrue(name.waitUntilExists(timeout: 10), "沒有名字欄")
        name.tap()
        name.typeEnglish("Gardener")
        dismissKeyboard(in: app)
        submit(in: app)
        XCTAssertTrue(composer.waitUntilExists(timeout: 15), "新增 Bot 後沒有打開對話")
        app.goBackOnePage()

        choose("newItem.bot_group", on: .bots, in: app)
        XCTAssertTrue(name.waitUntilExists(timeout: 10), "沒有名稱欄")
        name.tap()
        name.typeEnglish("Crew")
        dismissKeyboard(in: app)
        let member = app.element("newItem.member.docs")
        XCTAssertTrue(app.reveal(member), "沒有可以選的 Bot")
        member.tap()
        submit(in: app)
        XCTAssertTrue(composer.waitUntilExists(timeout: 15), "新增群組後沒有打開對話")
    }

    /// 表單第一格是主機(#1741):「Studio Mac」有對話來源、「Studio」(HTTPS 直連)沒有、「Build Box」一律連不上。
    @MainActor
    func testHostFieldListsOnlyHostsWithTheTool() {
        let app = XCUIApplication.launchUITesting(flags: [.demoAgentSources, .seedHost, .seedPairedHTTPSHost, .seedUnreachableHost])
        let mac = app.element("newItem.host.5EED0000-0000-4000-8000-000000000001")
        let studio = app.element("newItem.host.5EED0000-0000-4000-8000-000000000006")
        let unreachable = app.element("newItem.host.5EED0000-0000-4000-8000-000000000002")

        // 目前主機切到 Studio Mac:表單預設選它。等它回報對話來源,「＋」才有得選。
        app.buttons["toolbar.currentHost"].tapWhenReady()
        app.buttons["Studio Mac"].firstMatch.tapWhenReady()
        let sourceRow = app.element("spaces.tab.5EED0000-0000-4000-8000-000000000001/orca:demo-1")
        XCTAssertTrue(app.reveal(sourceRow), "列表上沒有對話來源那一列")

        // 沒有對話來源的主機不列;連不上的列出但不能選。
        choose("newItem.bot", on: .bots, in: app)
        XCTAssertTrue(mac.wait(timeout: 10) { $0.isSelected }, "Bot 沒有選好唯一能用的主機")
        XCTAssertTrue(unreachable.wait(timeout: 15) { !$0.isEnabled }, "連不上的主機要列出但不能選")
        XCTAssertFalse(studio.exists, "沒有對應工具的主機不該列出")
        app.goBackOnePage()

        // 聊天:兩台都能選;換主機保留第一則訊息。
        app.openNewChat()
        app.element("newItem.chat").tapWhenReady()
        XCTAssertTrue(studio.wait(timeout: 10) { $0.isEnabled }, "另一台主機不能選")
        XCTAssertTrue(mac.wait(timeout: 5) { $0.isSelected }, "沒有預設選目前主機")
        XCTAssertFalse(app.buttons["newChat.host"].exists, "右上不該再有主機切換")
        let firstMessage = app.element("newChat.message")
        XCTAssertTrue(app.reveal(firstMessage), "沒有第一則訊息欄")
        firstMessage.tap()
        firstMessage.typeEnglish("Carry me over")
        dismissKeyboard(in: app)
        XCTAssertTrue(app.scrollIntoView(studio, search: .up), "捲不回主機那一格")
        studio.tap()
        XCTAssertTrue(studio.wait(timeout: 10) { $0.isSelected }, "沒有換到另一台主機")
        XCTAssertTrue(app.reveal(firstMessage), "換主機後沒有第一則訊息欄")
        XCTAssertTrue(firstMessage.wait(timeout: 5) { ($0.value as? String) == "Carry me over" }, "換主機後訊息不見了")
    }

    @MainActor
    private func choose(_ identifier: String, on tab: AppTab, in app: XCUIApplication) {
        app.openTab(tab)
        app.buttons["toolbar.newChat"].firstMatch.tapWhenReady()
        app.element(identifier).tapWhenReady()
        XCTAssertTrue(app.element("newItem.page").waitUntilExists(timeout: 10), "沒有「\(identifier)」的表單")
    }

    /// 表單與資料夾頁捲動就收起鍵盤(這裡沒有聊天輸入列,不能用點空白處的 `dismissKeyboard`)。
    @MainActor
    private func dismissKeyboard(in app: XCUIApplication) {
        app.swipeUp()
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "鍵盤沒有收起")
    }

    @MainActor
    private func submit(in app: XCUIApplication) {
        let button = app.buttons["newItem.submit"]
        XCTAssertTrue(app.reveal(button), "沒有送出鈕")
        button.tapWhenReady()
    }
}
