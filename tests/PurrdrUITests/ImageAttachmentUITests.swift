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
        XCTAssertTrue(app.element("conversation.user").waitUntilExists(timeout: 10))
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

    /// 從「加入圖片」→「貼上圖片」加入;只有圖片也可送;送出後 Demo 的對話紀錄把路徑記成圖片，
    /// 泡泡顯示手機上的副本，點開全螢幕、點一下關閉(#37 故事 34–35)。
    @MainActor
    func testSendImageAndViewFullScreen() {
        Self.putImageOnPasteboard()
        let app = openLedger()
        // 讀剪貼簿內容時系統可能問「允許貼上」。
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        app.element("composer.attach").tap()
        XCTAssertTrue(app.element("attach.paste").waitUntilExists(timeout: 5))
        app.element("attach.paste").tap()
        for label in ["Allow Paste", "允許貼上"] where springboard.buttons[label].waitUntilExists(timeout: 2) {
            springboard.buttons[label].tap()
        }

        XCTAssertTrue(app.element("composer.attachment.0").waitUntilExists(timeout: 5), "「貼上圖片」沒有加成附件")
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

    /// 系統的 `PasteButton` 被遮住、半透明或對比不足時系統不會顯示它(#1503):深色與淺色、預設與最大字級,
    /// 剪貼簿有圖片時面板都要有「貼上」,而且都要存在。
    @MainActor
    func testPasteButtonStaysVisibleInEveryAppearance() {
        Self.putImageOnPasteboard()
        let cases: [(name: String, arguments: [String], size: String?)] = [
            ("淺色", ["-AppleInterfaceStyle", "Light"], nil),
            ("深色", ["-AppleInterfaceStyle", "Dark"], nil),
            ("深色 XXXL", ["-AppleInterfaceStyle", "Dark"], "UICTContentSizeCategoryXXXL"),
            ("淺色 AX5", ["-AppleInterfaceStyle", "Light"], "UICTContentSizeCategoryAccessibilityXXXL"),
        ]
        for item in cases {
            let app = XCUIApplication.launchUITestingConversation(
                paneID: "w1:p1", flags: [.uiTestingRecentPhotos], arguments: item.arguments, contentSize: item.size)
            app.element("composer.attach").tap()
            let paste = app.element("attach.paste")
            XCTAssertTrue(paste.waitUntilExists(timeout: 5), "\(item.name):附加面板沒有「貼上」")
            XCTAssertTrue(paste.isHittable, "\(item.name):「貼上」存在但點不到(系統把它藏起來了)")
            var (low, high) = (0.0, 0.0)
            _ = UITestWait.until(timeout: 5) {
                (low, high) = Self.luminanceRange(of: paste.screenshot().image)
                return high - low > 0.15
            }
            XCTAssertGreaterThan(high - low, 0.15, "\(item.name):「貼上」畫面是一片空白(系統沒畫出按鈕),明暗差 \(high - low)")
            app.terminate()
        }
    }

    /// 剪貼簿沒有可貼的內容時,系統的 `PasteButton` 自己改畫成較小較暗的空圓(#1503):
    /// 深色下貼上鈕要與其他附件按鈕同尺寸、圖示仍看得到。
    @MainActor
    func testPasteButtonMatchesOtherActionsWhenClipboardIsEmpty() {
        UIPasteboard.general.items = []
        let app = XCUIApplication.launchUITestingConversation(
            paneID: "w1:p1", flags: [.uiTestingRecentPhotos], arguments: ["-AppleInterfaceStyle", "Dark"])
        app.element("composer.attach").tap()
        let paste = app.element("attach.paste")
        XCTAssertTrue(paste.waitUntilExists(timeout: 5), "附加面板沒有「貼上」")
        let files = app.element("attach.files")
        XCTAssertTrue(files.exists)
        // 其他按鈕的圓角方塊是正方形(欄寬不足時一起縮);貼上鈕要和「檔案」一樣寬、而且是正方形。
        XCTAssertEqual(paste.frame.width, files.frame.width, accuracy: 1, "貼上鈕寬 \(paste.frame.width),與其他按鈕(\(files.frame.width))不同")
        XCTAssertEqual(paste.frame.height, paste.frame.width, accuracy: 1, "貼上鈕不是正方形:\(paste.frame)")
        var (low, high) = (0.0, 0.0)
        _ = UITestWait.until(timeout: 5) {
            (low, high) = Self.luminanceRange(of: paste.screenshot().image)
            return high - low > 0.15
        }
        XCTAssertGreaterThan(high - low, 0.15, "貼上鈕看不到圖示(明暗差 \(high - low))")
    }

    /// 圖片中央區域最暗與最亮像素的亮度(0…1),用來判斷按鈕真的畫出圖示,而不是一片空白。
    private static func luminanceRange(of image: UIImage) -> (Double, Double) {
        guard let cg = image.cgImage else { return (0, 0) }
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var low = 1.0, high = 0.0
        // 只量中間 50%(圖示所在);四周是底色與圓角,量進去會讓「圖示不見」也過關。
        for y in (height / 4)..<(height * 3 / 4) {
            for x in (width / 4)..<(width * 3 / 4) {
            let index = (y * width + x) * 4
            let value = (0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])) / 255
            low = min(low, value)
            high = max(high, value)
            }
        }
        return (low, high)
    }

    /// 「＋」念「附加」、至少 44pt;點了升起面板:最近的照片(替身)、所有照片、檔案、貼上(#352)。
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
        for id in ["attach.photos", "attach.files", "attach.paste"] {
            XCTAssertTrue(app.element(id).exists, "面板沒有 \(id)")
        }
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
