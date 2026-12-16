import XCTest

/// 第一次以 SSH 連到主機時的「信任這台主機?」確認(#613、spec #612):左 X、右 ✓「Trust」,可點。
/// `-uiTestingHostKeyPrompt` 讓還沒有 host key pin 的 SSH 主機出示未信任的 host key(Demo 主機平常不會走到這一步)。
final class HostTrustUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testTrustPromptHasCloseAndConfirmAndWorks() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .uiTestingHostKeyPrompt])
        app.openHostDetail()
        // 編輯單組連線沒有連線方式選擇(#1375):改從「新增連線方式」加一組自己的 sshd + 密碼登入(Tailscale SSH 的身分由 tailnet 確認,不會問)。
        app.overviewRow("hosts.connection").tap()
        app.buttons["connections.add"].tapWhenReady()
        let openSSH = app.descendants(matching: .any)["hostEditor.method.openSSH"].firstMatch
        app.scrollIntoView(openSSH, timeout: 5)
        openSSH.tap()
        let address = app.textFields["hostEditor.address"]
        XCTAssertTrue(app.scrollIntoView(address, search: .down, timeout: 5), "新增連線方式沒有位址欄")
        XCTAssertTrue(app.focusTextField(address), "位址欄沒有取得焦點")
        address.typeEnglish("backup-mac")
        let addressDone = app.buttons["hostEditor.keyboardDone"]
        if addressDone.exists { addressDone.tap() }
        let account = app.textFields["hostEditor.username"]
        XCTAssertTrue(app.scrollIntoView(account, search: .down, limit: 6, timeout: 5), "帳號欄捲不到")
        XCTAssertTrue(app.focusTextField(account), "帳號欄沒有取得焦點")
        account.typeEnglish("demo")
        if addressDone.exists { addressDone.tap() }
        let signIn = app.descendants(matching: .any)["hostEditor.signIn"].firstMatch
        app.scrollIntoView(signIn, timeout: 5)
        app.buttons["Password"].firstMatch.tapWhenReady()
        let password = app.secureTextFields["hostEditor.password"]
        XCTAssertTrue(password.waitUntilExists(timeout: 5))
        password.tap()
        password.typeEnglish("hunter2")
        let keyboardDone = app.buttons["hostEditor.keyboardDone"]
        if keyboardDone.exists { keyboardDone.tap() }

        let test = app.buttons["Test Connection"].firstMatch
        app.scrollIntoView(test, timeout: 5)
        test.tap()

        // 第一次:有左 X 與右 ✓「Trust」;X 關掉不信任。
        let cancel = app.buttons["hostTrust.cancel"]
        let trust = app.buttons["hostTrust.trust"]
        XCTAssertTrue(cancel.waitUntilExists(timeout: 10), "沒有出現信任主機的確認")
        XCTAssertTrue(trust.exists, "沒有右上 ✓ Trust")
        XCTAssertTrue(trust.isHittable && cancel.isHittable, "X 或 Trust 點不到")
        XCTAssertEqual(trust.label, "Trust")
        XCTAssertTrue(app.staticTexts["hostTrust.question"].exists, "沒有「Trust this host?」的說明")
        cancel.tap()
        XCTAssertTrue(UITestWait.until(timeout: 5) { !trust.exists }, "按 X 後確認沒有關閉")

        // 第二次:信任後確認關閉,連線測試通過。
        app.scrollIntoView(test, timeout: 5)
        test.tap()
        XCTAssertTrue(trust.waitUntilExists(timeout: 10), "再測試一次沒有出現確認")
        trust.tap()
        XCTAssertTrue(UITestWait.until(timeout: 5) { !trust.exists }, "按 Trust 後確認沒有關閉")
        XCTAssertTrue(app.descendants(matching: .any)["hostEditor.result"].firstMatch.waitUntilExists(timeout: 15), "信任後沒有連線結果")
    }
}
