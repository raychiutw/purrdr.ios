import XCTest

/// iPad:四個 tab 都沒有帳號頭像(#852、ADR-0025),帳號只從設定 tab 根頁的帳號卡進入。
/// 只在 iPad 模擬器跑(完整組)。
final class IPadAccountUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        let isPad = MainActor.assumeIsolated { UIDevice.current.userInterfaceIdiom == .pad }
        try XCTSkipUnless(isPad, "寬視窗的頂列只在 iPad")
    }

    @MainActor
    private func launch(flags: [LaunchFlag] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        return XCUIApplication.launchUITesting(flags: flags)
    }

    /// 聊天(沒選對話、開著對話)、檔案、流量都沒有頭像;設定 tab 根頁有帳號卡。
    @MainActor
    func testNoAccountButtonOnAnyTabAndAccountCardInSettings() {
        let app = launch()
        XCTAssertTrue(app.element("detail.empty").waitUntilExists(timeout: 10), "沒有看到對話欄")
        XCTAssertFalse(app.buttons["toolbar.account"].exists, "聊天 tab(沒選對話)不放帳號鈕")

        let row = app.element("spaces.tab.demo/w1:t1")
        XCTAssertTrue(app.reveal(row), "沒有看到 Agent 列表")
        row.tap()
        XCTAssertTrue(app.element("composer.text").waitUntilExists(timeout: 15), "對話沒有開在對話欄")
        XCTAssertFalse(app.buttons["toolbar.account"].exists, "聊天 tab(對話開著)不放帳號鈕")

        app.openTab(.files)
        XCTAssertFalse(app.buttons["toolbar.account"].exists, "檔案 tab 不放帳號鈕")
        app.openTab(.traffic)
        XCTAssertFalse(app.buttons["toolbar.account"].exists, "流量 tab 不放帳號鈕")

        app.openSettingsTab()
        XCTAssertFalse(app.buttons["toolbar.account"].exists, "設定 tab 不放帳號鈕")
        XCTAssertTrue(app.buttons["settings.accountCard"].firstMatch.isHittable, "設定根頁的帳號卡點不到")
    }
}
