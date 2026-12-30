import UIKit
import XCTest

/// 主機 tab 的登入 Shell 與檔案 tab(行為規格 F13):Demo 主機的回顯 shell 與記憶體裡的資料夾。
final class HostToolsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func openMenuItem(_ id: String, in app: XCUIApplication) {
        switch id {
        case "menu.files":
            app.openTab(.files)
        case "menu.newChat":
            app.openNewChat()
        default:
            // 登入 Shell 在主機詳細頁(設定 tab → 主機)。
            app.openHostDetail("Studio Mac")
            let item = app.overviewRow("hosts.tool.loginShell")
            XCTAssertTrue(item.exists, "主機詳細頁沒有登入 Shell")
            item.tap()
        }
    }

    // MARK: - 主機挑選鈕(#245)

    /// 登入 Shell 先開在選取中主機;標題列可換主機，不改選取中主機;下次打開選回同一台，檔案各記各的;最後檔案頁走兩層與麵包屑(同一次啟動,原本 3 個測試合併)。
    @MainActor
    func testLoginShellOpensOnSelectedHostPicksHostAndRemembersItThenFilesBrowseFolders() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .seedUnreachableHost, .seedUnpairedHTTPSHost, .uiTestingSimulatedFileUpload])
        // 兩台已存主機時預設選取依名稱排第一的 Build Box(連不上):先把選取中主機設成 Studio Mac。
        app.selectHostOnFilesTab("Studio Mac")
        openMenuItem("menu.loginShell", in: app)

        // 已存主機的通道是 Demo 主機,回顯 shell(範例主機自己的入口見 testDemoHostKeepsLoginShell):
        // 從 Studio Mac 的詳細頁進來,開在 Studio Mac。
        let screen = app.descendants(matching: .any)["terminal.screen"].firstMatch
        XCTAssertTrue(screen.waitUntilExists(timeout: 10), "沒有打開登入 Shell")
        screen.expectValue(containing: "demo@purrdr ~ %")
        XCTAssertTrue(app.waitForTerminalHeader(containing: "Connected", timeout: 10), "狀態不對:\(app.terminalHeader)")
        XCTAssertTrue(app.terminalHeader.contains("Studio Mac"), "標題不是主機名稱:\(app.terminalHeader)")

        // 進入時不升起鍵盤(#918),點終端機才取得焦點;鍵盤輸入直接寫進 PTY(Demo 的 shell 會回顯)。
        XCTAssertFalse(app.keyboards.firstMatch.exists, "進入登入 Shell 時不該升起鍵盤")
        screen.tap()
        XCTAssertTrue(app.waitForKeyboard(timeout: 5), "點終端機後沒有升起鍵盤")
        app.typeEnglish("ls")
        screen.expectValue(containing: "demo@purrdr ~ % ls")
        XCTAssertTrue(app.buttons["terminal.key.esc"].firstMatch.isHittable, "按鍵列沒有出現")
        // 登入 Shell 的按鍵列常駐、排進版面(#991):不蓋住游標那一列(輸出在按鍵列上緣之上)。
        let barTop = app.buttons["terminal.key.esc"].firstMatch.frame.minY
        XCTAssertLessThanOrEqual(screen.frame.maxY, barTop + 1, "登入 Shell 的終端機畫面被按鍵列蓋住")
        // 字級「Aa」與同一組的電腦圖示是同一種系統工具列按鈕:高度一致(#991)。
        let aa = app.buttons["terminal.fontSize"].firstMatch
        XCTAssertTrue(aa.exists, "沒有字級按鈕")
        // 畫面上顯示的是文字「Aa」(不是圖示),VoiceOver 念 Text Size。
        XCTAssertEqual(aa.label, "Text Size")
        XCTAssertEqual(aa.frame.height, app.buttons["loginShell.host"].firstMatch.frame.height, accuracy: 2, "「Aa」與其他頂列按鈕尺寸不同")
        // 按鍵列常駐(#991):收起鍵盤後登入 Shell 的按鍵列仍在版面裡、最右邊是鍵盤鈕,終端機畫面不被它蓋住。
        let keyboardButton = app.buttons["terminal.key.keyboard"].firstMatch
        XCTAssertEqual(keyboardButton.label, "Hide Keyboard")
        keyboardButton.tap()
        XCTAssertTrue(app.waitForKeyboardToHide(timeout: 5), "按鍵盤鈕後沒有收起鍵盤")
        XCTAssertEqual(keyboardButton.label, "Show Keyboard")
        XCTAssertTrue(app.buttons["terminal.key.esc"].firstMatch.isHittable, "鍵盤收起後登入 Shell 的按鍵列要常駐")
        XCTAssertTrue(app.buttons["terminal.key.paste"].firstMatch.isHittable)
        XCTAssertGreaterThan(keyboardButton.frame.minX, app.buttons["terminal.key.paste"].firstMatch.frame.minX, "鍵盤鈕要在列尾最右邊")
        XCTAssertLessThanOrEqual(screen.frame.maxY, app.buttons["terminal.key.esc"].firstMatch.frame.minY + 1, "收起鍵盤後終端機畫面被按鍵列蓋住")
        keyboardButton.tap()
        XCTAssertTrue(app.waitForKeyboard(timeout: 5), "再按鍵盤鈕沒有升起鍵盤")

        let picker = app.buttons["loginShell.host"].firstMatch
        XCTAssertTrue(picker.waitUntilExists(timeout: 10), "登入 Shell 沒有主機挑選鈕")
        XCTAssertTrue(picker.label.contains("Studio Mac"), "預設不是進來的那台主機:\(picker.label)")
        picker.tap()
        XCTAssertTrue(app.buttons["Build Box"].firstMatch.waitUntilExists(timeout: 5), "主機選單沒有 Build Box")
        // 登入 Shell 走主機服務(#1071):HTTPS 主機還沒讀到能力時先列出(開啟時才說明有沒有);只有確認缺少 login_shell 或中繼主機才不列。
        XCTAssertTrue(app.buttons["Studio HTTPS"].exists, "還沒讀到能力的 HTTPS 主機應列在登入 Shell 的主機選單")
        app.buttons["Build Box"].firstMatch.tap()

        XCTAssertTrue(app.waitForTerminalHeader(containing: "Build Box", timeout: 10), "沒有換到 Build Box:\(app.terminalHeader)")
        // 登入 Shell 是全螢幕(#1266):用左上「Close」關閉。
        app.buttons["loginShell.close"].firstMatch.tap()

        openMenuItem("menu.loginShell", in: app)
        XCTAssertTrue(app.buttons["loginShell.host"].firstMatch.waitUntilExists(timeout: 10))
        XCTAssertTrue(app.buttons["loginShell.host"].firstMatch.label.contains("Studio Mac"), "從哪台主機的詳細頁進來就開在哪台")
        app.buttons["loginShell.close"].firstMatch.tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitUntilExists(timeout: 5), "離開登入 Shell 後 tab bar 沒有回來")

        // 檔案 tab 跟著選取中主機(Studio Mac),不沿用登入 Shell 的選擇。
        openMenuItem("menu.files", in: app)
        XCTAssertTrue(app.buttons["files.host"].firstMatch.waitUntilExists(timeout: 10), "檔案沒有主機挑選鈕")
        XCTAssertTrue(app.buttons["files.host"].firstMatch.label.contains("Studio Mac"), "檔案不該沿用登入 Shell 的選擇")

        // 檔案頁(#273,原型):資料夾是 push(#620):進兩層、左上「<」返回、麵包屑「~ › ledger」當快速跳層;右上「＋」上傳;路徑列左邊是「上一層」。
        // (Studio Mac 的通道也是 Demo 主機,資料夾相同。)
        let ledger = app.buttons["files.row.ledger"].firstMatch
        XCTAssertTrue(ledger.waitUntilExists(timeout: 10), "沒有列出家目錄")
        XCTAssertTrue(app.descendants(matching: .any)["files.row..zshrc"].firstMatch.exists, "隱藏檔沒有列出")
        XCTAssertEqual(app.topBarTitle("Files").label, "Files", "檔案頁的大標題不是 tab 名稱")
        XCTAssertEqual(app.buttons["files.upload"].firstMatch.label, "Upload File")
        XCTAssertFalse(app.buttons["files.up"].firstMatch.isEnabled, "家目錄是第一層,「上一層」要停用")
        XCTAssertEqual(app.buttons["files.crumb.0"].firstMatch.label, "Home Folder")

        // 進兩層(#620):資料夾是 push,左上「<」回上一層,tab bar 保留,大標題是資料夾名稱。
        ledger.tap()
        XCTAssertTrue(app.descendants(matching: .any)["files.row.export.csv"].firstMatch.waitUntilExists(timeout: 10), "沒有打開資料夾")
        XCTAssertEqual(app.buttons["files.crumb.1"].firstMatch.label, "ledger")
        XCTAssertTrue(app.navigationBars.buttons.element(boundBy: 0).isHittable, "下一層左上沒有返回鈕")
        XCTAssertTrue(app.tabBars.firstMatch.exists, "下一層沒有保留 tab bar")
        XCTAssertTrue(app.navigationBars["ledger"].exists, "下一層的大標題不是資料夾名稱")

        let reports = app.buttons["files.row.reports"].firstMatch
        XCTAssertTrue(reports.waitUntilExists(timeout: 10), "ledger 底下沒有 reports")
        reports.tap()
        XCTAssertTrue(app.descendants(matching: .any)["files.empty"].firstMatch.waitUntilExists(timeout: 10), "空資料夾沒有系統空狀態")
        XCTAssertTrue(app.navigationBars["reports"].exists, "第二層的大標題不是資料夾名稱")

        app.buttons["files.up"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["ledger"].waitUntilExists(timeout: 10), "「上一層」沒有回到 ledger")
        XCTAssertTrue(app.descendants(matching: .any)["files.row.export.csv"].firstMatch.exists)

        // 麵包屑當快速跳層:再進 reports,直接點「~」回到第一層。
        app.buttons["files.row.reports"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["files.empty"].firstMatch.waitUntilExists(timeout: 10))
        app.buttons["files.crumb.0"].firstMatch.tap()
        XCTAssertTrue(app.buttons["files.row.ledger"].firstMatch.waitUntilExists(timeout: 10), "點「~」沒有回到家目錄")
        XCTAssertEqual(app.topBarTitle("Files").label, "Files")

        // 上傳結果顯示在列表上、不彈 alert(#625、#626):`-uiTestingSimulatedFileUpload` 上傳與家目錄已有項目同名的檔案
        // (此時在家目錄)。#783 起主機服務同名自動改名、永不覆寫:存成新名字並在頁內說明;說明可關閉。旗標只改上傳這顆鈕,前面只讀它的 label。
        app.buttons["files.upload"].firstMatch.tap()
        let notice = app.descendants(matching: .any)["files.renamedNotice"].firstMatch
        XCTAssertTrue(notice.waitUntilExists(timeout: 10), "同名上傳沒有顯示改名說明")
        XCTAssertFalse(app.element("files.uploadNotice").exists, "同名上傳不再是失敗(#783 自動改名)")
        XCTAssertTrue(notice.label.contains("README"), "說明沒有指出存成的檔名:\(notice.label)")
        XCTAssertFalse(app.alerts.firstMatch.exists, "上傳結果不該彈 alert")
        app.buttons["Dismiss"].firstMatch.tap()
        XCTAssertTrue(notice.waitUntilGone(timeout: 5), "說明沒有關掉")
    }

    /// 開著資料夾時把這台主機的檔案管理關掉:檔案 tab 退回說明那一頁,不是系統找不到頁面的警告符號。
    @MainActor
    func testTurningOffFileManagementWithAnOpenFolderShowsTheExplanation() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        app.openTab(.files)
        let ledger = app.buttons["files.row.ledger"].firstMatch
        XCTAssertTrue(ledger.waitUntilExists(timeout: 10), "沒有列出家目錄")
        ledger.tap()
        XCTAssertTrue(app.descendants(matching: .any)["files.row.export.csv"].firstMatch.waitUntilExists(timeout: 10), "沒有打開資料夾")

        app.openSettingsTab()
        app.settingsHostRow("Studio Mac").tap()
        let toggle = app.switches["hosts.tool.fileManagement"].firstMatch
        XCTAssertTrue(app.reveal(toggle), "主機頁沒有檔案管理開關")
        toggle.switches.firstMatch.tap()

        app.openTab(.files)
        XCTAssertTrue(app.buttons["files.switchedOff.enable"].firstMatch.waitUntilExists(timeout: 10), "沒有退回說明那一頁\n\(app.debugDescription)")
        XCTAssertFalse(app.images["exclamationmark.triangle.fill"].exists, "出現系統的警告符號")
    }
}
