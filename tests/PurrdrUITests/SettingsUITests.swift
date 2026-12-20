import UIKit
import XCTest

/// 設定 tab 的一般設定分類子頁(#32、#246、#853):外觀、App 鎖、
/// 支援(評分、診斷資訊)、關於(版本、隱私權政策);會員與 Purrdr Plus 不在這裡(在帳號頁);繁體中文介面。
final class SettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 「Copy Diagnostics」會寫入全域剪貼簿,測完清掉,不影響之後的測試。
    override func tearDown() {
        UIPasteboard.general.items = []
    }

    /// 設定的內容(#32、#246、#274、#276、#853):根頁列出一般設定分類與支援、關於,即時動態、支援、關於各一頁短頁,外觀與 App 鎖是根頁的就地控制項(#1266);
    /// 外觀下的「自動」、支援頁的隱私揭露是例外;主機設定與會員不在這裡。
    /// 一次啟動由上而下檢查(#372:原本四個測試各啟動一次);啟動本身就是深層連結 `purrdr://settings` 的冷啟動
    /// (沒有先啟動再開連結:冷啟動要直接切到設定 tab,#852),不進帳號頁,直接逐頁檢查。
    @MainActor
    func testSettingsDeepLinkFromColdLaunchThenSectionsCopyDiagnosticsAppearanceAndAppLock() {
        let app = XCUIApplication.uiTesting()
        app.terminate()
        app.open(URL(string: "purrdr://settings")!)
        XCTAssertTrue(app.buttons["settings.accountCard"].firstMatch.waitUntilExists(timeout: 15), "深層連結沒有切到設定 tab")
        XCTAssertFalse(app.switches["settings.hostTheme"].exists, "設定不該有主機主題")
        XCTAssertFalse(app.element("settings.member").exists, "設定不該有會員")
        XCTAssertFalse(app.element("settings.hostSync").exists, "設定不該有主機同步")
        for page in ["liveActivity", "support", "about"] {
            let row = app.buttons["settings.nav.\(page)"].firstMatch
            app.scrollIntoView(row, search: .both)
            XCTAssertTrue(row.exists, "設定根頁沒有 \(page) 這一列")
        }

        // 即時動態(#987):一列狀態加「重新顯示」。這個啟動沒有登入帳號,狀態是「登入後才能使用」、按鈕停用;其餘狀態的規則由 model 單元測試守,系統未允許見 `testLiveActivitySystemDisabledShowsSteps`。
        app.openSettingsPage("liveActivity")
        XCTAssertTrue(app.element("settings.liveActivity.status").waitUntilExists(timeout: 5), "即時動態沒有狀態列")
        let showAgain = app.buttons["settings.liveActivity.showAgain"].firstMatch
        XCTAssertTrue(showAgain.waitUntilExists(timeout: 5), "即時動態沒有「重新顯示」")
        let statusLabel = app.element("settings.liveActivity.status").label
        XCTAssertTrue(statusLabel.contains("Sign in to use this"), "沒登入時狀態要說明:\(statusLabel)")
        XCTAssertFalse(showAgain.isEnabled, "沒登入時「重新顯示」要停用")
        app.buttons["BackButton"].firstMatch.tap()

        // 聊天與輸入頁、Return 送出、觸覺、送出可撤回已拔除(#1341)。
        for identifier in ["settings.nav.chatAndInput", "settings.returnSends", "settings.haptics", "settings.undoSend"] {
            XCTAssertFalse(app.element(identifier).exists, "設定不該再有 \(identifier)")
        }
        XCTAssertFalse(app.element("settings.dataUsage").exists, "數據用量已移到流量 tab")

        // 支援:評分、支援、複製診斷資訊與隱私揭露。
        app.openSettingsPage("support")
        for identifier in ["settings.rate", "settings.support"] {
            let entry = app.element(identifier)
            app.scrollIntoView(entry, search: .down)
            XCTAssertTrue(entry.waitUntilExists(timeout: 5), "支援頁沒有 \(identifier)")
        }
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Diagnostics include")).firstMatch
        app.scrollIntoView(paragraph, search: .down)
        XCTAssertTrue(paragraph.exists, "支援頁要保留診斷資訊的隱私揭露")
        // 複製診斷資訊:按下後鈕的文字變「Copied」。
        let copy = app.buttons["settings.copyDiagnostics"]
        app.scrollIntoView(copy, search: .down)
        XCTAssertEqual(copy.label, "Copy Diagnostics")
        copy.tap()
        XCTAssertTrue(copy.wait(for: NSPredicate(format: "label == %@", "Copied"), timeout: 5), "等待的條件沒有成立")

        // 關於:版本與隱私權政策。
        app.openSettingsPage("about")
        // herdr 版本只在主機頁逐台顯示(#419),設定不再有。
        XCTAssertFalse(app.element("settings.herdrVersion").exists, "設定不該顯示 herdr 版本")
        XCTAssertFalse(app.staticTexts["herdr on Host"].exists)
        XCTAssertTrue(app.element("settings.version").waitUntilExists(timeout: 5))
        XCTAssertTrue(app.element("settings.privacy").exists)
        // 第三方授權:第 3 層清單,授權全文開 sheet(設定最多 3 層,#1272),關閉後回到清單。
        let licenses = app.element("settings.licenses")
        XCTAssertTrue(app.scrollIntoView(licenses, search: .down, timeout: 5), "關於頁沒有第三方授權")
        licenses.tap()
        XCTAssertTrue(app.element("licenses.list").waitUntilExists(timeout: 5), "沒有開出第三方授權清單")
        let firstLicense = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "licenses.row.")).firstMatch
        XCTAssertTrue(firstLicense.waitUntilExists(timeout: 5), "授權清單沒有任何套件")
        firstLicense.tap()
        let done = app.buttons["licenses.detail.done"]
        XCTAssertTrue(done.waitUntilExists(timeout: 5), "授權全文沒有開成 sheet")
        done.tap()
        XCTAssertTrue(app.element("licenses.list").waitUntilExists(timeout: 5), "關閉授權全文後沒回到清單")
        app.buttons["BackButton"].firstMatch.tap()

        // 外觀即時生效(#322、#1266):設定根頁的就地勾選列,不推頁;選了之後頁面本身立刻變深或變淺,切回自動回到系統的深淺色。
        // 以頁面截圖的平均亮度判斷(accessibility 樹看不到深淺色)。`-uiTesting` 每次啟動都清掉偏好,最後切回自動只是為了驗證它。
        app.buttons["BackButton"].firstMatch.tap()
        app.openSettingsTab()
        let automatic = app.buttons["Automatic"].firstMatch
        app.scrollIntoView(automatic, search: .both)
        XCTAssertTrue(automatic.waitUntilExists(timeout: 5), "設定根頁沒有外觀的勾選列")
        XCTAssertFalse(app.buttons["settings.nav.appearance"].exists, "外觀不再是推頁的列")
        let sheet = app.windows.firstMatch
        let system = luminance(of: sheet)
        func choose(_ name: String) {
            let row = app.buttons[name].firstMatch
            app.scrollIntoView(row, search: .both)
            row.tap()
        }

        choose("Dark")
        XCTAssertTrue(waitForLuminance(of: sheet) { $0 < 0.3 }, "選深色後設定頁不是深色(亮度 \(luminance(of: sheet)))")
        choose("Light")
        XCTAssertTrue(waitForLuminance(of: sheet) { $0 > 0.7 }, "選淺色後設定頁不是淺色(亮度 \(luminance(of: sheet)))")
        choose("Dark")
        XCTAssertTrue(waitForLuminance(of: sheet) { $0 < 0.3 }, "再選深色後設定頁不是深色(亮度 \(luminance(of: sheet)))")
        choose("Automatic")
        XCTAssertTrue(
            waitForLuminance(of: sheet) { abs($0 - system) < 0.1 },
            "切回自動後設定頁沒有回到系統的深淺色(亮度 \(luminance(of: sheet)),系統 \(system))")

        // 終端機配色(#1506):設定根頁的就地勾選列,預設是「Default」,選了立刻勾上、不推頁。套用到畫面的值由單元測試守(`SettingsModelTests`)。
        let dracula = app.buttons["Dracula"].firstMatch
        app.scrollIntoView(dracula, search: .both)
        XCTAssertTrue(dracula.waitUntilExists(timeout: 5), "設定根頁沒有終端機配色的勾選列")
        XCTAssertFalse(dracula.isSelected, "終端機配色預設不該是 Dracula")
        dracula.tap()
        XCTAssertTrue(dracula.wait(for: NSPredicate(format: "isSelected == true"), timeout: 5), "選了 Dracula 沒有勾上")

        // App 鎖(#284、#1266):設定根頁的就地開關;預設關閉;開啟時先驗證，在前景開啟不會馬上鎖住。
        let lock = app.switches["settings.appLock"]
        app.scrollIntoView(lock, search: .both)
        XCTAssertTrue(lock.waitUntilExists(timeout: 5), "設定根頁沒有 App 鎖開關")
        XCTAssertEqual(lock.label, "Require Face ID")
        XCTAssertEqual(lock.value as? String, "0", "App 鎖預設應關閉")
        XCTAssertFalse(app.descendants(matching: .any)["settings.appLock.footer"].exists, "能用時不放功能說明(#276)")
        lock.switches.firstMatch.tap()
        XCTAssertTrue(lock.wait(for: NSPredicate(format: "value == '1'"), timeout: 5), "App 鎖沒有開啟")
        XCTAssertFalse(app.staticTexts["appLock.title"].exists, "在前景開啟不該馬上鎖住")

        // 淺色配色加深色 App 外觀(#1506):終端機的頂列(導覽列)要跟配色走成淺色,不是深色外觀下的白字配淺底。
        // 這一列常停在頂端的導覽區底下(frame.minY 約 3):`isHittable` 為真、點下去卻落在頂列區沒選到(實測 App 鎖開啟後的捲動位置會這樣),
        // 所以點之前先確認它離頂端夠遠,不夠就往下拉。與 App 鎖或視窗外觀無關(App 鎖的視窗沒有擋住,選取在列離開頂端後正常)。
        let darkRow = app.buttons["Dark"].firstMatch
        app.scrollIntoView(darkRow, search: .both)
        for _ in 0..<3 where darkRow.frame.minY < 140 { app.swipeDown() }
        darkRow.tap()
        XCTAssertTrue(app.buttons["Dark"].firstMatch.wait(for: NSPredicate(format: "isSelected == true"), timeout: 5), "App 外觀沒有選到深色")
        let solarizedLight = app.buttons["Solarized Light"].firstMatch
        app.scrollIntoView(solarizedLight, search: .both)
        solarizedLight.tap()
        XCTAssertTrue(solarizedLight.wait(for: NSPredicate(format: "isSelected == true"), timeout: 5), "選了 Solarized Light 沒有勾上")
        app.openTab(.chats)
        app.openConversation(paneID: "w1:p1")
        app.openConversationTerminal()
        let screen = app.descendants(matching: .any)["terminal.screen"].firstMatch
        XCTAssertTrue(screen.waitUntilExists(timeout: 10), "沒有打開終端機")
        XCTAssertTrue(waitForLuminance(of: screen) { $0 > 0.7 }, "Solarized Light 的終端機背景不是淺色(亮度 \(luminance(of: screen)))")
        // 頂列:導覽列(含系統返回鈕)的背景是淺色,深色外觀下也一樣;深色導覽列加淺色終端機會讓按鈕與底色反差過低。
        // 量法:返回鈕截圖裡最暗的點——淺色導覽列下圖示是深色(最暗點很暗);若導覽列還是深色外觀,圖示是白色、整顆鈕都亮。
        let back = app.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.waitUntilExists(timeout: 5), "終端機頂列沒有返回鈕")
        let darkest = darkestLuminance(of: back)
        XCTAssertLessThan(darkest, 0.45, "淺色配色時終端機頂列的返回鈕不是深色圖示(最暗亮度 \(darkest)),頂列仍是深色外觀")
    }

    /// 系統設定關掉即時動態(`-uiTestingLiveActivityOff`)時:狀態說明、兩步說明、「打開設定」與停用的「重新顯示」(#987)。
    @MainActor
    func testLiveActivitySystemDisabledShowsSteps() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingMember, .uiTestingLiveActivityOff])
        app.openSettingsPage("liveActivity")
        XCTAssertTrue(app.element("settings.liveActivity.status").waitUntilExists(timeout: 5), "即時動態沒有狀態列")
        XCTAssertTrue(app.element("settings.liveActivity.status").label.contains("Off in Settings"), "系統關掉時狀態要說明")
        XCTAssertTrue(app.element("settings.liveActivity.steps").waitUntilExists(timeout: 5), "系統關掉時要顯示兩步說明")
        XCTAssertTrue(app.buttons["settings.liveActivity.openSettings"].firstMatch.exists, "沒有「打開設定」")
        XCTAssertFalse(app.buttons["settings.liveActivity.showAgain"].firstMatch.isEnabled, "系統關掉時「重新顯示」要停用")
    }

    /// String Catalog 真的套用到 package 裡的畫面(畫面字串在 PurrdrFeatures,catalog 在 app)。
    @MainActor
    func testTraditionalChineseInterface() {
        let app = XCUIApplication.launchUITesting(arguments: ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"])

        // 聊天頂列:新增聊天鈕在(搜尋欄 placeholder 的繁中由 StringCatalogTests 與 `scripts/strings.sh check` 守,不必往下拉出搜尋欄)。
        XCTAssertTrue(app.chatListReady.waitUntilExists(timeout: 10), "沒有看到列表")
        app.openSettingsPage("support")
        let rate = app.buttons["為 Purrdr 評分"]
        app.scrollIntoView(rate, search: .down)
        XCTAssertTrue(rate.waitUntilExists(timeout: 5), "沒有「為 Purrdr 評分」")
        XCTAssertFalse(app.buttons["sheet.close"].exists, "設定是 tab,沒有關閉鈕")
    }

    // MARK: - 輔助

    /// 元素截圖裡最暗的點的亮度(0 黑～1 白):縮成 24×24 取最小,用來分辨「深色圖示在淺底」與「白色圖示在淺底」。
    @MainActor
    private func darkestLuminance(of element: XCUIElement) -> Double {
        guard let image = element.screenshot().image.cgImage else { return -1 }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return -1 }
        var darkest = 1.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let value = (0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])) / 255
            darkest = min(darkest, value)
        }
        return darkest
    }

    /// 元素截圖的平均亮度(0 黑～1 白)。
    @MainActor
    private func luminance(of element: XCUIElement) -> Double {
        guard let image = element.screenshot().image.cgImage else { return -1 }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return -1 }
        return (0.2126 * Double(pixel[0]) + 0.7152 * Double(pixel[1]) + 0.0722 * Double(pixel[2])) / 255
    }

    /// 深淺色切換有動畫：等亮度符合條件(最多約 3 秒)。
    @MainActor
    private func waitForLuminance(of element: XCUIElement, _ condition: (Double) -> Bool) -> Bool {
        for _ in 0..<10 {
            if condition(luminance(of: element)) { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

}
