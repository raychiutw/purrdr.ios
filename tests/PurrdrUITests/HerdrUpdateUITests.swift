import XCTest

/// HTTPS 主機的 herdr 太舊時(#1733,Demo 情境):主機能代為更新就從手機更新;不能就顯示主機給的原因與指令。
final class HerdrUpdateUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testUpdateFromPhoneThenManualHost() {
        let app = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost, .demoHerdrOutdated])
        openUpdatePage(app)
        let update = app.buttons["herdrUpdate.update"]
        XCTAssertTrue(update.waitUntilExists(timeout: 15), "沒有「更新」按鈕\n\(app.debugDescription)")
        XCTAssertTrue(app.element("herdrUpdate.keepsRunning").exists, "更新前沒有說明會不會中斷")
        app.scrollIntoView(update, timeout: 5)
        update.tap()
        XCTAssertTrue(app.element("herdrUpdate.done").waitUntilExists(timeout: 30), "沒有看到結果\n\(app.debugDescription)")
        XCTAssertTrue(app.element("herdrUpdate.restart").exists, "執行中的還是舊版時沒有說明要重新啟動")
        app.terminate()

        let manual = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost, .demoHerdrOutdatedByPackageManager])
        openUpdatePage(manual)
        XCTAssertTrue(manual.element("herdrUpdate.command").waitUntilExists(timeout: 15), "沒有主機給的指令\n\(manual.debugDescription)")
        XCTAssertTrue(manual.element("herdrUpdate.reason").exists)
        XCTAssertTrue(manual.buttons["herdrUpdate.copy"].exists)
        XCTAssertFalse(manual.buttons["herdrUpdate.update"].exists)
    }

    @MainActor
    private func openUpdatePage(_ app: XCUIApplication) {
        app.openSettingsTab()
        app.openHostDetail()
        app.openHostAgentsList()
        let herdr = app.element("hosts.ade.herdr")
        XCTAssertTrue(app.scrollIntoView(herdr, search: .up, limit: 12, timeout: 15), "找不到 herdr 那一列\n\(app.debugDescription)")
        herdr.tap()
    }
}
