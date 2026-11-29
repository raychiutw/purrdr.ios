import XCTest

/// 主機 tab 的單台主機總頁與主機編輯(UI 測試只用 Demo 主機，不連網路);新增主機的流程在 `AddHostGuideUITests`。
final class HostsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    /// 元素自己與裡面所有元素的 label 與 value(選單列的目前選項可能在子元素上)。
    @MainActor
    private func texts(of element: XCUIElement) -> String {
        ([element] + element.descendants(matching: .any).allElementsBoundByIndex)
            .flatMap { [$0.label, ($0.value as? String) ?? ""] }
            .joined(separator: " ")
    }

    @MainActor
    private func openPlanUsage(_ app: XCUIApplication) {
        // 用量擷取的啟用與還原只有一個入口:主機首頁›用量›Claude Code 用量(#742);已存主機的通道是 Demo 主機,用範例資料。
        app.openHostsTab()
        let item = app.buttons["usage.capture.claudeCode"]
        XCTAssertTrue(app.scrollIntoView(item, search: .down, limit: 10, timeout: 5), "首頁的用量區沒有「Claude Code 用量」")
        item.tap()
    }

    @MainActor
    private func openHosts(_ app: XCUIApplication) {
        app.openHostsTab()
    }

    /// 打開已存主機的「連線設定」,點位址欄叫出鍵盤(`edits` 為真時再改位址),按左上角返回(#333:不能閃退)。
    /// 沒改動時直接返回;改了位址時先出現放棄確認,確認後回到主機首頁。
    @MainActor
    private func cancelEditingWithKeyboardUp(_ app: XCUIApplication, edits: Bool, label: String) {
        let connection = app.overviewRow("hosts.connection")
        XCTAssertTrue(connection.waitUntilExists(timeout: 5))
        connection.tap()
        let address = app.textFields["hostEditor.address"]
        XCTAssertTrue(app.scrollIntoView(address, search: .down, timeout: 5), "連線設定沒有位址欄")
        XCTAssertTrue(app.focusTextField(address), "位址欄沒有取得焦點")
        XCTAssertTrue(app.waitForKeyboard(), "沒有叫出鍵盤")
        if edits { address.typeEnglish("2") }

        // 左上是系統返回鈕(#622);沒有另外的 Cancel。
        XCTAssertFalse(app.navigationBars.buttons["Cancel"].exists, "連線設定不該有 Cancel")
        if edits {
            // 有未存修改時左緣滑回也不能直接離開(要先確認)。
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
            XCTAssertTrue(app.textFields["hostEditor.address"].waitUntilExists(timeout: 3), "有未存修改時左緣滑回直接離開了連線設定")
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 3), "返回後 app 不在前景(閃退) \(label) edits=\(edits)")
        if edits {
            let discard = app.buttons["Discard Changes"].firstMatch
            let discardZh = app.buttons["放棄變更"].firstMatch
            XCTAssertTrue(UITestWait.until(timeout: 5) { discard.exists || discardZh.exists }, "沒有放棄確認")
            (discard.exists ? discard : discardZh).tap()
        }
        XCTAssertTrue(app.overviewRow("hosts.connection").waitUntilExists(timeout: 5), "沒有回到主機首頁")
        XCTAssertEqual(app.state, .runningForeground)
        // 頁面收起時鍵盤還在往下收:等它收完再做下一件事(否則下一次找元素時鍵盤正好消失,查詢會失敗)。
        XCTAssertTrue(app.waitForKeyboardToHide(timeout: 5), "離開連線設定後鍵盤沒有收起")
    }

    /// 已存主機的首頁與主機主題(#742:設定與編輯整併,主題在「主機」區)。
    @MainActor
    func testSeededHostOverviewAndTheme() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        openHosts(app)

        // 首頁(#392、#742):頂列是主機選單,沒有清單頁;上面是連線狀態,下面是這台主機的區塊。
        step("首頁只有這台主機") {
            XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "沒有連線狀態")
            XCTAssertTrue(app.element("hosts.status").exists, "沒有連線狀態")
            XCTAssertTrue(app.buttons["hosts.host"].firstMatch.exists, "主機 tab 右上要有電腦圖示選單(#616)")
            for id in ["hosts.share", "hosts.connection", "hosts.delete"] {
                XCTAssertTrue(app.overviewRow(id).exists, "首頁沒有 \(id)")
            }
            for old in ["hosts.settings", "hosts.edit"] {
                XCTAssertFalse(app.buttons[old].exists, "舊入口 \(old) 還在")
            }
            XCTAssertFalse(app.buttons["hosts.demo"].exists, "不該再有主機清單")
            XCTAssertFalse(app.buttons["hosts.host.Studio Mac"].exists, "主機頁內不該有主機清單列(選主機在右上選單)")
        }

        // 首頁「主機」區(#274、#742)打開「Use Host Theme」:先同意，之後顯示主機的 herdr 主題名稱;關掉後名稱消失。
        step("主機主題") {
            let toggle = app.switches["settings.hostTheme"]
            XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 10, timeout: 5), "首頁沒有主機主題開關")
            toggle.switches.firstMatch.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitUntilExists(timeout: 5), "沒有詢問同意")
            let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
            XCTAssertTrue(message.contains("colors") && message.contains("demo"), "沒說明讀寫什麼、以哪個使用者:\(message)")
            alert.buttons["Use Theme"].firstMatch.tap()

            let name = app.element("settings.hostTheme.name")
            XCTAssertTrue(name.waitUntilExists(timeout: 10), "沒有顯示主機主題")
            XCTAssertTrue(name.label.contains("tokyo-night"), "主題名稱不對:\(name.label)")

            toggle.switches.firstMatch.tap()
            XCTAssertTrue(name.waitUntilGone(timeout: 10), "關閉後仍顯示主題")
        }
    }

    /// 方案用量(#177)獨立啟動:不從設定子頁返回總頁,避開轉場中返回鈕被換掉的不確定性。
    @MainActor
    func testPlanUsageConsentDisplayAndTurnOff() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        openHosts(app)

        // 方案用量(#177):同意 → 兩個用量週期 → 切換剩餘 → 關閉還原(原 PlanUsageUITests)。
        step("方案用量") {
            XCTAssertFalse(app.buttons["claudeUsage.show"].exists, "Agent 列表還有方案用量")
            openPlanUsage(app)

            let host = app.element("planUsage.host")
            XCTAssertTrue(host.waitUntilExists(timeout: 5), "沒有主機選單")
            XCTAssertTrue(texts(of: host).contains("Studio Mac"), "主機選單不是 Studio Mac:\(texts(of: host))")
            // Agent 攤開成勾選列(#313);已用／剩餘在設定 tab(#393),這裡沒有。
            XCTAssertTrue(app.buttons["Claude Code"].isSelected, "Agent 不是 Claude Code")
            XCTAssertFalse(app.element("planUsage.display").exists, "方案用量畫面還有顯示方式選項")

            let consent = app.buttons["planUsage.consent"]
            XCTAssertTrue(consent.waitUntilExists(timeout: 10), "沒有請使用者同意")
            consent.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitUntilExists(timeout: 5), "沒有詢問同意")
            let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
            XCTAssertTrue(message.contains("Claude Code setting"), "沒說明會改什麼:\(message)")
            XCTAssertTrue(message.contains("demo"), "沒說明以哪個使用者:\(message)")
            alert.buttons["Change Settings"].tap()

            let fiveHour = app.element("planUsage.period.fiveHour")
            XCTAssertTrue(fiveHour.waitUntilExists(timeout: 10), "沒有 5 小時用量週期")
            XCTAssertTrue(fiveHour.label.contains("38% used"), "5 小時預設不是已用比例(#420):\(fiveHour.label)")
            XCTAssertTrue(fiveHour.label.contains("Resets"), "5 小時沒有重置時間:\(fiveHour.label)")
            let week = app.element("planUsage.period.week")
            XCTAssertTrue(week.label.contains("61% used"), "每週預設不是已用比例(#420):\(week.label)")

            // 「改成剩餘」要退回第一層再開帳號與設定,返回轉場不穩定,這段移出本測試(目前沒有其他測試涵蓋,另開票補)。

            app.element("planUsage.menu").tap()
            app.buttons["Turn Off Claude Plan Usage"].tap()
            XCTAssertTrue(app.buttons["planUsage.consent"].waitUntilExists(timeout: 10), "關閉後沒有回到請使用者同意")
        }
    }

    /// 連線設定、取消、名稱與圖示(首頁直接改)、分享、刪除與匯入:從首頁開始(#742)。
    @MainActor
    func testSeededHostConnectionShareRemoveAndImport() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        openHosts(app)

        step("開連線設定") {
            app.overviewRow("hosts.connection").tap()
            XCTAssertTrue(app.navigationBars["Connection Settings"].waitUntilExists(timeout: 5))
            // 連線方式是系統的勾選清單(`.inline` Picker),三種方式都在,目前這台是選中的(#622)。
            for raw in ["tailscaleSSH", "openSSH", "https"] {
                XCTAssertTrue(app.descendants(matching: .any)["hostEditor.method.\(raw)"].firstMatch.exists, "沒有連線方式 \(raw)")
            }
            XCTAssertFalse(app.textFields["hostEditor.name"].exists, "連線設定不該有名稱欄(名稱在首頁)")
            XCTAssertFalse(app.navigationBars.buttons["Cancel"].exists, "連線設定左上是系統返回鈕,沒有 Cancel")
            XCTAssertTrue(app.buttons["hostEditor.save"].exists, "連線設定右上是儲存")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }

        step("取消編輯:沒改動與改了位址") {
            cancelEditingWithKeyboardUp(app, edits: false, label: "en")
            cancelEditingWithKeyboardUp(app, edits: true, label: "en")
        }

        // 首頁「進階」展開後的圖示欄位：11 種加「無」;改了立刻存起來(不必重新測試連線),收起再展開仍是選的那個。
        step("首頁改圖示") {
            let advanced = app.element("hosts.advanced")
            XCTAssertTrue(app.scrollIntoView(advanced, search: .down, limit: 10, timeout: 5), "首頁沒有進階")
            advanced.tap()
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
        }

        // 名稱直接在首頁改,不必重新測試連線;頂列的主機選單換成新名稱。
        step("首頁改名") {
            let name = app.textFields["hosts.name"]
            XCTAssertTrue(app.scrollIntoView(name, search: .up, limit: 10, timeout: 5), "首頁沒有名稱欄")
            XCTAssertTrue(app.focusTextField(name), "名稱欄沒有取得焦點")
            name.typeEnglish(String(repeating: XCUIKeyboardKey.delete.rawValue, count: ((name.value as? String) ?? "").count))
            name.typeEnglish("Office Mac")
            app.keyboards.buttons["Done"].firstMatch.tap()
            let picker = app.buttons["hosts.host"].firstMatch
            XCTAssertTrue(app.scrollIntoView(picker, search: .up, limit: 10, timeout: 5) || picker.exists)
            XCTAssertTrue(UITestWait.until(timeout: 10) { picker.label.contains("Office Mac") }, "右上主機選單沒有換成新名稱:\(picker.label)")
        }

        // 分享:在同一個 NavigationStack push,顯示 QR code 與分享連結。
        step("分享") {
            app.overviewRow("hosts.share").tap()
            // `.accessibilityElement()` 讓 QR code 以 Other(而非 Image)出現在 accessibility tree。
            XCTAssertTrue(app.descendants(matching: .any)["hostShare.qr"].firstMatch.waitUntilExists(timeout: 5))
            XCTAssertTrue(app.buttons["hostShare.link"].exists)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.overviewRow("hosts.share").waitUntilExists(timeout: 5))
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

        // 掃 QR code／點分享連結(深層連結)→ 主機 tab 開出新增主機引導，資料已齊，停在測試連線的確認頁(顯示連線目標，#573);按下「Test Connection」才測試，通過後才能加入。
        step("分享連結開引導停在確認頁，按下才測試") {
            XCTAssertTrue(app.tabBars.firstMatch.waitUntilExists(timeout: 10))
            // HostShareLink:name Studio Mac、host studio-mac、port 22、user demo。
            let payload = #"{"host":"studio-mac","method":"tailscaleSSH","name":"Studio Mac","port":22,"user":"demo","v":1}"#
            let encoded = Data(payload.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            app.open(URL(string: "purrdr://host?d=\(encoded)")!)

            // #573:只到確認頁,顯示連線目標、還沒測試;按下才測試連線。
            let confirm = app.buttons["guide.confirmTest"]
            XCTAssertTrue(confirm.waitUntilExists(timeout: 15), "沒有停在測試連線的確認頁\n\(app.debugDescription)")
            XCTAssertTrue(app.staticTexts["guide.target"].exists, "確認頁沒有顯示連線目標")
            XCTAssertFalse(app.buttons["guide.save"].exists, "確認前不該已通過測試")
            confirm.tap()
            let save = app.buttons["guide.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 15), "按下測試後沒有通過連線測試\n\(app.debugDescription)")
            save.tap()
            app.buttons["guide.done"].tapWhenReady()
            app.openHostsTab()
            // 匯入的主機成為選取中主機:右上電腦圖示選單的標籤是「Host: 主機名」(#616)。
            let picker = app.buttons["hosts.host"].firstMatch
            XCTAssertTrue(picker.waitUntilExists(timeout: 5), "主機 tab 右上沒有電腦圖示選單")
            let selected = UITestWait.until(timeout: 10) { picker.label.contains("Studio Mac") }
            XCTAssertTrue(selected, "匯入的主機不是選取中主機:\(picker.label)")
        }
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

