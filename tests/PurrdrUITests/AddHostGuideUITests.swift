import XCTest

/// 新增主機引導(#341):從主機清單的「＋」走完 Tailscale SSH 並存成主機;一頁一件事、可返回與取消、每個指令可拷貝與分享。
final class AddHostGuideUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 一次啟動串起新增主機引導的主流程(#374 瘦身;原本各自啟動):同步來未配對的主機直接到配對、Tailscale SSH、原生 SSH 密碼、
    /// HTTPS 掃 QR code。`-uiTestingPairingScan` 讓掃描畫面一開就掃到配對 QR code,`-seedUnpairedHTTPSHost` 預先放一台
    /// 未配對的 HTTPS 主機(兩者互不影響)。每段結束都回到沒有 sheet 的 Agent 列表(HTTPS 段最後停在主機 tab)。
    @MainActor
    func testAddHostFlows() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPairingScan, .seedUnpairedHTTPSHost])

        // 捷徑:同步來、這支裝置還沒配對的主機標示要配對，點它直接到配對頁;配對儲存後標示消失。
        step("未配對的 HTTPS 主機直接到配對") {
            app.openHostDetail("Studio HTTPS")
            let status = app.staticTexts["Not Paired on This Device"].firstMatch
            XCTAssertTrue(status.waitUntilExists(timeout: 5), "沒有標示要配對")
            app.buttons["hosts.status.pair"].tap()
            let address = app.textFields["guide.field.pairAddress"]
            XCTAssertTrue(address.waitUntilExists(timeout: 5), "沒有直接到配對")
            XCTAssertTrue(app.buttons["guide.close"].exists, "配對引導是 sheet,第一頁左上應有關閉鈕(#1266)")
            XCTAssertEqual(address.value as? String, "studio.tail1234.ts.net")
            XCTAssertFalse(app.buttons["guide.next"].isEnabled, "沒有配對碼不能往下")
            // 掃 QR code(`-uiTestingPairingScan` 一開就掃到配對碼 K7QM-2XPA):帶入配對碼並直接測試連線。
            app.buttons["guide.scan"].tapWhenReady()
            let save = app.buttons["guide.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 15), "沒有通過連線測試")
            save.tap()
            app.buttons["guide.done"].tapWhenReady()
            app.openHostDetail("Studio HTTPS")
            XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 5))
            XCTAssertTrue(app.staticTexts["Not Paired on This Device"].waitUntilGone(timeout: 5), "配對後不應該再標示")
        }

        step("Tailscale SSH 路徑存成主機") {
            openGuide(app)

            XCTAssertTrue(app.staticTexts["guide.title"].exists)
            XCTAssertTrue(app.buttons["guide.option.macOS"].exists)
            XCTAssertTrue(app.buttons["guide.option.linux"].exists)
            XCTAssertTrue(app.buttons["guide.option.windows"].exists)
            XCTAssertFalse(app.textFields["guide.field.address"].exists, "第一頁不該出現欄位")
            app.buttons["guide.option.macOS"].tap()

            // 每一步是 push 的一頁:左上是系統返回鈕(回上一步),沒有另外的 Cancel(#622)。
            XCTAssertTrue(app.buttons["guide.option.ssh"].waitUntilExists(timeout: 5))
            XCTAssertTrue(app.buttons["guide.option.https"].exists, "Mac 的連線方式頁要有 HTTPS 與 SSH")
            XCTAssertFalse(app.buttons["Cancel"].exists, "引導不該有 Cancel")
            XCTAssertFalse(app.buttons["guide.cancel"].exists, "引導不該有 Cancel")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["guide.option.macOS"].waitUntilExists(timeout: 5), "左上 < 沒有回上一步")
            app.buttons["guide.option.macOS"].tap()
            app.buttons["guide.option.ssh"].tapWhenReady()
            app.buttons["guide.option.tailscale"].tapWhenReady()

            // 開啟 SSH:指令可拷貝與分享到電腦。
            XCTAssertTrue(app.staticTexts["sudo tailscale set --ssh"].waitUntilExists(timeout: 5))
            XCTAssertTrue(app.buttons["guide.copy"].exists)
            XCTAssertTrue(app.buttons["guide.share"].exists)
            app.buttons["guide.next"].tap()

            // 主機名稱、Port、帳號:Port 預設 22,每欄有「怎麼查」。
            let address = app.textFields["guide.field.address"]
            XCTAssertTrue(address.waitUntilExists(timeout: 5))
            XCTAssertEqual(app.textFields["guide.field.port"].value as? String, "22")
            XCTAssertFalse(app.buttons["guide.next"].isEnabled, "還沒填主機與帳號就能往下")
            address.tap()
            address.typeEnglish("studio-mac")
            let username = app.textFields["guide.field.username"]
            username.tap()
            username.typeEnglish("ray")
            XCTAssertTrue(app.buttons["guide.next"].isEnabled)
            app.buttons["guide.next"].tap()

            // 測試連線(UI 測試的通道是 Demo 主機)通過後加入。
            let save = app.buttons["guide.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 15), "沒有通過連線測試\n\(app.debugDescription)")
            save.tap()
            keepSeparateAndContinue(app)
            XCTAssertTrue(app.buttons["guide.done"].waitUntilExists(timeout: 5))
            app.buttons["guide.done"].tap()

            app.openSettingsTab()
            XCTAssertGreaterThanOrEqual(
                app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "settings.host.")).count, 2, "設定根頁沒有新增的主機")
            app.selectHostOnFilesTab("Studio HTTPS")  // 選回原本的主機(在設定瀏覽不改選取中主機),下一段從乾淨的狀態開始
        }

        // 原生 SSH(#342):開啟 SSH → 在哪裡連 → 主機與帳號 → 密碼 → 測試連線並加入;密碼路徑不出現「key」。
        step("原生 SSH 密碼路徑") {
            openGuide(app)
            app.buttons["guide.option.macOS"].tapWhenReady()
            app.buttons["guide.option.ssh"].tapWhenReady()
            app.buttons["guide.option.native"].tapWhenReady()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Remote Login")).firstMatch.waitUntilExists(timeout: 5))
            app.buttons["guide.next"].tap()

            app.buttons["guide.option.home"].tapWhenReady()
            let address = app.textFields["guide.field.address"]
            XCTAssertTrue(address.waitUntilExists(timeout: 5))
            app.buttons["How do I find this?"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["ipconfig getifaddr en0"].waitUntilExists(timeout: 5))
            address.tap()
            address.typeEnglish("192.168.1.20")
            let username = app.textFields["guide.field.username"]
            username.tap()
            username.typeEnglish("ray")
            app.buttons["guide.next"].tap()

            app.buttons["guide.option.password"].tapWhenReady()
            let password = app.secureTextFields["guide.field.password"]
            XCTAssertTrue(password.waitUntilExists(timeout: 5))
            XCTAssertFalse(
                app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "key")).firstMatch.exists, "密碼路徑出現了「key」")
            XCTAssertFalse(app.buttons["guide.next"].isEnabled)
            password.tap()
            password.typeEnglish("hunter2")
            app.buttons["guide.next"].tap()

            // 第一次連線:只問信任／取消(Demo 主機若直接通過就沒有這一步)。
            let trust = app.buttons["guide.trust"]
            let save = app.buttons["guide.save"]
            XCTAssertTrue(UITestWait.until(timeout: 15) { trust.exists || save.exists }, "沒有進到信任或加入\n\(app.debugDescription)")
            if trust.exists { trust.tap() }
            XCTAssertTrue(save.waitUntilExists(timeout: 15))
            save.tap()
            keepSeparateAndContinue(app)
            app.buttons["guide.done"].tapWhenReady()
        }

        // HTTPS:準備 Tailscale、裝主機服務、掃 QR code 配對、測試、存檔。
        step("HTTPS 路徑掃 QR code 存成主機") {
            openGuide(app)
            app.buttons["guide.option.macOS"].tap()
            app.buttons["guide.option.https"].tapWhenReady()

            // 準備 Tailscale:App Store 與下載頁連結都能分享到電腦。
            XCTAssertTrue(app.descendants(matching: .any)["guide.link"].firstMatch.waitUntilExists(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)["guide.shareLink"].firstMatch.exists)
            app.buttons["guide.next"].tapWhenReady()

            XCTAssertTrue(
                app.staticTexts["curl -fsSL https://github.com/raychiutw/purrdr.host/releases/latest/download/install.sh | sh"]
                    .waitUntilExists(timeout: 5))
            XCTAssertTrue(app.buttons["guide.copy"].exists)
            XCTAssertTrue(app.buttons["guide.share"].exists)
            app.buttons["guide.next"].tap()

            XCTAssertTrue(app.staticTexts["purrdr pair"].waitUntilExists(timeout: 5))
            app.buttons["guide.scan"].tapWhenReady()

            // 掃到後自動測試連線(UI 測試的連線是 Demo 主機)。
            let save = app.buttons["guide.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 15), "沒有通過連線測試\n\(app.debugDescription)")
            save.tap()
            // 同一台的 HTTPS 已經有了(Studio HTTPS),前兩台選了分開:沒有可合併的對象,不問(`HostMerge.candidate`)。
            app.buttons["guide.done"].tapWhenReady()
            XCTAssertFalse(app.buttons["hosts.merge.decline"].firstMatch.exists, "已有同一種連線方式的主機,不該再問合併")

            app.openSettingsTab()
            XCTAssertTrue(app.buttons["hosts.add"].waitUntilExists(timeout: 5), "沒有回到設定 tab")
        }
    }

    /// #726:深色模式、XXXL 字級下,停用的主要按鈕(還沒填主機與帳號的「Next」)仍在畫面上有完整高度與文字(不是空的黑色長條);
    /// 連線中的面板沒有停用按鈕由單元測試 `DisabledProminentButtonTests` 守門(Demo 的連線太快,UI 測試停不在連線中)。
    /// 顏色對比無法用 frame 量測,實機視覺另看。
    @MainActor
    func testDisabledPrimaryStaysVisibleInDarkAtXXXL() {
        let app = XCUIApplication.launchUITesting(
            arguments: ["-AppleInterfaceStyle", "Dark"], contentSize: "UICTContentSizeCategoryXXXL")
        openGuide(app)
        app.buttons["guide.option.macOS"].tapWhenReady()
        app.buttons["guide.option.ssh"].tapWhenReady()
        app.buttons["guide.option.tailscale"].tapWhenReady()
        app.buttons["guide.next"].tapWhenReady()
        XCTAssertTrue(app.textFields["guide.field.address"].waitUntilExists(timeout: 5))
        let next = app.buttons["guide.next"]
        XCTAssertTrue(next.exists)
        XCTAssertFalse(next.isEnabled, "還沒填主機與帳號,按鈕應停用")
        XCTAssertFalse(next.label.isEmpty, "停用的按鈕沒有文字")
        XCTAssertGreaterThanOrEqual(next.frame.height, 44)
        XCTAssertFalse(app.buttons["guide.connecting"].exists)
    }

    /// 無障礙稽核(預設與 AX5):選項頁、開啟 SSH 頁、填主機頁。
    @MainActor
    func testAccessibilityAudit() throws {
        for size in [nil, "UICTContentSizeCategoryAccessibilityXXXL"] {
            let app = XCUIApplication.launchUITesting(flags: [], contentSize: size)
            openGuide(app)
            try audit(app, "新增主機引導(選連線方式)", contentSize: size)
            app.buttons["guide.option.macOS"].tapWhenReady()
            app.buttons["guide.option.ssh"].tapWhenReady()
            app.buttons["guide.option.tailscale"].tapWhenReady()
            XCTAssertTrue(app.buttons["guide.next"].waitUntilExists(timeout: 5))
            // #1204:面板高度貼合內容、不是固定 360(預設字級只有一顆按鈕,遠小於 360);AX5 放不下時在面板內捲動,按鈕仍點得到。
            let panelHeight = app.descendants(matching: .any)["guide.panel"].firstMatch.frame.height
            if size == nil {
                XCTAssertLessThan(panelHeight, 250, "預設字級的面板要貼合內容")
                XCTAssertGreaterThan(app.buttons["guide.next"].frame.width, 300, "面板內的主要按鈕要撐滿面板寬度(不是縮成膠囊)")
            } else {
                XCTAssertLessThanOrEqual(panelHeight, 360 + 28 + 1, "AX5 的面板高度上限 360(含內距)")
                XCTAssertTrue(app.buttons["guide.next"].isHittable, "AX5 下 guide.next 要點得到(可捲到)")
            }
            try audit(app, "新增主機引導(開啟 SSH)", contentSize: size)
            app.buttons["guide.next"].tap()
            XCTAssertTrue(app.textFields["guide.field.address"].waitUntilExists(timeout: 5))
            try audit(app, "新增主機引導(填主機)", contentSize: size)
            app.terminate()
        }
    }

    /// 中繼模式的啟用(#1098,補 #979、#1045 的畫面):已配對的 HTTPS 主機在連線設定選「中繼模式」、按啟用,存下後這台就是中繼主機。
    /// `-uiTestingRelayMode` 讓假後台的會員已開通中繼模式、中繼配對與啟用用假的(不連網路);`-seedPairedHTTPSHost` 是已配對的主機 Studio。
    /// 兩個測試各只有一台主機:假的主機服務回報同一個主機 ID,兩台並存會跳出合併確認。
    @MainActor
    func testRelayModeActivation() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingMember, .uiTestingRelayMode, .seedPairedHTTPSHost])

        step("編輯頁啟用中繼模式") {
            app.openHostDetail("Studio")
            // 狀態卡的連線方式一行(#1200):啟用前是 Tailscale。
            XCTAssertTrue(app.staticTexts["hosts.status.transport"].waitUntilExists(timeout: 15), "狀態卡沒有連線方式一行")
            XCTAssertTrue(app.staticTexts["hosts.status.transport"].label.contains("Tailscale"), "啟用前應顯示 Tailscale:\(app.staticTexts["hosts.status.transport"].label)")
            app.openConnectionSettings()
            // 會員資料是啟動後才讀到:開通後才列出「中繼模式」。
            let method = app.descendants(matching: .any)["hostEditor.method.relay"].firstMatch
            XCTAssertTrue(method.waitUntilExists(timeout: 15), "開通中繼模式的會員沒有看到「中繼模式」\n\(app.debugDescription)")
            method.tap()
            let activate = app.buttons["hostEditor.relay.activate"]
            XCTAssertTrue(app.scrollIntoView(activate, search: .down, limit: 6, timeout: 5), "選了中繼模式沒有出現啟用按鈕")
            activate.tap()
            // 啟用完成後停在編輯頁(#1198):看得到完成狀態,按「Done」才回主機頁。
            XCTAssertTrue(app.descendants(matching: .any)["hostEditor.relay.done"].firstMatch.waitUntilExists(timeout: 30), "啟用成功後沒有停在原頁顯示完成\n\(app.debugDescription)")
            XCTAssertFalse(app.buttons["hostEditor.relay.activate"].exists, "完成後啟用鈕還在")
            XCTAssertTrue(app.navigationBars["Connection Settings"].exists, "完成後不該自動離開編輯頁")
            // 主機已存下(#1205):連線設定頁沒有名稱與圖示欄(改名在「名稱」子頁),連線方式選項鎖住,不讓人以為改了會套用。
            XCTAssertFalse(app.descendants(matching: .any)["hostEditor.name"].firstMatch.exists, "連線設定頁不該有名稱欄")
            let otherMethod = app.descendants(matching: .any)["hostEditor.method.https"].firstMatch
            XCTAssertTrue(app.scrollIntoView(otherMethod, search: .up, limit: 6, timeout: 5) || otherMethod.exists, "找不到連線方式選項")
            XCTAssertFalse(otherMethod.isEnabled, "完成後連線方式選項還能改")
            let finish = app.buttons["hostEditor.relay.finish"]
            XCTAssertTrue(app.scrollIntoView(finish, search: .down, limit: 6, timeout: 5), "完成後沒有「Done」按鈕")
            finish.tap()
            // 已存下:sheet 收起、回到連線方式頁,再返回主機頁(#1269)。
            XCTAssertTrue(app.navigationBars["Connection Methods"].waitUntilExists(timeout: 10), "完成後沒有回到連線方式頁")
            app.goBackOnePage()
            // 回到主機頁;再開這台主機的連線設定,看到它已經是中繼模式。
            app.openHostDetail("Studio")
            let transport = app.staticTexts["hosts.status.transport"]
            XCTAssertTrue(transport.waitUntilExists(timeout: 15), "啟用後狀態卡沒有連線方式一行")
            XCTAssertTrue(transport.label.contains("Relay Mode"), "啟用後應顯示中繼模式:\(transport.label)")
            app.openConnectionSettings()
            XCTAssertTrue(app.descendants(matching: .any)["hostEditor.relay.current"].firstMatch.waitUntilExists(timeout: 15), "啟用後這台主機沒有變成中繼模式\n\(app.debugDescription)")
            // 先前的連線設定還在(#1208):有「先前使用」提示;選回 HTTPS 位址已預填,不必重新輸入。
            XCTAssertTrue(app.descendants(matching: .any)["hostEditor.previousConnection"].firstMatch.waitUntilExists(timeout: 5), "中繼主機沒有先前使用的提示")
            let https = app.descendants(matching: .any)["hostEditor.method.https"].firstMatch
            XCTAssertTrue(app.scrollIntoView(https, search: .up, limit: 6, timeout: 5) || https.exists, "找不到 HTTPS 選項")
            https.tap()
            let address = app.textFields["hostEditor.address"]
            XCTAssertTrue(app.scrollIntoView(address, search: .down, limit: 6, timeout: 5) || address.exists, "選回 HTTPS 沒有出現位址欄")
            XCTAssertFalse((address.value as? String ?? "").isEmpty, "選回 HTTPS 位址沒有預填")
        }
    }

    /// 中繼配對(#1098,補 #1045、#1046 的畫面):新增引導的「用中繼配對」(掃碼 → 等核准 → 完成),以及被拒時的說明與出口。
    /// `-uiTestingPairingScan` 在 `-uiTestingRelayMode` 下掃到的是帶中繼欄位的 QR code(配對碼 `K7QM-2XPA` 核准,`DENY-0001` 被拒)。
    /// 未登入的說明頁併在 `HostsUITests` 的深層連結步驟。
    @MainActor
    func testRelayPairingFlows() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingMember, .uiTestingRelayMode, .uiTestingPairingScan])

        step("新增引導:用中繼配對,掃碼、等核准、完成") {
            openGuide(app)
            app.buttons["guide.option.macOS"].tap()
            app.buttons["guide.option.relay"].tapWhenReady(timeout: 10)
            app.buttons["relayPairing.scan"].tapWhenReady()
            // 假主機先要求核准(顯示驗證碼),幾秒後核准。
            XCTAssertTrue(app.element("deviceApproval.waiting").waitUntilExists(timeout: 15), "掃碼後沒有進入等核准\n\(app.debugDescription)")
            let done = app.buttons["relayPairing.done"]
            XCTAssertTrue(done.waitUntilExists(timeout: 30), "沒有等到核准\n\(app.debugDescription)")
            done.tap()
            app.openSettingsTab()
            XCTAssertTrue(app.settingsHostRow("relay-mac.tail1234.ts.net").waitUntilExists(timeout: 10), "中繼配對的主機沒有出現在主機清單")
        }

        step("中繼配對被拒:說明原因與出口") {
            let hash = String(repeating: "a", count: 64)
            let fingerprint = String(repeating: "b", count: 64)
            app.open(URL(string: "purrdr://pair?address=https%3A%2F%2Fother.tail1234.ts.net%3A8443&code=DENY-0001&relay_key_hash=\(hash)&host_fingerprint=\(fingerprint)")!)
            XCTAssertTrue(app.element("relayPairing.problem").waitUntilExists(timeout: 30), "被拒後沒有顯示說明\n\(app.debugDescription)")
            // 被拒的出口是「重新掃描」(`RelayPairingProblem.denied`:canScanAgain、不建議改用其他方式;「改用 HTTPS 或 SSH」只給入口根本不可用的說明頁)。
            XCTAssertTrue(app.buttons["relayPairing.scanAgain"].exists, "被拒的說明沒有「重新掃描」\n\(app.debugDescription)")
            XCTAssertFalse(app.buttons["relayPairing.done"].exists)
        }
    }

    /// 引導進行中收到 `purrdr://pair` 連結(F10、#1163、ADR-0029 第三節):已填位址時先問,選「繼續新增」保留已填內容,
    /// 再收到一次選「放棄並新增那台主機」才換成匯入頁。走真實接線(`openPendingImport` → `SettingsFlow` → 引導畫面登記)。
    @MainActor
    func testExternalLinkDuringGuideAsksBeforeDiscarding() {
        let app = XCUIApplication.launchUITesting(flags: [])
        let link = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net&code=K7QM-2XPA")!
        openGuide(app)
        app.buttons["guide.option.macOS"].tapWhenReady()
        app.buttons["guide.option.ssh"].tapWhenReady()
        app.buttons["guide.option.tailscale"].tapWhenReady()
        app.buttons["guide.next"].tapWhenReady()
        let address = app.textFields["guide.field.address"]
        XCTAssertTrue(address.waitUntilExists(timeout: 5))
        address.tap()
        address.typeEnglish("my-mac")

        openLinkInBackground(app, link)
        let alert = app.alerts["Discard the Host You’re Adding?"]
        XCTAssertTrue(alert.waitUntilExists(timeout: 10), "引導進行中收到連結沒有先問\n\(app.debugDescription)")
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS 'won’t be kept'")).firstMatch.exists, "沒有說明連結不會保留")
        alert.buttons["Keep Adding"].tap()
        XCTAssertTrue(alert.waitUntilGone(timeout: 5))
        XCTAssertEqual(app.textFields["guide.field.address"].value as? String, "my-mac", "選繼續新增後已填內容不見了")
        XCTAssertFalse(app.staticTexts["guide.target"].exists, "選繼續新增卻換成了匯入頁")

        openLinkInBackground(app, link)
        XCTAssertTrue(alert.waitUntilExists(timeout: 10), "第二次收到連結沒有再問")
        alert.buttons["Discard and Add That Host"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["guide.target"].waitUntilExists(timeout: 10), "選放棄後沒有進入匯入頁\n\(app.debugDescription)")
        XCTAssertFalse(app.textFields["guide.field.address"].exists)
    }

    /// 以系統開連結(不重新啟動 app,畫面狀態保留);`XCUIApplication.open` 會重啟 app、丟掉進行中的引導。
    @MainActor
    private func openLinkInBackground(_ app: XCUIApplication, _ url: URL) {
        XCUIDevice.shared.system.open(url)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let confirm = springboard.alerts.buttons["Open"]
        if confirm.waitForExistence(timeout: 5) { confirm.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "app 沒有回到前景")
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    /// #727:最後一頁的通知開關列照內容長高,預設、XXXL、AX5 字級下開關都完整落在卡片內、可點(系統開關,觸控目標由系統保證)。
    @MainActor
    func testNotificationRowFitsCardAtLargeText() {
        for size in [nil, "UICTContentSizeCategoryXXXL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember], contentSize: size)
            let label = size ?? "預設"
            openGuide(app)
            app.buttons["guide.option.macOS"].tapWhenReady()
            app.buttons["guide.option.ssh"].tapWhenReady()
            app.buttons["guide.option.tailscale"].tapWhenReady()
            app.buttons["guide.next"].tapWhenReady()
            let address = app.textFields["guide.field.address"]
            XCTAssertTrue(address.waitUntilExists(timeout: 5))
            address.tap()
            address.typeEnglish("studio-mac")
            let username = app.textFields["guide.field.username"]
            username.tap()
            username.typeEnglish("ray")
            app.buttons["guide.next"].tapWhenReady()
            let save = app.buttons["guide.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 15), "\(label):沒有通過連線測試")
            save.tap()
            app.continuePastHostServiceCheck()
            let card = app.element("guide.notifications")
            XCTAssertTrue(card.waitUntilExists(timeout: 10), "\(label):沒有通知開關")
            let toggle = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH 'account.push.'")).firstMatch
            XCTAssertTrue(toggle.waitUntilExists(timeout: 5), "\(label):沒有開關")
            let c = card.frame, t = toggle.frame
            print("MEASURE \(label) card=\(c) toggle=\(t)")
            XCTAssertGreaterThanOrEqual(t.minY, c.minY - 0.5, "\(label):開關上緣超出卡片 card=\(c) toggle=\(t)")
            XCTAssertLessThanOrEqual(t.maxY, c.maxY + 0.5, "\(label):開關下緣超出卡片(被截斷) card=\(c) toggle=\(t)")
            XCTAssertTrue(toggle.isHittable, "\(label):開關點不到")
            app.terminate()
        }
    }

    /// UI 測試的每台主機都是同一台 Demo 主機(主機 ID 相同):已經有別的主機時,存檔後問要不要合併(#780),選「分開」。
    /// SSH 主機另有主機服務已就緒那一頁(#778);合併提問與那一頁誰先出現不一定,兩種順序都接受。
    @MainActor
    private func keepSeparateAndContinue(_ app: XCUIApplication) {
        let keepSeparate = app.buttons["hosts.merge.decline"].firstMatch
        let ready = app.element("hostServiceInstall.done")
        var declined = false
        XCTAssertTrue(UITestWait.until(timeout: 15) { keepSeparate.exists || ready.exists }, "存檔後沒有合併提問也沒有主機服務頁")
        if keepSeparate.exists {
            keepSeparate.tap()
            declined = true
        }
        app.continuePastHostServiceCheck()
        if !declined {
            XCTAssertTrue(keepSeparate.waitUntilExists(timeout: 15), "同一台電腦以不同方式再加一次,沒有問要不要合併(#780)")
            keepSeparate.tap()
        }
    }

    @MainActor
    private func openGuide(_ app: XCUIApplication) {
        app.openSettingsTab()
        let add = app.buttons["hosts.add"]
        XCTAssertTrue(add.waitUntilExists(timeout: 5))
        add.tap()
        XCTAssertTrue(app.buttons["guide.option.macOS"].waitUntilExists(timeout: 5), "沒有開出新增主機引導")
    }
}

