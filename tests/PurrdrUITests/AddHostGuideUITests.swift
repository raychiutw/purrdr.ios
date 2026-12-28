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
            // 補救動作在連線方式頁(#1492):主機頁的狀態只有名稱。
            app.overviewRow("hosts.connection").tap()
            app.buttons["connections.attention.pair"].tapWhenReady()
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

        // HTTPS:裝主機服務、掃 QR code 配對、測試、存檔(不再有準備 Tailscale 那一步)。
        step("HTTPS 路徑掃 QR code 存成主機") {
            openGuide(app)
            app.buttons["guide.option.macOS"].tap()
            app.buttons["guide.option.https"].tapWhenReady()

            XCTAssertTrue(app.staticTexts[Self.unixInstall].waitUntilExists(timeout: 5))
            XCTAssertTrue(app.buttons["guide.copy"].exists)
            XCTAssertTrue(app.buttons["guide.share"].exists)
            app.buttons["guide.next"].tap()

            XCTAssertTrue(app.staticTexts["purrdr tailscale set"].waitUntilExists(timeout: 5), "配對頁沒有 Tailscale 設定指令")
            XCTAssertTrue(app.staticTexts["purrdr pair --wait"].exists)
            // 還不知道位址:先選怎麼連,換選項只看到那一種的步驟。
            app.buttons["pairingRoute.ownAddress"].tapWhenReady()
            XCTAssertTrue(app.textFields["guide.field.ownAddress"].waitUntilExists(timeout: 5), "選自己的位址沒有位址欄位")
            XCTAssertTrue(app.staticTexts["purrdr tailscale set"].waitUntilGone(timeout: 5))
            app.buttons["pairingRoute.tailscale"].tapWhenReady()
            XCTAssertTrue(app.staticTexts["purrdr tailscale set"].waitUntilExists(timeout: 5))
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

    /// 中繼模式引導(#1098、#1330):新增引導的「中繼模式」——選中繼服務、顯示設定碼與主機指令;已設好的主機直接掃 QR(沒有權杖的手機),
    /// 掃碼 → 等核准 → 完成;以及被拒時的說明與出口。
    /// `-uiTestingPairingScan` 在 `-uiTestingRelayMode` 下掃到的是帶中繼欄位的 QR code(配對碼 `K7QM-2XPA` 核准,`DENY-0001` 被拒)。
    @MainActor
    func testRelaySetupFlows() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingMember, .uiTestingRelayMode, .uiTestingPairingScan])

        step("新增引導:中繼模式,選中繼服務後顯示設定碼與主機指令") {
            openGuide(app)
            app.buttons["guide.option.macOS"].tap()
            app.buttons["guide.option.relay"].tapWhenReady(timeout: 10)
            app.buttons["account.relayBinding.use"].tapWhenReady()
            // 設定碼之前一定先看到安裝指令(#1581),可換系統;已經裝過直接按「我已安裝」。
            XCTAssertTrue(app.element("relaySetup.install").waitUntilExists(timeout: 10), "選了中繼服務沒有先到安裝步驟\n\(app.debugDescription)")
            XCTAssertFalse(app.element("relaySetup.code").exists, "安裝步驟就產生了設定碼")
            XCTAssertTrue(app.staticTexts[Self.unixInstall].exists, "沒有顯示 macOS 安裝指令\n\(app.debugDescription)")
            XCTAssertTrue(app.buttons["guide.copy"].exists)
            XCTAssertTrue(app.buttons["guide.share"].exists)
            app.buttons["hostInstall.system.windows"].tap()
            XCTAssertTrue(app.staticTexts[Self.windowsInstall].waitUntilExists(timeout: 5), "換成 Windows 沒有換指令")
            app.buttons["relaySetup.installed"].tapWhenReady()
            XCTAssertTrue(app.element("relaySetup.code").waitUntilExists(timeout: 10), "按「我已安裝」沒有顯示設定碼\n\(app.debugDescription)")
            XCTAssertTrue(app.element("relaySetup.command").exists, "沒有顯示要在主機上執行的指令")
            XCTAssertTrue(app.buttons["relaySetup.copy"].exists, "沒有複製設定碼的按鈕")
            // 實機曾卡死:掃 QR 那步沒有返回;另外中繼配對沒有手動輸入配對碼這條路,入口已拿掉。
            app.buttons["relaySetup.next"].tapWhenReady()
            XCTAssertTrue(app.buttons["relayPairing.scan"].waitUntilExists(timeout: 10), "沒有進到掃 QR 那一步")
            XCTAssertFalse(app.buttons["relayPairing.manual"].exists, "中繼配對用不了手動輸入配對碼,不該有這個入口")
            app.buttons["relayPairing.backToSetup"].tap()
            XCTAssertTrue(app.element("relaySetup.code").waitUntilExists(timeout: 10), "掃 QR 那一步按返回沒有回到設定碼")
            app.buttons["relaySetup.back"].tap()
            XCTAssertTrue(app.element("relaySetup.chooseService").waitUntilExists(timeout: 10), "回上一步沒有回到選中繼服務")
        }

        step("已設好的主機:不需要權杖,掃碼、等核准、完成") {
            app.buttons["relaySetup.alreadySetUp"].tapWhenReady()
            app.buttons["relayPairing.scan"].tapWhenReady()
            // 假主機先要求核准(顯示驗證碼),幾秒後核准。
            XCTAssertTrue(app.element("deviceApproval.waiting").waitUntilExists(timeout: 15), "掃碼後沒有進入等核准\n\(app.debugDescription)")
            let done = app.buttons["relayPairing.done"]
            XCTAssertTrue(done.waitUntilExists(timeout: 30), "沒有等到核准\n\(app.debugDescription)")
            done.tap()
            app.openSettingsTab()
            XCTAssertTrue(app.settingsHostRow("relay-mac.tail1234.ts.net").waitUntilExists(timeout: 10), "中繼配對的主機沒有出現在主機清單")
        }

        step("中繼主機詳細頁沒有用量列;服務頁有額度,點主機看長條圖") {
            app.openHostDetail("relay-mac.tail1234.ts.net")
            XCTAssertFalse(app.element("hosts.relayUsage").exists, "中繼用量是整支手機的,不該在主機頁")
            XCTAssertTrue(app.element("hosts.ade.herdr").exists || app.scrollIntoView(app.element("hosts.ade.herdr"), timeout: 5), "主機頁沒有 ADE 列")
            app.openSettingsTab()
            let relayServices = app.buttons["settings.nav.relayServices"].firstMatch
            XCTAssertTrue(app.scrollIntoView(relayServices, timeout: 10) || relayServices.exists, "設定根頁沒有中繼服務")
            relayServices.tap()
            XCTAssertTrue(app.element("relayUsage.quota").waitUntilExists(timeout: 10), "中繼服務頁沒有今天的免費額度\n\(app.debugDescription)")
            // 點主機看長條圖:一進來是每天平均,切 30 天仍在同一頁。
            let host = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "relayUsage.host.")).firstMatch
            XCTAssertTrue(app.scrollIntoView(host, timeout: 10) || host.exists, "中繼服務頁沒有主機的用量列")
            host.tap()
            let headline = app.element("relayUsage.headline")
            XCTAssertTrue(headline.waitUntilExists(timeout: 10), "主機用量頁沒有長條圖的標題數字\n\(app.debugDescription)")
            XCTAssertTrue(headline.label.contains("Daily Average") && headline.label.contains("2,000"), headline.label)
            app.buttons["30 Days"].tap()
            XCTAssertTrue(app.element("relayUsage.chart").exists, "切到 30 天後沒有長條圖")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.element("relayUsage.quota").waitUntilExists(timeout: 10), "返回沒有回到中繼服務頁")
        }

        step("中繼配對被拒:說明原因與出口") {
            let hash = String(repeating: "a", count: 64)
            let fingerprint = String(repeating: "b", count: 64)
            let appKey = String(repeating: "e", count: 64)
            app.open(URL(string: "purrdr://pair?address=&code=DENY-0001&relay_key_hash=\(hash)&host_fingerprint=\(fingerprint)&relay_url=https%3A%2F%2Frelay.example.test&pairing_app_key=\(appKey)")!)
            XCTAssertTrue(app.element("relayPairing.problem").waitUntilExists(timeout: 30), "被拒後沒有顯示說明\n\(app.debugDescription)")
            // 被拒的出口是「重新掃描」(`RelayPairingProblem.denied`:canScanAgain、不建議改用其他方式;「改用 HTTPS 或 SSH」只給入口根本不可用的說明頁)。
            XCTAssertTrue(app.buttons["relayPairing.scanAgain"].exists, "被拒的說明沒有「重新掃描」\n\(app.debugDescription)")
            XCTAssertFalse(app.buttons["relayPairing.done"].exists)
        }

        step("從連結進來的內部位址:在外面也要用,直接進中繼模式設定") {
            app.open(URL(string: "purrdr://pair?address=https%3A%2F%2F192.168.1.20%3A47821&code=K7QM-2XPA")!)
            app.buttons["guide.option.away"].tapWhenReady(timeout: 15)
            app.buttons["guide.option.relay"].tapWhenReady()
            XCTAssertTrue(app.element("relaySetup.chooseService").waitUntilExists(timeout: 10), "沒有進到中繼模式設定\n\(app.debugDescription)")
        }
    }

    /// #1581:最大字級下,中繼引導的安裝步驟指令不超出畫面、可拷貝,捲到底按得到按鈕。
    @MainActor
    func testRelayInstallStepAtAccessibilityXXXL() {
        let app = XCUIApplication.launchUITesting(
            flags: [.uiTestingMember, .uiTestingRelayMode], contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        openGuide(app)
        app.buttons["guide.option.macOS"].tap()
        app.buttons["guide.option.relay"].tapWhenReady(timeout: 10)
        let use = app.buttons["account.relayBinding.use"]
        XCTAssertTrue(app.element("relaySetup.chooseService").waitUntilExists(timeout: 10))
        // 慢速滑動不帶慣性:快速滑完立刻點,點按只會停住捲動、不會觸發按鈕。
        app.scrollUntil(drag: { app.swipeUp(velocity: .slow) }, done: { use.exists && use.isHittable })
        use.tap()
        let installed = app.buttons["relaySetup.installed"]
        XCTAssertTrue(app.element("relaySetup.install").waitUntilExists(timeout: 10), "沒有到安裝步驟\n\(app.debugDescription)")
        let window = app.windows.firstMatch.frame
        let command = app.staticTexts[Self.unixInstall]
        XCTAssertTrue(app.scrollIntoView(command, limit: 12, timeout: 10), "找不到安裝指令\n\(app.debugDescription)")
        XCTAssertGreaterThanOrEqual(command.frame.minX, window.minX)
        XCTAssertLessThanOrEqual(command.frame.maxX, window.maxX)
        XCTAssertTrue(app.scrollIntoView(app.buttons["guide.copy"], limit: 12, timeout: 10), "最大字級下找不到拷貝鈕")
        XCTAssertTrue(app.scrollIntoView(installed, limit: 12, timeout: 10), "最大字級下「我已安裝」按不到")
        app.terminate()

        // HTTPS 的安裝頁與配對頁:底部面板跟著內容捲,不蓋住說明。
        let https = XCUIApplication.launchUITesting(
            flags: [.uiTestingPairingScan], contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        openGuide(https)
        https.buttons["guide.option.macOS"].tapWhenReady()
        https.buttons["guide.option.https"].tapWhenReady()
        // 選 HTTPS 直接到安裝頁(#1567 三選一拿掉了 Tailscale 準備頁)。
        let next = https.buttons["guide.next"]
        XCTAssertTrue(next.waitUntilExists(timeout: 5))
        let install = https.staticTexts[Self.unixInstall]
        XCTAssertTrue(https.scrollIntoView(install, limit: 12, timeout: 10), "找不到安裝指令\n\(https.debugDescription)")
        https.scrollUntil(drag: { https.swipeUp(velocity: .slow) }, done: { next.exists && next.isHittable })
        XCTAssertFalse(install.isHittable, "面板沒有跟著內容捲:到得了按鈕時指令還在畫面上")
        next.tap()
        // 配對頁:第一步的指令看得完整(沒被面板擋住),掃描按鈕捲到最後才出現。
        let tailscale = https.staticTexts["purrdr tailscale set"]
        XCTAssertTrue(https.scrollIntoView(tailscale, limit: 12, timeout: 10), "最大字級下看不到 Tailscale 指令")
        XCTAssertFalse(https.buttons["guide.scan"].isHittable, "面板固定在底部,蓋住了說明")
        XCTAssertTrue(https.scrollIntoView(https.buttons["guide.scan"], limit: 24, timeout: 10), "最大字級下掃描按不到")
    }

    private static let unixInstall = "curl -fsSL https://github.com/raychiutw/purrdr.host/releases/latest/download/install.sh | sh"
    private static let windowsInstall = "irm https://github.com/raychiutw/purrdr.host/releases/latest/download/install.ps1 | iex"

    /// 正式版掃到 Purrdr Beta 用的 QR code(#1695):說明原因、留在掃描畫面,可以改手動輸入。
    @MainActor
    func testScanningABetaCodeExplainsAndOffersManualEntry() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPairingScanForBeta])
        openGuide(app)
        app.buttons["guide.option.macOS"].tap()
        app.buttons["guide.option.https"].tapWhenReady()
        app.buttons["guide.next"].tapWhenReady()
        app.buttons["guide.scan"].tapWhenReady(timeout: 10)
        let problem = app.descendants(matching: .any)["scanner.problem"].firstMatch
        XCTAssertTrue(problem.waitUntilExists(timeout: 10), "沒有說明 QR code 為什麼不能用")
        XCTAssertTrue(problem.label.contains("Purrdr Beta"), problem.label)
        XCTAssertTrue(app.descendants(matching: .any)["scanner.viewfinder"].firstMatch.exists, "說明出現後不該離開掃描畫面")
        app.buttons["scanner.manual"].firstMatch.tap()
        XCTAssertTrue(problem.waitUntilGone(timeout: 5), "掃描畫面沒有收起")
        XCTAssertTrue(app.buttons["guide.scan"].waitUntilExists(timeout: 5), "沒有回到配對那一頁")
    }

    /// 沒有相機權限的掃描畫面:中繼模式(#1352)說明不叫人手動輸入,備案是「關閉」而不是到不了的「改手動輸入」;
    /// 回到引導第一頁走 HTTPS,說明並可改手動輸入,配對碼欄位仍可輸入(#250)。
    @MainActor
    func testRelayScannerCameraDeniedOffersCloseNotManualEntry() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingMember, .uiTestingRelayMode, .uiTestingCameraDenied])
        openGuide(app)
        app.buttons["guide.option.macOS"].tap()
        app.buttons["guide.option.relay"].tapWhenReady(timeout: 10)
        app.buttons["account.relayBinding.use"].tapWhenReady()
        app.buttons["relaySetup.installed"].tapWhenReady()
        app.buttons["relaySetup.next"].tapWhenReady()
        app.buttons["relayPairing.scan"].tapWhenReady(timeout: 10)
        XCTAssertTrue(app.descendants(matching: .any)["scanner.denied"].waitUntilExists(timeout: 5), "沒有說明相機權限")
        XCTAssertFalse(app.buttons["scanner.manual"].exists, "中繼模式沒有手動輸入,不該有「改手動輸入」")
        app.buttons["scanner.dismiss"].firstMatch.tap()
        XCTAssertTrue(app.buttons["relayPairing.scan"].waitUntilExists(timeout: 5), "關閉掃描後沒有回到配對畫面")

        // HTTPS:回到引導第一頁,走到配對那一頁。
        let denied = app.descendants(matching: .any)["scanner.denied"]
        XCTAssertTrue(denied.waitUntilGone(timeout: 5), "中繼的掃描畫面沒有收起")
        app.popBack(to: app.buttons["guide.option.macOS"])
        app.buttons["guide.option.linux"].tapWhenReady()
        app.buttons["guide.option.https"].tapWhenReady()
        app.buttons["guide.next"].tapWhenReady()
        XCTAssertTrue(app.buttons["Enter It Manually"].firstMatch.waitUntilExists(timeout: 5), "沒有到配對那一頁")
        app.buttons["guide.scan"].tapWhenReady()
        XCTAssertTrue(denied.waitUntilExists(timeout: 5), "沒有說明相機權限")
        app.buttons["scanner.manual"].firstMatch.tap()
        // 掃描畫面收起的動畫還在跑時點輸入框,焦點會被收起的 sheet 搶走:等它離開再繼續。
        XCTAssertTrue(denied.waitUntilGone(timeout: 5), "掃描畫面沒有收起")

        app.openManualPairing()
        let code = app.textFields["guide.field.pairingCode"]
        XCTAssertTrue(code.waitUntilExists(timeout: 5))
        // 展開後頁面自己捲到欄位在底部面板上方(不然點到面板的「掃描」):等捲完再點。
        let panel = app.descendants(matching: .any)["guide.panel"].firstMatch
        XCTAssertTrue(UITestWait.until(timeout: 5) { code.frame.maxY < panel.frame.minY }, "配對碼欄位被底部面板蓋住:\(code.frame) \(panel.frame)")
        code.tap()
        code.typeEnglish("K7QM-2XPA")
        XCTAssertEqual(code.value as? String, "K7QM-2XPA")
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

        let alert = app.alerts["Discard the Host You’re Adding?"]
        openLinkInBackground(app, link, expecting: alert)
        XCTAssertTrue(alert.waitUntilExists(timeout: 10), "引導進行中收到連結沒有先問\n\(app.debugDescription)")
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS 'won’t be kept'")).firstMatch.exists, "沒有說明連結不會保留")
        alert.buttons["Keep Adding"].tap()
        XCTAssertTrue(alert.waitUntilGone(timeout: 5))
        XCTAssertEqual(app.textFields["guide.field.address"].value as? String, "my-mac", "選繼續新增後已填內容不見了")
        XCTAssertFalse(app.staticTexts["guide.target"].exists, "選繼續新增卻換成了匯入頁")

        openLinkInBackground(app, link, expecting: alert)
        XCTAssertTrue(alert.waitUntilExists(timeout: 10), "第二次收到連結沒有再問")
        alert.buttons["Discard and Add That Host"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["guide.target"].waitUntilExists(timeout: 10), "選放棄後沒有進入匯入頁\n\(app.debugDescription)")
        XCTAssertFalse(app.textFields["guide.field.address"].exists)
    }

    /// 以系統開連結(不重新啟動 app,畫面狀態保留);`XCUIApplication.open` 會重啟 app、丟掉進行中的引導。
    @MainActor
    private func openLinkInBackground(_ app: XCUIApplication, _ url: URL, expecting expected: XCUIElement) {
        XCUIDevice.shared.system.open(url)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let confirm = springboard.alerts.buttons["Open"]
        // 系統的「Open」確認不一定出現:等它或 app 收到連結後的畫面其中一個。
        _ = UITestWait.until(timeout: 10) { confirm.existsWithoutIdle || expected.existsWithoutIdle }
        if confirm.exists { confirm.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "app 沒有回到前景")
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    /// #727:最後一頁的通知開關列照內容長高,預設與 AX5 字級下開關都完整落在卡片內、可點(系統開關,觸控目標由系統保證)。
    @MainActor
    func testNotificationRowFitsCardAtLargeText() {
        for size in [nil, "UICTContentSizeCategoryAccessibilityXXXL"] {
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
            XCTAssertTrue(app.element("guide.notifications.hint").exists, "\(label):沒有通知說明")
            if size == nil {
                XCTAssertFalse(app.element("guide.notifications.kinds").exists, "開關關著不該顯示通知種類")
                toggle.tap()
                let install = app.alerts.buttons["settings.push.install"].firstMatch
                XCTAssertTrue(install.waitUntilExists(timeout: 10), "沒有開啟通知的確認")
                install.tap()
                XCTAssertTrue(app.element("guide.notifications.kinds").waitUntilExists(timeout: 10), "開啟後沒有通知種類")
                let needsYou = app.switches.matching(NSPredicate(format: "identifier ENDSWITH '.kind.blocked'")).firstMatch
                XCTAssertTrue(needsYou.waitUntilExists(timeout: 5), "沒有「需要你」種類")
                XCTAssertEqual(needsYou.value as? String, "1", "「需要你」預設應開啟")
            }
            app.terminate()
        }
    }

    /// UI 測試的每台主機都是同一台 Demo 主機(主機 ID 相同):已經有別的主機時,存檔後問要不要合併(#780),選「分開」。
    /// SSH 主機另有主機服務已就緒那一頁(#778);合併提問與那一頁誰先出現不一定,兩種順序都接受。
    @MainActor
    private func keepSeparateAndContinue(_ app: XCUIApplication) {
        let keepSeparate = app.buttons["hosts.merge.decline"].firstMatch
        let card = app.buttons["interruptions.waitingCard"]
        let ready = app.element("hostServiceInstall.done")
        var declined = false
        XCTAssertTrue(UITestWait.until(timeout: 15) { keepSeparate.exists || card.exists || ready.exists }, "存檔後沒有合併提問也沒有主機服務頁")
        if !ready.exists {
            if card.exists { card.tap() }
            XCTAssertTrue(keepSeparate.waitUntilExists(timeout: 10), "點「有事等你」卡片沒有出現合併提問")
            keepSeparate.tap()
            declined = true
        }
        app.continuePastHostServiceCheck()
        if !declined {
            XCTAssertTrue(UITestWait.until(timeout: 15) { keepSeparate.exists || card.exists }, "同一台電腦以不同方式再加一次,沒有問要不要合併(#780)")
            if card.exists { card.tap() }
            XCTAssertTrue(keepSeparate.waitUntilExists(timeout: 10), "點「有事等你」卡片沒有出現合併提問")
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

