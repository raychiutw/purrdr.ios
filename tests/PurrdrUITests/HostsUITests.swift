import XCTest

/// 設定 tab 的主機清單、單台主機詳細頁與主機編輯(UI 測試只用 Demo 主機，不連網路);新增主機的流程在 `AddHostGuideUITests`。
final class HostsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    @MainActor
    private func openHosts(_ app: XCUIApplication) {
        app.openHostDetail()
    }

    /// 打開已存主機的「連線設定」,點位址欄叫出鍵盤(`edits` 為真時再改位址),按左上角返回(#333:不能閃退)。
    /// 沒改動時直接返回;改了位址時先出現放棄確認,確認後回到主機首頁。
    @MainActor
    private func cancelEditingWithKeyboardUp(_ app: XCUIApplication, edits: Bool, label: String) {
        XCTAssertTrue(app.overviewRow("hosts.connection").waitUntilExists(timeout: 5))
        app.openConnectionSettings()
        let address = app.textFields["hostEditor.address"]
        XCTAssertTrue(app.scrollIntoView(address, search: .down, timeout: 5), "連線設定沒有位址欄")
        XCTAssertTrue(app.focusTextField(address), "位址欄沒有取得焦點")
        XCTAssertTrue(app.waitForKeyboard(), "沒有叫出鍵盤")
        if edits { address.typeEnglish("2") }

        // 連線設定是推入頁(#1375):左上是系統返回鈕,沒有另外的 Cancel 或關閉鈕。
        XCTAssertFalse(app.navigationBars.buttons["Cancel"].exists, "連線設定不該有 Cancel")
        app.goBackOnePage()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 3), "返回後 app 不在前景(閃退) \(label) edits=\(edits)")
        if edits {
            let discard = app.buttons["Discard Changes"].firstMatch
            let discardZh = app.buttons["放棄變更"].firstMatch
            XCTAssertTrue(UITestWait.until(timeout: 5) { discard.exists || discardZh.exists }, "沒有放棄確認")
            (discard.exists ? discard : discardZh).tap()
        }
        XCTAssertTrue(app.navigationBars["Connection Methods"].waitUntilExists(timeout: 5), "沒有回到連線方式頁")
        app.goBackOnePage()
        XCTAssertTrue(app.overviewRow("hosts.connection").waitUntilExists(timeout: 5), "沒有回到主機首頁")
        XCTAssertEqual(app.state, .runningForeground)
        // 頁面收起時鍵盤還在往下收:等它收完再做下一件事(否則下一次找元素時鍵盤正好消失,查詢會失敗)。
        XCTAssertTrue(app.waitForKeyboardToHide(timeout: 5), "離開連線設定後鍵盤沒有收起")
    }

    /// 連線設定、取消、名稱與圖示(首頁直接改)、刪除與匯入:從首頁開始(#742)。
    @MainActor
    func testSeededHostConnectionShareRemoveAndImport() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .uiTestingAnimationReport])
        openHosts(app)

        step("開連線設定") {
            app.openConnectionSettings()
            // 編輯既有的一組:沒有連線方式三選一(#1375);左上只有系統返回鈕,沒有「⋯」選單。
            for raw in ["tailscaleSSH", "openSSH", "https"] {
                XCTAssertFalse(app.descendants(matching: .any)["hostEditor.method.\(raw)"].firstMatch.exists, "編輯單組連線不該列連線方式 \(raw)")
            }
            XCTAssertFalse(app.textFields["hostEditor.name"].exists, "連線設定不該有名稱欄(名稱在首頁)")
            XCTAssertFalse(app.buttons["connections.detail.menu"].exists, "連線設定左上不該有「⋯」選單")
            XCTAssertFalse(app.buttons["hostEditor.close"].exists, "連線設定是推入頁,沒有關閉鈕")
            XCTAssertTrue(app.buttons["hostEditor.save"].exists, "連線設定右上是儲存")
            app.goBackOnePage()
            XCTAssertTrue(app.navigationBars["Connection Methods"].waitUntilExists(timeout: 5), "返回後沒有回到連線方式頁")
            app.goBackOnePage()
        }

        // 診斷元素要在:卡住時才有東西可印(#1713)。
        XCTAssertTrue(app.otherElements["testing.animations"].firstMatch.exists, "沒有動畫診斷元素")
        // 正常狀態的對照:卡住時印出的清單和這份一樣,就不是殘留動畫造成的。
        app.printRemainingAnimations(label: "baseline")

        step("取消編輯:沒改動與改了位址") {
            cancelEditingWithKeyboardUp(app, edits: false, label: "en")
            cancelEditingWithKeyboardUp(app, edits: true, label: "en")
        }

        // 名稱與外觀頁的圖示欄位：11 種加「無」;改了立刻存起來(不必重新測試連線)。
        step("名稱與外觀頁改圖示") {
            let nameAndAppearance = app.element("hosts.nameAndAppearance")
            XCTAssertTrue(app.scrollIntoView(nameAndAppearance, search: .down, limit: 10, timeout: 5), "主機頁沒有名稱與外觀")
            nameAndAppearance.tap()
            let desktop = app.buttons["hostEditor.icon.desktop"]
            XCTAssertTrue(app.scrollIntoView(desktop, search: .down, limit: 8, timeout: 5))
            XCTAssertTrue(desktop.isSelected, "沒選過圖示的主機是桌機")
            for raw in ["laptop", "macMini", "rack", "pc", "display", "board", "console", "home", "cloud", "terminal", "none"] {
                XCTAssertTrue(app.buttons["hostEditor.icon.\(raw)"].exists || app.scrollIntoView(app.buttons["hostEditor.icon.\(raw)"], search: .down, timeout: 2), raw)
            }
            let board = app.buttons["hostEditor.icon.board"]
            XCTAssertTrue(app.scrollIntoView(board, search: .both, timeout: 3))
            board.tap()
            XCTAssertTrue(board.isSelected)
            XCTAssertFalse(desktop.isSelected)
            app.goBackOnePage()
        }

        // 名稱在名稱與外觀頁改,不必重新測試連線;頂列的主機選單換成新名稱。
        step("名稱與外觀頁改名") {
            let nameRow = app.element("hosts.nameAndAppearance")
            XCTAssertTrue(app.scrollIntoView(nameRow, search: .up, limit: 10, timeout: 5), "主機頁沒有名稱列")
            nameRow.tap()
            let name = app.textFields["hosts.name"]
            XCTAssertTrue(name.waitUntilExists(timeout: 5), "沒有開出名稱編輯頁")
            XCTAssertTrue(app.focusTextField(name), "名稱欄沒有取得焦點")
            name.typeEnglish(String(repeating: XCUIKeyboardKey.delete.rawValue, count: ((name.value as? String) ?? "").count))
            name.typeEnglish("Office Mac")
            app.keyboards.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Office Mac"].waitUntilExists(timeout: 10), "詳細頁的標題沒有換成新名稱")
        }

        // 移除主機:先確認(HIG Alerts),取消就不移除;確認後沒有主機可看(不會自動出現範例主機,#741)。
        step("移除主機先確認") {
            app.overviewRow("hosts.delete").tap()
            let confirm = app.buttons["hosts.delete.confirm"].firstMatch
            XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "移除主機要先確認")
            XCTAssertFalse(app.alerts.firstMatch.exists, "移除主機的確認是底部選項,不是中央對話框")
            XCTAssertTrue(app.sheets.firstMatch.exists, "移除主機沒有出現 action sheet")
            app.otherElements["PopoverDismissRegion"].firstMatch.tap()
            XCTAssertTrue(confirm.waitUntilGone(timeout: 5))
            XCTAssertTrue(app.overviewRow("hosts.connection").exists, "取消後主機還在")

            app.overviewRow("hosts.delete").tap()
            XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "移除主機要先確認")
            confirm.tap()
            XCTAssertTrue(app.element("hosts.noHost").waitUntilExists(timeout: 5), "移除最後一台後主機 tab 沒有回到沒有主機的空狀態")
            XCTAssertFalse(app.buttons["hosts.connection"].exists)
            XCTAssertFalse(app.buttons["hosts.demo.remove"].exists, "不該自動出現範例主機")
        }

        // 帶中繼欄位的配對 QR code:不落到 HTTPS 頁、不消耗配對碼;這個組合沒有中繼執行設定時說明原因並給出路(#1045、#1098)。
        step("中繼 QR 在沒有中繼設定的組合顯示說明頁") {
            let hash = String(repeating: "a", count: 64)
            let fingerprint = String(repeating: "b", count: 64)
            let appKey = String(repeating: "e", count: 64)
            app.open(URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net%3A8443&code=K7QM-2XPA&relay_key_hash=\(hash)&host_fingerprint=\(fingerprint)&relay_url=https%3A%2F%2Frelay.example.test&pairing_app_key=\(appKey)")!)
            XCTAssertTrue(app.element("relayImport.blocked").waitUntilExists(timeout: 15), "沒有顯示中繼配對的說明頁\n\(app.debugDescription)")
            XCTAssertFalse(app.buttons["relayImport.signIn"].exists, "中繼不需要登入,說明頁不該要求登入")
            XCTAssertFalse(app.buttons["guide.confirmTest"].exists, "不該落到 HTTPS 的測試連線頁")
            app.buttons["relayImport.otherMethods"].tap()
            XCTAssertTrue(app.buttons["guide.option.macOS"].waitUntilExists(timeout: 5), "「改用 HTTPS 或 SSH 配對」沒有開出新增主機引導")
        }
    }

    /// 設定 tab(#851):根頁列出所有主機,點一列推入詳細頁(標題是主機名稱)、返回回到根頁;沒有頭像與電腦圖示選單。
    /// 最後切到聊天 tab,`purrdr://settings/host/<id>` 切回設定 tab 並直接開那台主機的詳細頁。
    @MainActor
    func testSettingsRootListsHostsAndPushesDetail() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .seedUnreachableHost])
        app.openSettingsTab()

        XCTAssertTrue(app.topBarTitle("Settings").waitUntilExists(timeout: 10), "設定根頁沒有大標題")
        XCTAssertTrue(app.settingsHostRow("Studio Mac").waitUntilExists(timeout: 10), "根頁沒有 Studio Mac")
        XCTAssertTrue(app.settingsHostRow("Build Box").exists, "根頁沒有 Build Box")
        XCTAssertTrue(app.buttons["settings.addHostRow"].exists, "主機清單最後沒有「新增主機」列")
        XCTAssertFalse(app.buttons["toolbar.account"].exists, "設定 tab 不放帳號鈕")
        XCTAssertTrue(app.buttons["settings.accountCard"].exists, "設定根頁最上面沒有帳號卡(#852)")
        XCTAssertFalse(app.buttons["hosts.host"].exists, "設定 tab 不放電腦圖示主機選單")

        app.settingsHostRow("Studio Mac").tap()
        XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "沒有推入主機詳細頁")
        XCTAssertTrue(app.navigationBars["Studio Mac"].exists, "詳細頁的標題不是主機名稱")
        XCTAssertTrue(app.tabBars.firstMatch.exists, "詳細頁沒有保留 tab bar")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["hosts.add"].waitUntilExists(timeout: 5), "返回後沒有回到設定根頁")
        XCTAssertTrue(app.settingsHostRow("Build Box").exists)

        app.openTab(.chats)
        XCTAssertTrue(app.chatListReady.waitUntilExists(timeout: 15))
        XCTAssertFalse(app.element("hosts.status").exists, "聊天 tab 不該看得到主機詳細頁")
        // 送到前景中的 app(不重新啟動);系統的「Open」確認不一定出現。
        XCUIDevice.shared.system.open(URL(string: "purrdr://settings/host/\(PushSettingsUITests.seededHost)")!)
        let confirm = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Open"]
        _ = UITestWait.until(timeout: 10) { confirm.existsWithoutIdle || app.element("hosts.status").existsWithoutIdle }
        if confirm.exists { confirm.tap() }

        XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "深層連結沒有開到主機詳細頁")
        XCTAssertTrue(app.navigationBars["Studio Mac"].exists, "詳細頁的標題不是主機名稱")
    }

    /// 主機詳細頁的狀態卡:展開「查看原因」後,裡面的「詳細資訊」要點得開、顯示原始原因(實機曾點不開:巢狀 DisclosureGroup)。
    /// 接著在同一台主機的連線設定測試連線(#898):顯示 headline、分段與下一步,原始原因收在「Details」。
    @MainActor
    func testOfflineStatusCardDetailsExpandInsideFindOutWhy() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .seedUnreachableHost])
        app.openHostDetail("Build Box")
        // 「找出原因」在連線方式頁(#1492)。
        let connection = app.overviewRow("hosts.connection")
        XCTAssertTrue(connection.waitUntilExists(timeout: 15), "連不上的主機沒有連線方式列")
        connection.tap()

        let why = app.descendants(matching: .any)["connections.attention.diagnosisToggle"].firstMatch
        XCTAssertTrue(why.waitUntilExists(timeout: 15), "連不上的主機沒有「查看原因」")
        why.tap()
        let details = app.descendants(matching: .any)["hostOverview.detailsToggle"].firstMatch
        app.scrollIntoView(details, timeout: 5)
        XCTAssertTrue(details.waitUntilExists(timeout: 5), "展開「查看原因」後沒有「詳細資訊」")
        details.tap()

        XCTAssertTrue(app.descendants(matching: .any)["hostOverview.details"].firstMatch.waitUntilExists(timeout: 5), "點了「詳細資訊」沒有展開原始原因")

        // 分段連線診斷:回主機頁,開連線設定測試連線。
        app.goBackOnePage()
        app.openConnectionSettings()

        let test = app.buttons["Test Connection"].firstMatch
        app.scrollIntoView(test, timeout: 5)
        test.tap()

        let result = app.descendants(matching: .any)["hostEditor.result"].firstMatch
        XCTAssertTrue(result.waitUntilExists(timeout: 20), "沒有連線結果")
        app.scrollIntoView(result, search: .down, timeout: 5)
        XCTAssertTrue(app.staticTexts["Can’t reach the host"].firstMatch.exists, "headline 不是白話的連不到")
        let segments = app.descendants(matching: .any)["hostEditor.diagnosis.segments"].firstMatch
        XCTAssertTrue(segments.waitUntilExists(timeout: 5), "沒有分段狀態")
        XCTAssertFalse(app.descendants(matching: .any)["hostEditor.details"].firstMatch.exists, "進階資訊應預設收合")

        let editorDetails = app.descendants(matching: .any)["hostEditor.detailsToggle"].firstMatch
        app.scrollIntoView(editorDetails, search: .down, timeout: 5)
        editorDetails.tap()
        let raw = app.descendants(matching: .any).containing(NSPredicate(format: "label CONTAINS 'timedOut' OR value CONTAINS 'timedOut'")).firstMatch
        XCTAssertTrue(raw.waitUntilExists(timeout: 5), "展開後沒有原始原因")
    }
}

extension XCUIElement {
    /// 清掉文字欄位原本的內容再輸入。
    @MainActor
    func clearAndType(_ text: String) {
        tap()
        if let value = value as? String, !value.isEmpty {
            typeEnglish(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        typeEnglish(text)
    }
}

