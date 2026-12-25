import XCTest

/// 帳號頁(#246、#409、#852):設定 tab 根頁的帳號卡、Purrdr Plus 卡、主機同步與通知不在帳號頁。
/// 預設未加入會員;`-uiTestingMember`／`-uiTestingPlusMember`／`-uiTestingLinkMerge` 以假後台的會員啟動。
final class AccountUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 已加入會員、未開通(`-uiTestingLinkMerge`:假後台的會員與 `-uiTestingMember` 相同,只多了連結 Google 時發現已屬另一個會員;
    /// 同一次啟動由上而下,原本 5 個測試合併):
    /// 顯示會員 email 與登入方式;刪除會員(#322)按鈕寫「Delete Member」不帶刪節號、按下仍先跳確認(取消);
    /// 登出(#412)先說明會停止這支裝置的通知、確認後才登出(取消);帳號頁沒有主機同步與通知的列或開關(#742);
    /// Plus 卡主按鈕開通,點了推入付費牆;
    /// 帳號卡推入帳號頁、通知裝置與 Purrdr Plus 都只從帳號頁進,全在設定 tab 的同一個堆疊,tab bar 一直都在(#852);
    /// 接著返回帳號頁、推入「登入與裝置」(#410),新增 Google 發現已屬另一個會員:出合併確認頁、兩邊摘要都在,
    /// 確認後合併、回到登入方式有兩種,逐層返回到設定根頁;
    /// 最後開即時動態頁(`-uiTestingLiveActivityOff`):系統設定關掉時有狀態說明、兩步說明、「打開設定」與停用的「重新顯示」(#987)。
    @MainActor
    func testMemberDeleteSignOutActivationFromPaywallAndLinkMerge() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingLinkMerge, .uiTestingLiveActivityOff])
        app.openSettingsTab()
        let card = app.buttons["settings.accountCard"].firstMatch
        XCTAssertTrue(card.waitUntilExists(timeout: 10), "設定根頁沒有帳號卡")
        card.tap()
        XCTAssertTrue(app.element("sheet.account").waitUntilExists(timeout: 10), "帳號卡沒有推入帳號頁")
        XCTAssertTrue(app.tabBars.firstMatch.isHittable, "帳號頁在設定 tab 的堆疊裡,tab bar 應該還在")

        XCTAssertTrue(app.staticTexts["ray@example.com"].firstMatch.waitUntilExists(timeout: 10), "沒有顯示會員")
        XCTAssertTrue(app.staticTexts["Apple"].exists, "沒有顯示登入方式")
        let action = app.buttons["account.plusCard.primary"]
        XCTAssertTrue(action.waitUntilExists(timeout: 10), "沒有開通按鈕")
        XCTAssertEqual(action.label, "Activate Purrdr Plus")
        XCTAssertTrue(app.buttons["account.plusCard.secondary"].exists, "沒有恢復購買")

        // 刪除會員:沒有訂閱的會員按刪除直接跳確認,先取消。
        let delete = app.buttons["member.delete"]
        app.scrollIntoView(delete, search: .down)
        XCTAssertTrue(delete.waitUntilExists(timeout: 10), "帳號頁沒有刪除會員")
        XCTAssertEqual(delete.label, "Delete Member")
        delete.tap()
        let deleteAlert = app.alerts["Delete Member?"]
        XCTAssertTrue(deleteAlert.waitUntilExists(timeout: 5), "沒有訂閱的會員按刪除要直接跳確認")
        XCTAssertFalse(app.otherElements["member.deleteSubscription"].exists, "沒有訂閱不該先出現訂閱說明頁")
        deleteAlert.buttons["Cancel"].tap()
        XCTAssertTrue(deleteAlert.waitUntilGone(timeout: 5), "取消後刪除確認沒有收起")

        // 登出:先說明,取消後仍在帳號頁。
        let signOut = app.buttons["member.signOut"]
        app.scrollIntoView(signOut, search: .down)
        XCTAssertTrue(signOut.waitUntilExists(timeout: 10))
        signOut.tap()
        let signOutSheet = app.sheets["Sign Out?"]
        XCTAssertTrue(signOutSheet.waitUntilExists(timeout: 5), "登出前沒有說明")
        app.otherElements["PopoverDismissRegion"].firstMatch.tap()
        XCTAssertTrue(signOutSheet.waitUntilGone(timeout: 5), "取消後登出說明沒有收起")
        XCTAssertTrue(signOut.exists, "取消後仍在帳號頁")

        // 主機同步與通知都不在帳號頁(#742):沒有鎖定列、開關或說明。
        XCTAssertFalse(app.element("account.locked.hostSync").exists, "帳號頁不該有主機同步鎖定列")
        XCTAssertFalse(app.element("account.locked.notifications").exists, "通知不再需要 Plus(#675),不該鎖定")
        XCTAssertFalse(app.element("account.notifications").exists, "通知只在主機 tab 的主機首頁設定(#742),帳號頁不該有通知列")
        XCTAssertFalse(app.switches["account.push.demo"].exists, "帳號頁不該有通知開關")
        XCTAssertFalse(app.switches["settings.hostSync"].exists, "帳號頁不該有主機同步開關")

        // Plus 卡主按鈕開通,點了推入付費牆(#409)。
        XCTAssertTrue(app.scrollSheet("sheet.account", to: action, search: .both, timeout: 10), "帳號頁沒有開通按鈕")
        // 帳號頁少了通知列(#742)後頁面變短:捲回最上面再點,避免按鈕停在導覽列邊緣。
        let account = app.element("sheet.account")
        app.scrollUntil(in: account, maxDrags: 3, drag: { account.swipeDown() }, done: { false })
        XCTAssertTrue(action.waitUntilHittable(timeout: 5), "開通按鈕點不到")
        action.tap()
        XCTAssertTrue(app.element("plus.benefits").waitUntilExists(timeout: 10), "沒有推入付費牆")

        // 從付費牆返回帳號頁,推入通知裝置再返回(#852)。
        app.buttons["BackButton"].firstMatch.tap()
        let devices = app.element("member.pushDevices")
        XCTAssertTrue(app.scrollSheet("sheet.account", to: devices, search: .down, timeout: 10), "帳號頁沒有通知裝置")
        devices.tap()
        XCTAssertTrue(app.element("account.pushDevices").waitUntilExists(timeout: 10), "沒有推入通知裝置")
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.element("sheet.account").waitUntilExists(timeout: 10), "返回沒有回到帳號頁")

        // 登入方式與合併(#410):推入「登入與裝置」。
        let methods = app.element("member.signInAndDevices")
        XCTAssertTrue(app.scrollSheet("sheet.account", to: methods, search: .both, timeout: 10), "帳號頁沒有登入方式")
        methods.tap()
        XCTAssertTrue(app.element("member.identity.apple").waitUntilExists(timeout: 10), "沒有開出登入方式")

        app.buttons["member.signIn.google"].tap()

        XCTAssertTrue(app.element("sheet.merge").waitUntilExists(timeout: 10), "沒有開出合併確認")
        XCTAssertTrue(app.element("member.merge.current").exists)
        XCTAssertTrue(app.element("member.merge.other").exists)
        app.assertModalToolbar(close: "member.merge.cancel", confirm: "member.merge.confirm")
        let confirm = app.buttons["member.merge.confirm"]
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()

        XCTAssertTrue(app.element("member.identity.google").waitUntilExists(timeout: 10), "合併後應該有 Google 這種登入方式")
        XCTAssertTrue(app.element("sheet.merge").waitUntilGone(timeout: 5), "合併 sheet 沒有收起")

        // 逐層返回到設定根頁。
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.element("sheet.account").waitUntilExists(timeout: 10), "返回沒有回到帳號頁")
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.buttons["settings.accountCard"].firstMatch.waitUntilExists(timeout: 10), "返回沒有回到設定根頁")

        // 即時動態(#987):系統設定關掉(`-uiTestingLiveActivityOff`)。
        app.openSettingsPage("liveActivity")
        XCTAssertTrue(app.element("settings.liveActivity.status").waitUntilExists(timeout: 5), "即時動態沒有狀態列")
        XCTAssertTrue(app.element("settings.liveActivity.status").label.contains("Off in Settings"), "系統關掉時狀態要說明")
        XCTAssertTrue(app.element("settings.liveActivity.steps").waitUntilExists(timeout: 5), "系統關掉時要顯示兩步說明")
        XCTAssertTrue(app.buttons["settings.liveActivity.openSettings"].firstMatch.exists, "沒有「打開設定」")
        XCTAssertFalse(app.buttons["settings.liveActivity.showAgain"].firstMatch.isEnabled, "系統關掉時「重新顯示」要停用")
    }
}
