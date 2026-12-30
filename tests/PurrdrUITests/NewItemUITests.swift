import XCTest

/// 在其他對話來源新增專案、Bot、Bot 群組(#1712)。示範的對話來源,一次啟動走完。
final class NewItemUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testCreateProjectBotAndGroup() {
        let app = XCUIApplication.launchUITesting(flags: [.demoAgentSources])
        choose("Project", in: app)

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

        choose("Bot", in: app)
        let name = app.textFields["newItem.name"]
        XCTAssertTrue(name.waitUntilExists(timeout: 10), "沒有名字欄")
        name.tap()
        name.typeEnglish("Gardener")
        dismissKeyboard(in: app)
        submit(in: app)
        XCTAssertTrue(composer.waitUntilExists(timeout: 15), "新增 Bot 後沒有打開對話")
        app.goBackOnePage()

        choose("Bot Group", in: app)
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

    @MainActor
    private func choose(_ title: String, in app: XCUIApplication) {
        app.openNewChat()
        app.buttons[title].firstMatch.tapWhenReady()
        XCTAssertTrue(app.element("newItem.page").waitUntilExists(timeout: 10), "沒有「\(title)」的表單")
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
