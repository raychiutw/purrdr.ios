import XCTest

/// 付費牆(HIG 檢核清單 20.12)。商品來自 scheme 指定的 StoreKit 設定檔 `src/App/Purrdr.storekit`(不連 App Store)。
final class PlusUITests: XCTestCase {
    static let monthly = "plus.plan.com.raychiu.purrdr.plus.monthly"
    static let yearly = "plus.plan.com.raychiu.purrdr.plus.yearly"

    override func setUp() {
        continueAfterFailure = false
    }

    /// 每個方案揭露名稱、期間、每期內容、當地幣別的完整價格、試用後自動扣款;另有恢復購買、兌換代碼、條款與隱私權政策。
    /// 預設字級那次啟動(AX 最大字級的付費牆揭露在 `SignInUITests` 的 AX 啟動裡):頁首只有標題(#236);預設年繳、年繳在前;
    /// 改選月繳時說明換成月繳的價格,方案卡片有按壓回饋後(#234)按住一下再放開仍選取該方案。
    /// 訂閱要先成為會員(權限記在會員身上):沒登入時主要按鈕帶去登入。付費牆可以關閉、不擋免費功能。
    /// 最後回到列表,接著同一次啟動驗登入頁(預設字級):Sign in with Apple 按鈕的量測、標題與簡短說明(#328,原型 A)、不放舊版的功能說明文字。
    @MainActor
    func testPaywallDisclosuresAtDefaultSizeSubscribingNeedsSignInThenSignInPage() {
        let app = XCUIApplication.launchUITesting()
        openPlus(in: app)
        let benefits = app.descendants(matching: .any)["plus.benefits"].firstMatch
        XCTAssertTrue(benefits.waitUntilExists(timeout: 15), "沒有每期內容(預設字級)")

        Self.assertPaywallDisclosures(in: app, size: "預設字級", selectedPrice: "$39.99")

        // 預設字級那一輪再驗。
        let monthly = app.descendants(matching: .any)[Self.monthly].firstMatch
        let yearly = app.descendants(matching: .any)[Self.yearly].firstMatch
        let disclosure = app.staticTexts["plus.disclosure"]
        app.scrollIntoView(benefits, search: .up)
        XCTAssertFalse(app.scrollViews.staticTexts["Purrdr Plus"].exists, "內容裡重複了標題")
        XCTAssertFalse(app.staticTexts["Chat and terminal are free and never need a subscription."].exists, "頁首仍有說明文字")
        app.scrollIntoView(yearly, search: .down)
        XCTAssertTrue(yearly.isSelected || yearly.value as? String == "Selected", "預設沒選年繳:\(String(describing: yearly.value))")
        XCTAssertLessThan(yearly.frame.minY, monthly.frame.minY, "年繳沒有排在月繳前面")
        app.scrollIntoView(monthly, search: .up)
        monthly.press(forDuration: 0.3)
        XCTAssertTrue(monthly.wait(for: NSPredicate(format: "isSelected == true OR value == 'Selected'"), timeout: 5), "\(String(describing: monthly.value))")
        app.scrollIntoView(disclosure, search: .down)
        XCTAssertTrue(disclosure.label.contains("$4.99"), disclosure.label)

        app.scrollIntoView(benefits, search: .up)
        let subscribe = app.buttons["plus.subscribe"]
        XCTAssertTrue(app.scrollIntoView(subscribe, search: .both, timeout: 15))
        XCTAssertEqual(subscribe.label, "Sign In to Subscribe")

        subscribe.tap()
        // 先選登入或加入(#408),選擇頁左上是關閉。
        XCTAssertTrue(app.buttons["account.entry.signIn"].waitUntilExists(timeout: 10))
        XCTAssertTrue(app.buttons["account.entry.join"].exists)
        app.buttons["member.signIn.cancel"].tap()

        // 深層連結開的是設定 tab 裡推入的 Purrdr Plus 頁(ADR-0030),不是 sheet:返回回設定根頁,不再有關閉鈕。
        XCTAssertFalse(app.buttons["plus.close"].exists, "付費牆不該再是 sheet")
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.buttons["settings.accountCard"].firstMatch.waitUntilExists(timeout: 5), "返回沒有回到設定根頁")

        // 登入頁(預設字級):同樣的按鈕量測,加上標題與簡短說明、不放舊版的功能說明文字。
        app.openSignInFromAccount()
        SignInUITests.assertSignInButtons(in: app, label: "預設字級")
        XCTAssertTrue(app.staticTexts["Sign In to Purrdr"].exists, "沒有標題")
        let description = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "A member account is only needed", "never need an account"))
        XCTAssertEqual(description.count, 0, "登入頁仍有說明文字")
    }

    @MainActor
    static func assertPaywallDisclosures(in app: XCUIApplication, size: String, selectedPrice: String) {
        // 每期內容在最上面(App Store 3.1.2);大字級時方案在畫面外,下面再捲過去。
        let benefits = app.descendants(matching: .any)["plus.benefits"].firstMatch
        app.scrollIntoView(benefits, search: .up)
        XCTAssertTrue(benefits.waitUntilExists(timeout: 15), "沒有每期內容(\(size))")
        XCTAssertTrue(benefits.label.contains("agent needs you"), benefits.label)
        // 主機同步是 Plus 的付費功能,付費牆要如實列出(App Store 3.1.2);只是說明,不是按鈕或開關。
        let hostSync = app.descendants(matching: .any)["plus.feature.hostSync"].firstMatch
        app.scrollIntoView(hostSync, search: .down)
        XCTAssertTrue(hostSync.exists, "付費牆沒有主機同步說明(\(size))")
        XCTAssertTrue(hostSync.label.contains("Sync your hosts between your devices"), hostSync.label)
        XCTAssertFalse(hostSync.label.contains("Turn it on"), "未訂閱不該說到在哪裡開啟:\(hostSync.label)")
        XCTAssertFalse(hostSync.buttons.firstMatch.exists || app.switches["plus.feature.hostSync"].exists, "主機同步說明列不該可操作(\(size))")

        let monthly = app.descendants(matching: .any)[Self.monthly].firstMatch
        app.scrollIntoView(monthly, search: .down)
        XCTAssertTrue(monthly.exists, "沒有月繳方案(\(size))")
        XCTAssertTrue(monthly.label.contains("Purrdr Plus Monthly"), monthly.label)
        XCTAssertTrue(monthly.label.contains("$4.99"), monthly.label)
        XCTAssertTrue(monthly.label.contains("month"), monthly.label)
        XCTAssertTrue(monthly.label.contains("2 weeks free"), monthly.label)
        let yearly = app.descendants(matching: .any)[Self.yearly].firstMatch
        app.scrollIntoView(yearly, search: .down)
        XCTAssertTrue(yearly.label.contains("Purrdr Plus Yearly"), yearly.label)
        XCTAssertTrue(yearly.label.contains("$39.99"), yearly.label)
        XCTAssertTrue(yearly.label.contains("year"), yearly.label)

        let disclosure = app.staticTexts["plus.disclosure"]
        app.scrollIntoView(disclosure, search: .down)
        XCTAssertTrue(disclosure.label.contains("2 weeks"), disclosure.label)
        // 預設選年繳(完整扣款揭露保留)。
        XCTAssertTrue(disclosure.label.contains(selectedPrice), disclosure.label)
        XCTAssertTrue(disclosure.label.contains("renews automatically"), disclosure.label)
        XCTAssertTrue(disclosure.label.contains("24 hours"), disclosure.label)

        for identifier in ["plus.restore", "plus.redeem", "plus.terms", "plus.privacy"] {
            let element = app.descendants(matching: .any)[identifier].firstMatch
            app.scrollIntoView(element, search: .down)
            XCTAssertTrue(element.isHittable, "\(identifier) 點不到(\(size))")
            XCTAssertGreaterThanOrEqual(element.frame.height, 44, "\(identifier) 觸控目標太小(\(size))")
        }
    }

    /// 已訂閱(#323):方案區塊有「管理訂閱」,「你的 Plus 包含」逐項帶目前狀態,點了到帳號頁;不再只有一張卡片。
    /// 通知列只顯示狀態(通知在主機 tab 的主機首頁設定,#742):點了不推頁。測試通知的頁內結果在 `PushSettingsUITests`。
    @MainActor
    func testSubscribedPageListsFeaturesWithStatus() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember, .seedHost])
        openPlus(in: app)

        XCTAssertTrue(app.buttons["plus.manage"].waitUntilExists(timeout: 15), "沒有管理訂閱 \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["plus.summary"].exists)
        for feature in ["notifications", "hostSync", "devices"] {
            let row = app.descendants(matching: .any)["plus.feature.\(feature)"].firstMatch
            app.scrollIntoView(row, search: .down)
            XCTAssertTrue(row.exists, "沒有 \(feature) 功能列")
        }
        let notifications = app.descendants(matching: .any)["plus.feature.notifications"].firstMatch
        XCTAssertTrue(notifications.label.contains("Off"), "還沒開通知時列尾該是關閉:\(notifications.label)")
        // 主機同步是純說明列:已訂閱說明到帳號頁開啟,沒有列尾狀態,點了不推入任何頁面、也沒有開關。
        let hostSync = app.descendants(matching: .any)["plus.feature.hostSync"].firstMatch
        XCTAssertTrue(hostSync.label.contains("Turn it on in Account"), "已訂閱的主機同步說明不對:\(hostSync.label)")
        XCTAssertFalse(app.switches["settings.hostSync"].exists || app.switches["hosts.sync"].exists, "Plus 頁不該有主機同步開關")
        hostSync.tap()
        XCTAssertTrue(app.descendants(matching: .any)["plus.list"].firstMatch.waitUntilExists(timeout: 2), "點主機同步說明列不該離開 Plus 頁")
        XCTAssertFalse(app.descendants(matching: .any)["sheet.account"].firstMatch.exists, "點主機同步說明列不該開帳號 sheet")
        // 直接開 Plus 頁(沒先開過帳號頁)列尾也要有通知裝置數:頁面自己讀清單。
        let devices = app.descendants(matching: .any)["plus.feature.devices"].firstMatch
        let devicesCount = NSPredicate(format: "label CONTAINS 'device'")
        XCTAssertTrue(devices.wait(for: devicesCount, timeout: 10), "等待的條件沒有成立")
        XCTAssertTrue(app.descendants(matching: .any)["plus.free"].firstMatch.exists, "沒有「不需要訂閱」")

        // 已訂閱時不顯示恢復購買與兌換代碼(#325);往下捲到條款,確認整頁都沒有。
        app.scrollIntoView(app.descendants(matching: .any)["plus.terms"].firstMatch, search: .down)
        XCTAssertFalse(app.descendants(matching: .any)["plus.restore"].firstMatch.exists, "已訂閱不該有恢復購買")
        XCTAssertFalse(app.descendants(matching: .any)["plus.redeem"].firstMatch.exists, "已訂閱不該有兌換代碼")
        XCTAssertTrue(app.scrollIntoView(notifications, search: .up, limit: 8), "捲不回通知功能列")

        // 通知在主機 tab 的主機首頁設定(#742):Plus 頁的通知列只顯示狀態,點了不推入任何頁面,也沒有帳號頁的通知開關。
        notifications.tap()
        XCTAssertFalse(app.descendants(matching: .any)["account.notifications.page"].firstMatch.waitUntilExists(timeout: 2), "通知列不該再推入通知頁")
        XCTAssertFalse(app.switches["account.push.\(PushSettingsUITests.seededHost)"].exists, "Plus 頁不該有主機通知開關")
        XCTAssertFalse(app.descendants(matching: .any)["sheet.account"].firstMatch.exists, "點功能列不該換成帳號 sheet")

        // 通知裝置列也只是說明(ADR-0030):通知裝置只從帳號頁進,點了不推頁。
        let devices2 = app.descendants(matching: .any)["plus.feature.devices"].firstMatch
        XCTAssertTrue(app.scrollIntoView(devices2, search: .down, limit: 8), "沒有通知裝置功能列")
        devices2.tap()
        XCTAssertFalse(app.descendants(matching: .any)["account.pushDevices"].firstMatch.waitUntilExists(timeout: 2), "Plus 頁的通知裝置列不該推頁")
    }


    @MainActor
    private func openPlus(in app: XCUIApplication) {
        app.openPlusPaywall()
    }

}
