import XCTest

/// Tailscale SSH check mode:Demo 主機的 check mode 情境(第一個指令先要求重新驗證)。
final class TailscaleCheckUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 以 AX 最大字級啟動一次(原本預設字級與 AX5 各啟動一次):要求驗證時顯示提示,按鈕改成上下排列、兩個按鈕捲得到、按得到且不小於 44pt;
    /// 取消後提示收起、其他功能也不再叫出驗證(#831),列表說明已取消。
    @MainActor
    func testPromptAtLargestTextSizeCanBeCancelled() {
        let app = XCUIApplication.launchUITesting(
            flags: [.demoTailscaleCheck], contentSize: "UICTContentSizeCategoryAccessibilityXXXL")

        let prompt = app.element("tailscaleCheck.prompt")
        XCTAssertTrue(prompt.waitUntilExists(timeout: 15), "沒有出現 Tailscale 驗證提示")
        XCTAssertTrue(app.staticTexts["Sign In to Tailscale"].exists)
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS '“Demo Host” asks you to sign in'")).firstMatch.exists,
            "提示沒有寫出是哪一台主機")
        let open = app.element("tailscaleCheck.open")
        let cancel = app.element("tailscaleCheck.cancel")
        // 寫出主機名稱後卡片比畫面高:先看到標題與主機,按鈕往下捲就按得到。
        XCTAssertTrue(app.scrollIntoView(open, search: .down, timeout: 5), "AX5 下開啟驗證頁的按鈕按不到")
        XCTAssertGreaterThanOrEqual(open.frame.height, 44)
        XCTAssertTrue(app.scrollIntoView(cancel, search: .down, timeout: 5), "AX5 下取消按鈕按不到")
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)

        cancel.tap()

        XCTAssertTrue(prompt.waitUntilGone(timeout: 5), "取消後提示沒有收起")
        let cancelled = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Tailscale sign-in was canceled'")).firstMatch
        XCTAssertTrue(cancelled.waitUntilExists(timeout: 5), "列表沒有說明驗證已取消")
    }
}
