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

        // 連線設定是 sheet(#1269):左上是關閉鈕,沒有另外的 Cancel。
        XCTAssertFalse(app.navigationBars.buttons["Cancel"].exists, "連線設定不該有 Cancel")
        if edits {
            // 有未存修改時下滑也不能直接關掉(要先確認)。
            let sheet = app.navigationBars["Connection Settings"]
            sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            XCTAssertTrue(app.textFields["hostEditor.address"].waitUntilExists(timeout: 3), "有未存修改時下滑直接關掉了連線設定")
        }
        app.buttons["hostEditor.close"].tap()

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

    /// 已存主機的首頁與主機主題(#742:設定與編輯整併,主題在「主機」區)。
    @MainActor
    func testSeededHostOverviewAndTheme() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        openHosts(app)

        // 主機詳細頁(#392、#742、#851):設定 tab 點主機清單的一列進來;上面是連線狀態,下面是這台主機的區塊。
        step("詳細頁只有這台主機") {
            XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "沒有連線狀態")
            XCTAssertTrue(app.navigationBars["Studio Mac"].exists, "詳細頁的標題不是主機名稱")
            XCTAssertFalse(app.buttons["hosts.host"].firstMatch.exists, "設定 tab 沒有電腦圖示選單(#851)")
            for id in ["hosts.share", "hosts.connection", "hosts.delete"] {
                XCTAssertTrue(app.overviewRow(id).exists, "首頁沒有 \(id)")
            }
            for old in ["hosts.settings", "hosts.edit"] {
                XCTAssertFalse(app.buttons[old].exists, "舊入口 \(old) 還在")
            }
            XCTAssertFalse(app.buttons["hosts.demo"].exists, "不該再有主機清單")
            XCTAssertFalse(app.buttons["hosts.host.Studio Mac"].exists, "主機詳細頁內不該有主機清單列")
        }

        // 主機的「名稱與外觀」頁(#274、#855、#1272)打開「Use Host Theme」:先同意，之後顯示主機的 herdr 主題名稱;關掉後名稱消失。
        step("主機主題") {
            let nameAndAppearance = app.element("hosts.nameAndAppearance")
            XCTAssertTrue(app.scrollIntoView(nameAndAppearance, search: .down, limit: 10, timeout: 5), "主機頁沒有名稱與外觀")
            nameAndAppearance.tap()
            let toggle = app.switches["settings.hostTheme"]
            XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 10, timeout: 5), "名稱與外觀頁沒有主機主題開關")
            toggle.switches.firstMatch.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitUntilExists(timeout: 5), "沒有詢問同意")
            let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
            // 主機服務不回報主機上的使用者,同意說明不再帶使用者名稱(#783)。
            XCTAssertTrue(message.contains("colors") && message.contains("note file"), "沒說明讀寫什麼:\(message)")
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

        // 方案用量(#177、#743、#793、#1267):用量只有設定根頁的一個「用量」頁;主機首頁沒有用量區。
        // Claude 經主機服務的 API 直接是兩張圓環卡、不必同意;要改主機設定的是 Antigravity:開關只在 Agent 展開內。
        step("方案用量") {
            XCTAssertFalse(app.buttons["claudeUsage.show"].exists, "Agent 列表還有方案用量")
            XCTAssertFalse(app.element("planUsage.host").exists, "不該有單獨的用量頁")
            XCTAssertFalse(app.element("usage.agent").exists, "主機首頁不該有用量區(#1267)")
            XCTAssertFalse(app.element("usage.card.claudeCode.fiveHour").exists, "主機首頁不該有用量圓環卡(#1267)")

            // Antigravity 要先同意改主機設定:開關只在 Agent 展開內(#1265)。
            app.openHostAgent("agy")
            let toggle = app.switches["hosts.agents.agy.usage.toggle"]
            XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 8, timeout: 10), "Agent 展開內沒有用量讀取開關")
            toggle.tapSwitchControl()
            let agree = app.buttons["hosts.agents.agy.usage.consent.agree"].firstMatch
            XCTAssertTrue(agree.waitUntilExists(timeout: 10), "沒有詢問同意")
            let message = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
            XCTAssertTrue(message.contains("Antigravity"), "沒說明會改什麼:\(message)")
            agree.tap()
            toggle.expectValue("1")

            // 結果在用量頁(已存主機的通道是 Demo 主機,用範例資料)。
            app.goBackOnePage()
            app.goBackOnePage()
            app.openUsagePage()
            let fiveHour = app.element("usage.card.claudeCode.fiveHour")
            XCTAssertTrue(app.scrollIntoView(fiveHour, search: .down, limit: 10, timeout: 10), "用量頁沒有 Claude Code 5 小時圓環卡")
            XCTAssertTrue(fiveHour.label.contains("38% used"), "5 小時預設不是已用比例(#420):\(fiveHour.label)")
            let week = app.element("usage.card.claudeCode.week")
            XCTAssertTrue(week.waitUntilExists(timeout: 5), "沒有 7 天圓環卡")
            XCTAssertTrue(week.label.contains("61% used"), "每週預設不是已用比例(#420):\(week.label)")
            let agy = app.element("usage.card.antigravity.gemini.fiveHour")
            XCTAssertTrue(app.scrollIntoView(agy, search: .both, limit: 10, timeout: 10), "同意後用量頁沒有 Antigravity 圓環卡")
        }
    }

    /// 連線設定、取消、名稱與圖示(首頁直接改)、分享、刪除與匯入:從首頁開始(#742)。
    @MainActor
    func testSeededHostConnectionShareRemoveAndImport() throws {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        openHosts(app)

        step("開連線設定") {
            app.openConnectionSettings()
            // 連線方式是系統的勾選清單(`.inline` Picker),三種方式都在,目前這台是選中的(#622)。
            for raw in ["tailscaleSSH", "openSSH", "https"] {
                XCTAssertTrue(app.descendants(matching: .any)["hostEditor.method.\(raw)"].firstMatch.exists, "沒有連線方式 \(raw)")
            }
            XCTAssertFalse(app.textFields["hostEditor.name"].exists, "連線設定不該有名稱欄(名稱在首頁)")
            XCTAssertFalse(app.navigationBars.buttons["Cancel"].exists, "連線設定左上是關閉鈕,沒有 Cancel")
            XCTAssertTrue(app.buttons["hostEditor.save"].exists, "連線設定右上是儲存")
            app.buttons["hostEditor.close"].tap()
            XCTAssertTrue(app.navigationBars["Connection Methods"].waitUntilExists(timeout: 5), "關掉 sheet 後沒有回到連線方式頁")
            app.goBackOnePage()
        }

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

        // 分享:任務型流程開 sheet(#1266),顯示 QR code 與分享連結;關閉後回到主機詳細頁。
        step("分享") {
            app.overviewRow("hosts.share").tap()
            // `.accessibilityElement()` 讓 QR code 以 Other(而非 Image)出現在 accessibility tree。
            XCTAssertTrue(app.descendants(matching: .any)["hostShare.qr"].firstMatch.waitUntilExists(timeout: 5))
            XCTAssertTrue(app.buttons["hostShare.link"].exists)
            XCTAssertFalse(app.buttons["hosts.share"].isHittable, "分享應是 sheet,蓋住主機詳細頁")
            app.buttons["hostShare.close"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["hostShare.qr"].waitUntilGone(timeout: 5), "關閉後 sheet 還在")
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

        // 掃 QR code／點分享連結(深層連結)→ 設定 tab 開出新增主機引導，資料已齊，停在測試連線的確認頁(顯示連線目標，#573);按下「Test Connection」才測試，通過後才能加入。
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
            app.continuePastHostServiceCheck()
            app.buttons["guide.done"].tapWhenReady()
            // 匯入的主機出現在設定根頁的主機清單。
            app.openSettingsTab()
            XCTAssertTrue(app.settingsHostRow("Studio Mac").waitUntilExists(timeout: 10), "設定根頁沒有匯入的主機")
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
    }

    /// 在設定瀏覽另一台主機不改選取中主機:檔案 tab 的主機選單標籤不變(#851)。
    @MainActor
    func testBrowsingHostInSettingsKeepsSelectedHost() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .seedUnreachableHost])
        app.selectHostOnFilesTab("Studio Mac")
        let picker = app.buttons["files.host"].firstMatch
        XCTAssertTrue(picker.waitForLabel(containing: "Studio Mac", timeout: 5), "檔案 tab 沒有選到 Studio Mac")

        app.openHostDetail("Build Box")
        app.openTab(.files)

        XCTAssertTrue(app.buttons["files.host"].firstMatch.waitForLabel(containing: "Studio Mac", timeout: 5), "在設定看 Build Box 改到了選取中主機")
    }

    /// `purrdr://settings/host/<id>` 切到設定 tab 並直接開那台主機的詳細頁(#851)。
    @MainActor
    func testSettingsHostDeepLinkOpensDetail() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        XCTAssertTrue(app.chatListReady.waitUntilExists(timeout: 15))

        app.open(URL(string: "purrdr://settings/host/\(PushSettingsUITests.seededHost)")!)

        XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "深層連結沒有開到主機詳細頁")
        XCTAssertTrue(app.navigationBars["Studio Mac"].exists, "詳細頁的標題不是主機名稱")
    }

    /// 主機詳細頁的狀態卡:展開「查看原因」後,裡面的「詳細資訊」要點得開、顯示原始原因(實機曾點不開:巢狀 DisclosureGroup)。
    @MainActor
    func testOfflineStatusCardDetailsExpandInsideFindOutWhy() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .seedUnreachableHost])
        app.openHostDetail("Build Box")

        let why = app.descendants(matching: .any)["hosts.status.diagnosisToggle"].firstMatch
        XCTAssertTrue(why.waitUntilExists(timeout: 15), "連不上的主機沒有「查看原因」")
        why.tap()
        let details = app.descendants(matching: .any)["hostOverview.detailsToggle"].firstMatch
        app.scrollIntoView(details, timeout: 5)
        XCTAssertTrue(details.waitUntilExists(timeout: 5), "展開「查看原因」後沒有「詳細資訊」")
        details.tap()

        XCTAssertTrue(app.descendants(matching: .any)["hostOverview.details"].firstMatch.waitUntilExists(timeout: 5), "點了「詳細資訊」沒有展開原始原因")
    }

    /// 分段連線診斷(#898):連不上的主機測試連線,顯示 headline、分段與下一步,原始原因收在「Details」。
    @MainActor
    func testUnreachableHostShowsConnectionDiagnosis() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .seedUnreachableHost])
        app.openHostDetail("Build Box")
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

        let details = app.descendants(matching: .any)["hostEditor.detailsToggle"].firstMatch
        app.scrollIntoView(details, search: .down, timeout: 5)
        details.tap()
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

