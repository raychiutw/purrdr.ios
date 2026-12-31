import XCTest

/// 主機沒有 herdr 時的協助安裝(#1580,Demo 情境):聊天列表空狀態、主機頁與新增主機引導的「還差一步」。
final class HerdrSetupUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 最大字級走完引導:存好主機後停在「還差一步」,幫我安裝,好了自動到完成頁。
    @MainActor
    func testGuideInstallsHerdrAtLargestText() {
        let app = XCUIApplication.launchUITesting(
            flags: [.uiTestingNoHosts, .demoHerdrMissing], contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        app.openSettingsTab()
        let add = app.buttons["hosts.add"].firstMatch
        XCTAssertTrue(app.scrollIntoView(add, timeout: 5) || add.exists)
        add.tap()
        for option in ["guide.option.macOS", "guide.option.ssh", "guide.option.tailscale"] {
            let button = app.buttons[option]
            XCTAssertTrue(button.waitUntilExists(timeout: 5))
            app.scrollIntoView(button, timeout: 5)
            button.tap()
        }
        app.buttons["guide.next"].tapWhenReady()
        let address = app.textFields["guide.field.address"]
        XCTAssertTrue(address.waitUntilExists(timeout: 5))
        address.tap()
        address.typeEnglish("studio-mac")
        let username = app.textFields["guide.field.username"]
        app.scrollIntoView(username, timeout: 5)
        username.tap()
        username.typeEnglish("ray")
        app.buttons["guide.next"].tapWhenReady()
        app.buttons["guide.save"].tapWhenReady(timeout: 15)
        app.continuePastHostServiceCheck()

        // 一個工具都沒裝:兩個地位相同,使用者選 herdr。
        let herdr = app.buttons["toolChoice.herdr"]
        XCTAssertTrue(herdr.waitUntilExists(timeout: 15), "沒有請使用者選工具\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["toolChoice.orca"].exists)
        app.scrollIntoView(herdr, timeout: 5)
        herdr.tap()

        let install = app.buttons["herdrSetup.primary"]
        XCTAssertTrue(install.waitUntilExists(timeout: 15), "沒有停在「還差一步」\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["guide.herdrLater"].exists, "沒有「稍後再裝」")
        app.scrollIntoView(install, timeout: 5)
        install.tap()
        XCTAssertTrue(app.buttons["guide.done"].waitUntilExists(timeout: 30), "herdr 好了沒有自動到完成頁")
    }

    /// 聊天列表空狀態 → herdr 頁:第一次安裝失敗(白話原因、指令、詳細資訊),再試一次成功。
    @MainActor
    func testChatListEmptyStateFailureThenRetry() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .demoHerdrSetupFails])
        let finish = app.buttons["agentList.setUp.herdr"]
        XCTAssertTrue(finish.waitUntilExists(timeout: 15), "聊天列表沒有請使用者選工具\n\(app.debugDescription)")
        finish.tap()
        XCTAssertTrue(app.navigationBars["Set Up herdr"].waitUntilExists(timeout: 10) || app.staticTexts["Set Up herdr"].exists, "herdr 頁沒有標題")

        let primary = app.buttons["herdrSetup.primary"]
        XCTAssertTrue(primary.waitUntilExists(timeout: 10))
        primary.tap()
        XCTAssertTrue(app.element("herdrSetup.failure").waitUntilExists(timeout: 20), "沒有顯示失敗原因")
        XCTAssertTrue(app.buttons["guide.copy"].firstMatch.exists, "失敗時沒有可拷貝的指令")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Could not resolve")).firstMatch.exists, "原始輸出要預設收起")
        let details = app.buttons["Details"].firstMatch
        app.scrollIntoView(details, timeout: 5)
        details.tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Could not resolve")).firstMatch.waitUntilExists(timeout: 5))

        app.scrollIntoView(primary, search: .up)
        primary.tap()
        XCTAssertTrue(app.element("herdrSetup.ready").waitUntilExists(timeout: 30), "再試一次沒有成功")
    }

    /// 繁中最大字級的空狀態不能讓畫面重排停不下來(主執行緒忙著,連元素都查不到)。
    @MainActor
    func testEmptyStateAtLargestTextInChinese() {
        let app = XCUIApplication.launchUITesting(
            flags: [.seedHost, .demoHerdrMissing], arguments: ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"],
            contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.buttons["agentList.setUp.herdr"].waitUntilExists(timeout: 15))
        XCTAssertTrue(app.staticTexts["選一個要在這台主機使用的工具，另一個之後也能加。"].exists, "輔助字級也要有說明")
        app.scrollIntoView(app.buttons["agentList.setUp.herdr"], timeout: 5)
        app.buttons["agentList.setUp.herdr"].tapWhenReady(timeout: 15)
        XCTAssertTrue(app.buttons["herdrSetup.primary"].waitUntilExists(timeout: 10))
    }

    /// 只有 Orca 的主機(#1716):聊天照常、herdr 那一列只寫沒有安裝、看得到 Agent 設定;「＋」列出那個工具能新增的(聊天分頁只有專案、直接進表單;Bot 分頁是 Bot 與群組)。
    @MainActor
    func testOrcaOnlyHostWorksAndOffersItsItems() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .demoHerdrMissing, .demoAgentSources])
        let row = app.element("spaces.tab.5EED0000-0000-4000-8000-000000000001/orca:demo-1")
        XCTAssertTrue(app.reveal(row), "列表上沒有 Orca 那一列\n\(app.debugDescription)")

        app.openTab(.bots)
        app.buttons["toolbar.newChat"].firstMatch.tapWhenReady()
        XCTAssertTrue(app.element("newItem.bot").waitUntilExists(timeout: 10), "「＋」沒有列出能新增的\n\(app.debugDescription)")
        XCTAssertTrue(app.element("newItem.bot_group").exists)
        XCTAssertFalse(app.element("newItem.project").exists, "Bot 分頁不該有專案")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).tap()
        XCTAssertTrue(app.element("newItem.bot").waitUntilGone(timeout: 5), "選單沒有收起")

        app.openNewChat()
        XCTAssertTrue(app.element("newItem.page").waitUntilExists(timeout: 10), "只有一種時沒有直接打開表單")

        app.navigationBars.buttons.firstMatch.tap()
        app.openHostDetail()
        app.openHostAgentsList()
        let herdr = app.element("hosts.ade.herdr")
        XCTAssertTrue(app.scrollIntoView(herdr, search: .up, limit: 12, timeout: 10))
        XCTAssertTrue(herdr.label.contains("Not Installed"), herdr.label)
    }

    /// Orca 裝了還沒連接(#1716):空白列表直接帶到它的連接步驟。
    @MainActor
    func testUnconnectedOrcaLeadsToItsSteps() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .demoHerdrMissing, .demoAgentSourceNotPaired])
        let finish = app.buttons["agentList.finishSetup"]
        XCTAssertTrue(app.staticTexts["Connected · Orca Isn’t Connected Yet"].waitUntilExists(timeout: 15), "標題沒有說 Orca 還沒連接\n\(app.debugDescription)")
        // 還不能新增:「＋」先說明,不給填不完的表單。
        app.buttons["toolbar.newChat"].tapWhenReady()
        XCTAssertTrue(app.element("newChat.blocked").waitUntilExists(timeout: 10), "「＋」沒有先說明")
        app.navigationBars.buttons.firstMatch.tap()
        finish.tap()
        XCTAssertTrue(app.element("ade.page").waitUntilExists(timeout: 10))
        let command = app.staticTexts["purrdr orca connect"].firstMatch
        XCTAssertTrue(app.scrollIntoView(command, search: .down, limit: 20, timeout: 5), "沒有連接指令")
    }
}
