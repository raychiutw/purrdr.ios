import XCTest

/// Demo 模式(#741),XXXL 字級。入口只有首次導覽頁與帳號與設定的開關;Demo 中只有範例主機;
/// 每個 tab 都有結束膠囊(浮動 tab 膠囊上方);結束先確認,有真實主機回聊天列表、沒有回首次導覽頁。
/// 主流程在 `DailySmokeUITests.testWelcomeNoHostsGuideAndDemo`(預設字級),這裡驗大字級與有真實主機的分支。
final class DemoModeUITests: XCTestCase {
    static let xxxl = "UICTContentSizeCategoryXXXL"
    static let ax5 = "UICTContentSizeCategoryAccessibilityXXXL"
    static let seededHost = "5EED0000-0000-4000-8000-000000000001"

    override func setUp() {
        continueAfterFailure = false
    }

    /// 導覽頁(沒有任何設定):「新增主機」是主按鈕、「開啟 Demo 模式」是下面的文字連結;點入後聊天列表只有範例,
    /// 每個 tab 的結束膠囊看得到、點得到(在 tab 膠囊上方);退出確認後沒有主機回導覽頁。
    @MainActor
    func testWelcomeLinkEntersDemoAndExitReturnsToWelcome() {
        // AX5(列最高、最可能被膠囊蓋住,#995):這次啟動同時檢查各 tab 最後一列能捲到膠囊上方並點到。
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingNoHosts, .showWelcome], contentSize: Self.ax5)
        let add = app.buttons["welcome.addHost"]
        let demo = app.buttons["welcome.demo"]
        XCTAssertTrue(app.scrollIntoView(add, search: .down, timeout: 10), "導覽頁沒有「Add Host」")
        XCTAssertTrue(app.scrollIntoView(demo, search: .down, timeout: 10), "導覽頁沒有「Start Demo Mode」")
        XCTAssertLessThan(add.frame.minY, demo.frame.minY, "Demo 連結應在新增主機下面")
        demo.tap()

        XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")), "進入 Demo 後聊天列表沒有範例")
        for tab in [AppTab.chats, .bots, .files, .traffic, .settings] {
            app.openTab(tab)
            let capsule = app.demoExitCapsule
            XCTAssertTrue(capsule.waitUntilExists(timeout: 10), "\(tab.rawValue) 沒有結束膠囊")
            XCTAssertTrue(capsule.isHittable, "\(tab.rawValue) 的結束膠囊點不到")
            let tabBar = app.tabBars.firstMatch
            if tabBar.exists {
                XCTAssertLessThanOrEqual(capsule.frame.maxY, tabBar.frame.minY + 1, "\(tab.rawValue) 的結束膠囊沒有在 tab 膠囊上方")
            }
            // 這個情境的 Demo 沒裝 Orca:Bot 分頁是安裝提示(#1740),按鈕捲得到、不被膠囊蓋住。
            if tab == .bots {
                let install = app.buttons["agentList.botSetup.action"].firstMatch
                XCTAssertTrue(install.waitUntilExists(timeout: 15), "Bot 分頁沒有安裝提示")
                XCTAssertTrue(app.scrollIntoView(install, search: .down, limit: 8, timeout: 5), "安裝按鈕點不到")
                XCTAssertLessThanOrEqual(install.frame.maxY, capsule.frame.minY + 1, "安裝按鈕被結束膠囊蓋住")
            } else {
                app.assertLastRowClearsDemoCapsule(tab)
            }
        }

        app.openTab(.chats)
        app.endDemoMode()
        XCTAssertTrue(app.descendants(matching: .any)["sheet.welcome"].waitUntilExists(timeout: 10), "沒有主機時退出沒有回導覽頁")
        XCTAssertTrue(app.demoExitCapsule.waitUntilGone(timeout: 5), "退出後膠囊還在")
    }

    /// 有真實主機時進 Demo:真實主機與它們的聊天全部隱藏;結束後回聊天列表,真實主機回來、範例收起來。
    @MainActor
    func testExitWithRealHostReturnsToChatsAndBringsHostsBack() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .selectDemo], contentSize: Self.xxxl)
        XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w1:t1")), "Demo 模式中沒有範例對話")
        XCTAssertFalse(app.element("spaces.tab.\(Self.seededHost)/w1:t1").exists, "Demo 模式中真實主機的聊天不該出現")
        app.openTab(.settings)
        XCTAssertFalse(app.buttons["hosts.edit"].exists, "Demo 模式中不該有真實主機的管理入口")
        XCTAssertTrue(app.demoExitCapsule.waitUntilExists(timeout: 10))

        app.endDemoMode()

        XCTAssertTrue(app.demoExitCapsule.waitUntilGone(timeout: 10), "退出後膠囊還在")
        XCTAssertTrue(app.reveal(app.element("spaces.tab.\(Self.seededHost)/w1:t1")), "有真實主機:退出後沒有回到聊天列表的真實主機")
        XCTAssertFalse(app.element("spaces.tab.demo/w1:t1").exists, "退出後範例對話還在")
        XCTAssertFalse(app.descendants(matching: .any)["sheet.welcome"].exists, "有真實主機不該回導覽頁")
    }

    /// 帳號與設定的開關:開啟要先確認(取消不開、有真實主機時說主機會先收起來);Demo 中開關保持開啟,點它要確認才關(取消維持 Demo)。
    @MainActor
    func testAccountSwitchAsksBeforeStartingAndEnding() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost], contentSize: Self.xxxl)
        app.openSettingsPage("demoMode")
        let toggle = revealDemoSwitch(in: app)
        toggle.expectValue("0")
        Self.flip(toggle)
        XCTAssertTrue(app.alerts.firstMatch.waitUntilExists(timeout: 5), "開啟 Demo 沒有先確認")
        XCTAssertTrue(
            app.alerts.firstMatch.staticTexts.matching(NSPredicate(format: "label CONTAINS 'put away'")).firstMatch.exists,
            "有真實主機時沒有說主機會先收起來")
        app.alerts.buttons.matching(NSPredicate(format: "label == 'Cancel'")).firstMatch.tap()
        toggle.expectValue("0")
        Self.flip(toggle)
        app.alerts.buttons["settings.demoMode.start"].firstMatch.tapWhenReady()
        XCTAssertTrue(app.demoExitCapsule.waitUntilExists(timeout: 10), "確認後沒有進入 Demo")

        app.openSettingsPage("demoMode")
        let on = revealDemoSwitch(in: app)
        on.expectValue("1")
        Self.flip(on)
        app.alerts.buttons.matching(NSPredicate(format: "label == 'Keep Looking'")).firstMatch.tap()
        on.expectValue("1")
        Self.flip(on)
        app.alerts.buttons["settings.demoMode.end"].firstMatch.tapWhenReady()
        XCTAssertTrue(app.demoExitCapsule.waitUntilGone(timeout: 10), "確認後沒有退出 Demo")
        XCTAssertTrue(app.reveal(app.element("spaces.tab.\(Self.seededHost)/w1:t1")), "有真實主機:退出後沒有回到聊天列表")
    }

    /// 點開關本體(列的右側):XXXL 時列變高,點元素中心會落在文字上。
    @MainActor
    private static func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// Demo 模式頁只有一列開關(#853):等它出現再回傳。
    @MainActor
    private func revealDemoSwitch(in app: XCUIApplication) -> XCUIElement {
        let toggle = app.switches["settings.demoMode"]
        XCTAssertTrue(toggle.waitUntilExists(timeout: 10), "Demo 模式頁沒有開關")
        return toggle
    }

    /// 沒有 Demo 入口:聊天空狀態、新增主機引導;沒進 Demo 就沒有結束膠囊。
    /// 接著看用量頁空狀態(#1267):沒有任何主機時說明下一步,一鍵到新增主機(深度不超過 3 層)。
    @MainActor
    func testNoLegacyDemoEntryPoints() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingNoHosts], contentSize: Self.xxxl)
        XCTAssertTrue(app.descendants(matching: .any)["agentList.noHosts"].waitUntilExists(timeout: 10), "沒有主機時不是空狀態")
        XCTAssertFalse(app.buttons["agentList.tryDemo"].exists, "聊天空狀態不該有 Demo 入口")
        XCTAssertFalse(app.demoExitCapsule.exists, "沒進 Demo 不該有結束膠囊")
        app.buttons["agentList.addHost"].tap()
        XCTAssertTrue(app.buttons["guide.option.macOS"].waitUntilExists(timeout: 5), "沒有開出新增主機引導")
        XCTAssertFalse(app.buttons["guide.tryDemo"].exists, "新增主機引導不該有 Demo 入口")
        app.buttons["BackButton"].firstMatch.tapWhenReady()
        XCTAssertTrue(app.staticTexts["guide.title"].waitUntilGone(timeout: 10), "引導沒有關閉")

        app.openUsagePage()
        XCTAssertTrue(app.element("crossHostUsage.empty").waitUntilExists(timeout: 10), "空狀態沒有說明")
        let add = app.buttons["crossHostUsage.addHost"].firstMatch
        XCTAssertTrue(app.scrollIntoView(add, search: .down) || add.exists, "空狀態沒有一鍵到達的下一步")
        add.tap()
        XCTAssertTrue(app.staticTexts["guide.title"].waitUntilExists(timeout: 10), "沒有開出新增主機引導")
    }
}
