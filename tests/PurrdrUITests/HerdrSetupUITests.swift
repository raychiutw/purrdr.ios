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
        let finish = app.buttons["agentList.finishSetup"]
        XCTAssertTrue(finish.waitUntilExists(timeout: 15), "聊天列表沒有「完成設定」\n\(app.debugDescription)")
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
        XCTAssertTrue(app.buttons["agentList.finishSetup"].waitUntilExists(timeout: 15))
        XCTAssertTrue(app.staticTexts["打開主機完成設定。"].exists, "輔助字級也要有說明")
        app.buttons["agentList.finishSetup"].tapWhenReady(timeout: 15)
        XCTAssertTrue(app.buttons["herdrSetup.primary"].waitUntilExists(timeout: 10))
    }
}
