import XCTest

/// 移除主機服務(#885):主機服務頁的移除流程,以及刪除主機時「移除主機」與「同時移除主機服務」兩顆按鈕。
/// 規則與刪除結果在 `HostServiceRemovalTests`;這裡只驗畫面入口與操作。
final class HostServiceRemovalUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testRemoveHostServiceFromServicePage() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        app.openHostDetail()
        let service = app.element("hosts.hostService")
        XCTAssertTrue(app.scrollIntoView(service, search: .down, limit: 12, timeout: 5), "主機頁沒有主機服務列")
        service.tap()

        let remove = app.buttons["hostStatus.hostService.remove"]
        XCTAssertTrue(app.scrollIntoView(remove, search: .down, limit: 12, timeout: 10), "主機服務頁沒有移除主機服務")
        remove.tap()

        // 先確認:取消不動。
        let confirm = app.buttons["hostStatus.hostService.remove.confirm"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "移除主機服務要先確認")
        app.otherElements["PopoverDismissRegion"].firstMatch.tap()
        XCTAssertTrue(confirm.waitUntilGone(timeout: 5))
        XCTAssertTrue(remove.exists, "取消後入口還在")

        remove.tap()
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        confirm.tap()
        XCTAssertTrue(
            app.staticTexts["Host service removed."].waitUntilExists(timeout: 10),
            "移除後沒有顯示結果\n\(app.debugDescription)")
    }

    @MainActor
    func testDeleteHostOffersHostServiceRemovalButton() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        app.openHostDetail()
        let delete = app.buttons["hosts.delete"]
        XCTAssertTrue(app.scrollIntoView(delete, search: .down, limit: 14, timeout: 5), "首頁最底沒有移除主機")
        delete.tap()

        // 兩顆按鈕:第一顆(預設)只刪 app 內設定,第二顆一併移除主機服務。
        let plain = app.buttons["hosts.delete.confirm"].firstMatch
        let withService = app.buttons["hosts.delete.confirmWithService"].firstMatch
        XCTAssertTrue(plain.waitUntilExists(timeout: 5), "沒有「移除主機」")
        XCTAssertTrue(withService.exists, "沒有「同時移除主機服務」")
        // 取消後主機還在。
        app.otherElements["PopoverDismissRegion"].firstMatch.tap()
        XCTAssertTrue(plain.waitUntilGone(timeout: 5))
        XCTAssertTrue(delete.exists)

        delete.tap()
        XCTAssertTrue(withService.waitUntilExists(timeout: 5))
        withService.tap()
        XCTAssertTrue(app.element("hosts.noHost").waitUntilExists(timeout: 10), "移除後沒有回到沒有主機的空狀態")
    }
}
