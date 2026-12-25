import UIKit
import XCTest

/// 傳圖片(行為規格 F7;#16、#37 故事 33–35)。走 Demo 主機的正式程式路徑(上傳、prompt、對話紀錄讀回)。
///
/// 相簿是系統的 out-of-process PhotosPicker,UI 測試不操作它;圖片從剪貼簿來(測試程序寫進模擬器的剪貼簿)。
final class ImageAttachmentUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        UIPasteboard.general.items = []
    }

    @MainActor
    private func openLedger() -> XCUIApplication {
        let app = XCUIApplication.launchUITesting()
        openLedger(in: app)
        return app
    }

    @MainActor
    private func openLedger(in app: XCUIApplication) {
        let row = app.descendants(matching: .any)["spaces.tab.demo/w1:t1"].firstMatch
        XCTAssertTrue(app.reveal(row), "沒有看到 Demo 主機的 Agent")
        row.tap()
        XCTAssertTrue(app.waitForConversationContent())
    }

    private static func putImageOnPasteboard() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200))
        let image = renderer.image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        }
        UIPasteboard.general.image = image
    }

    // 「接實體鍵盤時 Command-V 把剪貼簿圖片加成附件」(#37 故事 33)不在 UI 測試:XCUITest 的 `typeKey` 送實體鍵盤事件，
    // 系統會把 `AutomaticMinimizationEnabled`／`HardwareKeyboardLastSeen` 寫進模擬器的鍵盤偏好，之後同一台模擬器上
    // 所有軟體鍵盤測試(拖曳收鍵盤、鍵盤出現時卡片讓位)都失敗，要 `simctl erase` 才恢復(app 與測試 runner 都清不掉)。
    // 且這條本來就因 typeKey 後收不到 paste: 而常被略過。規則由 `ComposerRulesTests.commandVAttachesImageOnly` 守，
    // 貼上後的流程由下一個測試走「貼上圖片」。

    /// 從輸入框的系統「貼上」加入圖片;只有圖片也可送;送出後 Demo 的對話紀錄把路徑記成圖片，
    /// 泡泡顯示手機上的副本，點開全螢幕、點一下關閉(#37 故事 34–35)。
    @MainActor
    func testSendImageAndViewFullScreen() {
        Self.putImageOnPasteboard()
        let app = openLedger()
        // 讀剪貼簿內容時系統可能問「允許貼上」。
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        // 附加面板沒有「貼上」:剪貼簿圖片從輸入框的系統「貼上」選單加成附件。
        let text = app.element("composer.text")
        text.tap()
        XCTAssertTrue(app.waitForKeyboard(), "鍵盤沒有叫出來")
        text.press(forDuration: 1.0)
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Paste")).firstMatch
        XCTAssertTrue(paste.waitUntilExists(timeout: 5), "輸入框沒有「Paste」")
        paste.tap()
        // 系統的貼上許可不一定出現:等許可或附件其中一個。
        _ = UITestWait.until(timeout: 10) {
            app.element("composer.attachment.0").existsWithoutIdle || ["Allow Paste", "允許貼上"].contains { springboard.buttons[$0].existsWithoutIdle }
        }
        for label in ["Allow Paste", "允許貼上"] where springboard.buttons[label].exists {
            springboard.buttons[label].tap()
        }

        XCTAssertTrue(app.element("composer.attachment.0").waitUntilExists(timeout: 5), "貼上圖片沒有加成附件")
        let send = app.element("composer.send")
        XCTAssertTrue(send.isEnabled, "只有圖片也要能送")
        send.tap()

        XCTAssertTrue(app.element("composer.attachment.0").waitUntilGone(timeout: 10), "送出被接受後附件要清空")
        // 回音被 Demo 對話紀錄確認後換成對話紀錄的使用者泡泡(圖片依主機路徑找手機上的副本)。
        XCTAssertTrue(app.element("conversation.echo").waitUntilGone(timeout: 10), "回音沒有被對話紀錄確認")
        let image = app.element("conversation.image")
        XCTAssertTrue(image.waitUntilExists(timeout: 10), "泡泡沒有顯示圖片")
        XCTAssertLessThanOrEqual(max(image.frame.width, image.frame.height), 221, "泡泡圖片長邊應是 220pt")
        // 最新的泡泡貼著輸入列：點圖片上緣，避免點到浮在上面的輸入列。
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()

        let viewer = app.element("imageViewer")
        XCTAssertTrue(viewer.waitUntilExists(timeout: 5), "點泡泡圖片沒有圖片檢視器")
        app.element("imageViewer.close").tap()
        XCTAssertTrue(viewer.waitUntilGone(timeout: 5), "按 Done 沒有關閉圖片檢視器")
    }

    /// 「＋」念「附加」、至少 44pt;點了升起面板:最近的照片(替身)、照片、影片、檔案(#352);
    /// 沒有「貼上」,剩下的按鈕等寬排滿一列。
    @MainActor
    func testAttachPanelShowsRecentPhotosAndActions() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingRecentPhotos])
        openLedger(in: app)

        let add = app.element("composer.attach")
        XCTAssertTrue(add.waitUntilExists(timeout: 5), "沒有「附加」")
        XCTAssertEqual(add.label, "Attach")
        XCTAssertGreaterThanOrEqual(add.frame.width, 44)
        XCTAssertGreaterThanOrEqual(add.frame.height, 44)
        add.tap()

        XCTAssertTrue(app.element("attach.panel").waitUntilExists(timeout: 5))
        XCTAssertTrue(app.element("attach.recent.0").waitUntilExists(timeout: 5), "沒有最近的照片")
        XCTAssertFalse(app.element("attach.paste").exists, "附加面板不再有「貼上」")
        let actions = ["attach.camera", "attach.photos", "attach.video", "attach.files"].map { app.element($0) }.filter(\.exists)
        XCTAssertGreaterThanOrEqual(actions.count, 3, "面板的附件按鈕不齊")
        // 等寬、至少 44pt,而且排滿一列(第一顆貼齊照片格子的左緣、最後一顆貼齊右緣)。
        let widths = actions.map(\.frame.width)
        for width in widths {
            XCTAssertEqual(width, widths[0], accuracy: 1, "附件按鈕不等寬:\(widths)")
            XCTAssertGreaterThanOrEqual(width, 44)
        }
        let grid = (first: app.element("attach.recent.0").frame, last: app.element("attach.recent.3").frame)
        XCTAssertEqual(actions.first!.frame.minX, grid.first.minX, accuracy: 1, "附件按鈕沒有貼齊左緣")
        XCTAssertEqual(actions.last!.frame.maxX, grid.last.maxX, accuracy: 1, "附件按鈕沒有排滿到右緣")
        // 直幅(1)、橫幅(2)的替身照片也要是方格,不溢出(#386)。
        for index in [1, 2] {
            let frame = app.element("attach.recent.\(index)").frame
            XCTAssertEqual(frame.width, frame.height, accuracy: 1, "第 \(index) 張照片格子不是正方形")
            XCTAssertLessThanOrEqual(frame.maxX, app.element("attach.panel").frame.maxX, "第 \(index) 張溢出面板")
        }
        XCTAssertTrue(app.element("attach.close").exists, "左上沒有關閉(xmark)")
        XCTAssertTrue(app.element("attach.selectedCount").label.contains("0"), "一打開就要看到已選數量")
        // 關閉在左上 xmark:關掉後輸入列的「＋」回來可點(#386)。
        app.element("attach.close").tap()
        XCTAssertTrue(app.element("attach.panel").waitUntilGone(timeout: 5), "xmark 沒有關閉加入 sheet")

        // 最近的照片可多選，「加入 N」把它們放進輸入框成小卡，可個別移除(重新打開面板再選)。
        app.element("composer.attach").tap()
        XCTAssertTrue(app.element("attach.recent.0").waitUntilExists(timeout: 5))
        app.element("attach.recent.0").tap()
        app.element("attach.recent.1").tap()
        XCTAssertTrue(app.element("attach.selectedCount").waitUntilExists(timeout: 5), "沒顯示已選數量")
        XCTAssertTrue(app.element("attach.selectedCount").label.contains("2"), "沒顯示已選 2 張")
        XCTAssertTrue(app.element("attach.add").label.contains("2"), "按鈕沒顯示選了 2 張")
        app.element("attach.add").tap()

        XCTAssertTrue(app.element("composer.attachment.1").waitUntilExists(timeout: 10), "沒有兩張小卡")
        app.element("composer.attachment.remove.0").tap()
        XCTAssertTrue(app.element("composer.attachment.1").waitUntilGone(timeout: 5), "移除一張後應剩一張")
        XCTAssertTrue(app.element("composer.attachment.0").exists)
    }
}
