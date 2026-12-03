import XCTest

/// Agent 整合的安裝與提醒(#828):`-demoAgentIntegration` 讓 weather-app(w2:p1)的 Claude Code 整合沒裝,
/// 聊天讀不到對話。動線 C(聊天卡片)與動線 B(新增聊天先問)各一條;每台主機同意一次,「之後再說」被記住。
/// 這個情境會改 weather-app 的聊天(沒有 session),不能併進 `DailySmokeUITests`(它在 weather-app 上走 subagent 卡與權限回答),
/// 所以是完整組的獨立類別。
final class AgentIntegrationUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 聊天沒有整合:顯示卡片(不是「正在準備」)→ 「Set Up」先列出會改的檔案、同意前不寫主機 → 「Not Now」被記住、卡片仍在 →
    /// 再按安裝、同意 → 裝好後提示重開 Agent(Agent 還在跑,不是「無法辨識這個聊天」)。
    @MainActor
    func testChatCardOffersSetupThenAsksToRestart() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w2:p1", flags: [.demoAgentIntegration], viaLink: true)
        let install = app.buttons["conversation.integration.install"]
        XCTAssertTrue(install.waitUntilExists(timeout: 30), "聊天沒有顯示「需要安裝整合」的卡片")
        XCTAssertFalse(app.staticTexts["Getting Ready"].exists, "卡片要取代「正在準備」的空等")
        XCTAssertFalse(app.staticTexts["Can’t Identify This Chat"].exists)

        install.tap()
        let files = app.element("agentIntegration.consent.files")
        XCTAssertTrue(files.waitUntilExists(timeout: 10), "同意畫面沒有列出會改的檔案")
        XCTAssertTrue(app.staticTexts["~/.claude/settings.json"].exists, "同意畫面沒有列出實際會改的檔案")
        // 「之後再說」:不寫主機、被記住;卡片仍在,可以再開同意畫面。
        let later = app.buttons["agentIntegration.consent.later"]
        app.scrollIntoView(later, search: .down)
        later.tap()
        XCTAssertTrue(app.buttons["agentIntegration.consent.agree"].waitUntilGone(timeout: 10))
        XCTAssertTrue(install.exists, "按了「之後再說」卡片仍要在")
        XCTAssertFalse(app.element("conversation.integration.restart").exists, "沒同意就不能寫主機")

        install.tap()
        let agree = app.buttons["agentIntegration.consent.agree"]
        XCTAssertTrue(agree.waitUntilExists(timeout: 10))
        agree.tap()
        XCTAssertTrue(
            app.element("conversation.integration.restart").waitUntilExists(timeout: 30),
            "裝好但 Agent 還在跑,要提示重開這個 Agent")
        XCTAssertFalse(app.staticTexts["Can’t Identify This Chat"].exists)
    }

    /// 動線 B:在 weather-app 新增聊天、按開始:整合沒裝先問(不啟動 Agent),同意並裝好後才接著開始(Demo 主機會在這時拒絕並說明)。
    @MainActor
    func testNewChatAsksBeforeStartingThenStartsAfterSetup() {
        let app = XCUIApplication.launchUITesting(flags: [.demoAgentIntegration])
        app.openNewChat()
        let sheet = app.element("newChat.page")
        XCTAssertTrue(sheet.waitUntilExists(timeout: 10), "沒有開出新增對話")
        let weather = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'weather-app'")).firstMatch
        XCTAssertTrue(weather.waitUntilExists(timeout: 10), "沒有 weather-app")
        weather.tap()
        let message = app.textViews["newChat.message"].exists ? app.textViews["newChat.message"] : app.textFields["newChat.message"]
        app.scrollIntoView(message, search: .down)
        message.tap()
        message.typeEnglish("Second tab")
        let start = app.buttons["newChat.start"]
        app.scrollIntoView(start, search: .down)
        start.tap()

        let agree = app.buttons["agentIntegration.consent.agree"]
        XCTAssertTrue(agree.waitUntilExists(timeout: 10), "整合沒裝,開始前要先問")
        XCTAssertTrue(sheet.exists, "同意前不能啟動 Agent、表單仍在")
        agree.tap()
        // Demo 主機不能開新聊天:整合裝好後走到真正啟動才收到這個說明,表示是同意並裝好之後才接著開始(不是被整合擋住)。
        XCTAssertTrue(
            app.descendants(matching: .any)["newChat.error"].firstMatch.waitUntilExists(timeout: 30),
            "同意並裝好後要接著開始(Demo 會拒絕啟動並說明)")
        XCTAssertFalse(app.descendants(matching: .any)["newChat.integration"].firstMatch.exists, "裝好後整合卡片要收起來")
    }
}
