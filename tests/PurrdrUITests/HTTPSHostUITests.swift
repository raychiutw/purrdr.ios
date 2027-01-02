import XCTest

/// 新增 HTTPS 主機(ADR-0010):走新增主機引導(#341、#344)。UI 測試的配對不連網路
/// (配對碼 `K7QM-2XPA` 成功、`R3AD-0NLY` 唯讀、`OLD0-CODE` 過期、`PEND-0001` 待核准),連線是 Demo 主機。
final class HTTPSHostUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    /// 一次啟動串起 HTTPS 主機的流程(#374 瘦身;原本各自啟動;未配對主機的捷徑在 `AddHostGuideUITests`)。
    /// `-demoOutdatedHostService` 讓 HTTPS 主機都回報舊版主機服務。順序:先在引導裡驗證配對碼(不存主機),
    /// 再依序配對唯讀與可寫的主機。
    @MainActor
    func testHTTPSHostPairingFlows() {
        let app = XCUIApplication.launchUITesting(flags: [.demoOutdatedHostService, .uiTestingPairingScanAtHome])

        // 配對碼是大寫字母(#236、HIG TF-1):欄位用全大寫鍵盤，小寫鍵入的字變成大寫;過期的配對碼說明原因、不能儲存。
        step("配對碼自動大寫，過期的配對碼說明原因") {
            openPairStep(app)
            app.openManualPairing()
            let address = app.textFields["guide.field.pairAddress"]
            address.tapWhenReady()
            address.typeEnglish("studio.tail1234.ts.net")
            let code = app.textFields["guide.field.pairingCode"]
            XCTAssertTrue(code.waitUntilExists(timeout: 5))
            code.tap()
            code.typeEnglish("old0-code")
            XCTAssertEqual(code.value as? String, "OLD0-CODE")
            app.buttons["guide.next"].tap()

            let expired = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "pairing code expired")).firstMatch
            XCTAssertTrue(expired.waitUntilExists(timeout: 15), "沒有說明配對碼過期")
            XCTAssertFalse(app.buttons["guide.save"].exists, "配對失敗不能儲存")
            // 系統返回鈕一步一步回上一步,退到第一頁再退一次就離開引導(#622)。
            app.popBack(to: app.buttons["hosts.add"].firstMatch)
            XCTAssertTrue(app.buttons["hosts.add"].waitUntilExists(timeout: 5), "取消後沒有回到主機清單")
        }

        // 新裝置核准(#904):配對碼 `PEND-0001` 換到待核准的權杖(假主機服務查兩次後核准)。
        // 先看到「等待核准」與要給另一支裝置看的驗證碼,核准後自動連上、不必再按任何按鈕。
        step("待核准:顯示等待與驗證碼,核准後自動連上") {
            pairManually(app, code: "PEND-0001")
            let waiting = app.descendants(matching: .any)["deviceApproval.waiting"].firstMatch
            XCTAssertTrue(waiting.waitUntilExists(timeout: 15), "配對後沒有顯示等待核准")
            let code = app.descendants(matching: .any)["deviceApproval.waiting.code"].firstMatch
            XCTAssertTrue(code.exists, "等待核准沒有顯示驗證碼")
            XCTAssertNotNil(code.label.range(of: #"^\d( \d){5}$"#, options: .regularExpression), "驗證碼不是 6 位數:\(code.label)")
            XCTAssertNotEqual(code.label, "4 8 2 9 1 3", "顯示了主機給的驗證碼")
            XCTAssertFalse(app.buttons["guide.save"].exists, "還沒核准不能儲存")
            XCTAssertTrue(app.buttons["guide.save"].waitUntilExists(timeout: 30), "核准後沒有自動連上")
            XCTAssertFalse(waiting.exists, "核准後等待畫面應消失")
            // 不儲存,退回主機清單(後面的步驟要求只有自己配對的主機)。
            app.popBack(to: app.buttons["hosts.add"].firstMatch)
            XCTAssertTrue(app.buttons["hosts.add"].waitUntilExists(timeout: 5), "取消後沒有回到主機清單")
        }

        // 唯讀配對(配對碼 `R3AD-0NLY`,#60):聊天沒有輸入框，核准卡沒有選項，兩處都說明是唯讀。
        step("唯讀裝置沒有輸入列與回答選項") {
            pairManually(app, code: "R3AD-0NLY")
            let save = app.buttons["guide.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 15), "沒有通過連線測試")
            save.tap()
            app.buttons["guide.done"].tapWhenReady()
            app.openTab(.chats)

            // Demo 的 w2:p1 卡在 Bash 權限(Demo 的權限請求)。此時只有這一台 HTTPS 主機。
            let row = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier ENDSWITH %@ AND NOT (identifier BEGINSWITH %@)", "/w2:t1", "spaces.tab.demo/"))
                .firstMatch
            XCTAssertTrue(app.reveal(row), "列表沒有 HTTPS 主機的 Agent")
            row.tap()

            let card = app.descendants(matching: .any)["approval.card"].firstMatch
            XCTAssertTrue(card.waitUntilExists(timeout: 10), "沒有核准卡")
            XCTAssertFalse(app.descendants(matching: .any)["approval.allowOnce"].firstMatch.exists, "唯讀裝置不應該有回答選項")
            XCTAssertFalse(app.descendants(matching: .any)["approval.deny"].firstMatch.exists, "唯讀裝置不應該有回答選項")
            XCTAssertFalse(app.descendants(matching: .any)["approval.denyWithReason"].firstMatch.exists, "唯讀裝置不應該有回答選項")
            // 唯讀只在頂部浮動橫幅說明一次(#348):輸入列不再重複，橫幅浮在內容上(不貼齊螢幕邊緣)。
            let banners = app.descendants(matching: .any).matching(identifier: "conversation.banner")
            XCTAssertTrue(banners.firstMatch.waitUntilExists(timeout: 5), "沒有唯讀橫幅")
            XCTAssertEqual(banners.count, 1, "唯讀橫幅應只出現一次")
            XCTAssertFalse(app.descendants(matching: .any)["composer.readOnly"].firstMatch.exists, "輸入列不該再重複說明唯讀")
            let screen = app.windows.firstMatch.frame
            XCTAssertGreaterThanOrEqual(banners.firstMatch.frame.minX, 8, "橫幅應浮在內容上，不貼齊左緣")
            XCTAssertLessThanOrEqual(banners.firstMatch.frame.maxX, screen.maxX - 8, "橫幅應浮在內容上，不貼齊右緣")
            XCTAssertFalse(app.descendants(matching: .any)["composer.text"].firstMatch.exists, "唯讀裝置不應該有輸入框")
            XCTAssertFalse(app.descendants(matching: .any)["composer.send"].firstMatch.exists, "唯讀裝置不應該有送出鈕")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }

        // 配對、測試、儲存後列表顯示這台主機的 Agent,HTTPS 主機沒有登入 Shell;
        // 主機服務低於最低版本(#198;UI 測試的最新版固定，不連 GitHub,#362):主機服務頁說明要先更新，有兩種作業系統的更新指令;
        // 不更新就不能用,所以不能選「不再提醒」(更新後又有新版才可以,見下一步)。
        step("配對可寫主機後列表有 Agent，並提示更新主機服務") {
            pairManually(app, code: "K7QM-2XPA")
            let save = app.buttons["guide.save"]
            XCTAssertTrue(save.waitUntilExists(timeout: 15), "沒有通過連線測試")
            save.tap()
            app.buttons["guide.done"].tapWhenReady()
            app.openTab(.chats)

            let row = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND NOT (identifier BEGINSWITH %@)", "spaces.tab.", "spaces.tab.demo/"))
                .firstMatch
            XCTAssertTrue(row.waitUntilExists(timeout: 10), "列表沒有 HTTPS 主機的 Agent")
            // 第一台是唯讀裝置。主機太舊,第一次開主機頁會自動帶到主機服務頁(只問一次)。
            app.openSettingsTab()
            let first = app.settingsHostRow()
            XCTAssertTrue(app.scrollIntoView(first, timeout: 10), "設定根頁沒有主機")
            first.tap()
            XCTAssertTrue(app.element("hosts.hostService.page").waitUntilExists(timeout: 10), "舊主機沒有自動帶到主機服務頁")

            XCTAssertTrue(app.element("hostStatus.hostService.outdated").waitUntilExists(timeout: 10), "沒有說明主機要先更新")

            let updates = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hosts.update."))
            _ = updates.firstMatch.waitUntilExists(timeout: 10)
            XCTAssertTrue(app.scrollIntoView(updates.firstMatch, timeout: 5), "主機 tab 沒有更新提示")
            // 「怎麼更新」就地展開(P12):點開後指令出現在同一頁,不推新頁。
            // 這台是唯讀裝置,不能從 app 更新,所以預設已展開;沒展開才點。
            let posix = app.staticTexts["hostServiceUpdate.command.posix"]
            // 列表是 lazy,收起或在畫面外都不在 accessibility tree:先捲找,找不到才點開(不能直接點,已展開時會把它收起來)。
            if !app.scrollIntoView(posix, search: .down, limit: 6, timeout: 3) {
                XCTAssertTrue(app.scrollIntoView(updates.firstMatch, search: .up, limit: 8, timeout: 5), "找不到怎麼更新")
                updates.firstMatch.tap()
            }
            XCTAssertTrue(app.scrollIntoView(posix, search: .down, limit: 8, timeout: 5), "沒有 macOS／Linux 的更新指令")
            XCTAssertTrue(posix.label.contains("purrdr-host-service update"), posix.label)
            XCTAssertTrue(app.staticTexts["hostServiceUpdate.command.windows"].label.contains("purrdr-host-service.exe\" update"))
            XCTAssertTrue(app.scrollIntoView(app.element("hostServiceUpdate.guide"), search: .down, limit: 8, timeout: 5), "沒有說明連結")
            XCTAssertFalse(app.buttons["hostServiceUpdate.dismiss"].exists, "不更新就不能用,不該能關掉提醒")

            // 已經問過,回主機頁不再自動帶走。
            app.openHostDetail()
            XCTAssertFalse(app.buttons["hosts.tool.loginShell"].exists, "HTTPS 主機沒有登入 Shell")
        }

        // 低於最低版本仍可從 app 更新:同意後才開始，成功後說明與更新提示都消失。最後配對的是可寫的那台。
        step("低於最低版本的 HTTPS 主機可以從 app 更新") {
            app.openSettingsTab()
            let hosts = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "settings.host."))
            let writable = hosts.element(boundBy: hosts.count - 1)
            XCTAssertTrue(app.scrollIntoView(writable, search: .down, limit: 4, timeout: 5), "設定根頁沒有主機")
            writable.tap()
            XCTAssertTrue(app.element("hosts.hostService.page").waitUntilExists(timeout: 10), "舊主機沒有自動帶到主機服務頁")
            let outdated = app.element("hostStatus.hostService.outdated")
            XCTAssertTrue(outdated.waitUntilExists(timeout: 10), "沒有說明主機要先更新\n\(app.debugDescription)")
            XCTAssertFalse(app.switches["hostStatus.hostService.autoUpdate"].exists, "太舊的主機只能更新,不能改設定")
            let update = app.buttons["hostStatus.hostService.update"]
            XCTAssertTrue(update.waitUntilExists(timeout: 5) && update.isEnabled, "太舊的主機不能從 app 更新\n\(app.debugDescription)")
            update.tap()
            app.buttons["hostStatus.hostService.update.confirm"].firstMatch.tapWhenReady()

            let result = app.element("hostStatus.hostService.updateResult")
            XCTAssertTrue(result.waitUntilExists(timeout: 15), "沒有更新結果")
            XCTAssertTrue(result.label.contains("Updated to 1.0.1"), result.label)
            XCTAssertTrue(outdated.waitUntilGone(timeout: 5), "更新後仍說主機太舊")
            XCTAssertTrue(app.switches["hostStatus.hostService.autoUpdate"].waitUntilExists(timeout: 5), "更新後沒有恢復正常")

            // 已達最低版本、又有更新的版本(1.0.2):可以選「這個版本不再提醒」,選了標示消失。
            let offers = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hosts.update."))
            let dismiss = app.buttons["hostServiceUpdate.dismiss"]
            XCTAssertTrue(app.scrollIntoView(offers.firstMatch, search: .down, limit: 6, timeout: 5), "更新後又有新版時沒有更新提示")
            if !app.scrollIntoView(dismiss, search: .down, limit: 8, timeout: 3) {
                XCTAssertTrue(app.scrollIntoView(offers.firstMatch, search: .up, limit: 8, timeout: 5), "找不到怎麼更新")
                offers.firstMatch.tap()
            }
            XCTAssertTrue(app.scrollIntoView(dismiss, search: .down, limit: 8, timeout: 5), "沒有不再提醒鈕")
            dismiss.tap()
            XCTAssertTrue(app.element("hosts.hostService.page").waitUntilExists(timeout: 5), "沒有回到主機服務頁")
            XCTAssertTrue(UITestWait.until(timeout: 5) { offers.count == 0 }, "關閉後那台仍有更新提示(\(offers.count))")
        }

        step("連線方式掃碼:獨立頁直接看到驗證碼,取消回到表單,再掃一次接著完成") {
            app.openHostDetail()
            app.overviewRow("hosts.connection").tap()
            let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'connections.row.'"))
            XCTAssertTrue(rows.firstMatch.waitUntilExists(timeout: 10))
            let before = rows.count
            app.buttons["connections.add"].tapWhenReady()
            app.descendants(matching: .any)["hostEditor.method.https"].firstMatch.tapWhenReady()
            let scan = app.buttons["hostEditor.scanPairingCode"]
            XCTAssertTrue(app.scrollIntoView(scan, search: .down, limit: 8, timeout: 5), "表單沒有掃描鈕\n\(app.debugDescription)")
            scan.tap()

            let code = app.element("deviceApproval.waiting.code")
            XCTAssertTrue(code.waitUntilExists(timeout: 20), "掃碼後沒有到驗證碼那一頁\n\(app.debugDescription)")
            XCTAssertTrue(app.element("hostEditor.testPage").exists)
            let cancel = app.buttons["hostEditor.connectingCancel"]
            XCTAssertTrue(code.isHittable && cancel.isHittable, "不捲動看不到驗證碼或取消")
            XCTAssertLessThan(code.frame.maxY, cancel.frame.minY, "驗證碼被底部按鈕蓋住")
            cancel.tap()

            XCTAssertTrue(code.waitUntilGone(timeout: 5), "取消後還停在驗證碼那一頁")
            XCTAssertTrue(app.scrollIntoView(scan, search: .down, limit: 8, timeout: 5), "取消後沒有回到表單")
            scan.tap()
            XCTAssertTrue(code.waitUntilExists(timeout: 20), "取消後不能再掃一次")
            XCTAssertTrue(code.waitUntilGone(timeout: 60), "核准後沒有自動離開驗證碼那一頁\n\(app.debugDescription)")
            XCTAssertTrue(app.buttons["hostEditor.close"].waitUntilGone(timeout: 10), "核准後新增流程沒有收起")
            XCTAssertTrue(UITestWait.until(timeout: 10) { rows.count == before + 1 }, "核准後沒有自動完成新增\n\(app.debugDescription)")
        }

        step("連線方式填外部位址:獨立頁先確認指紋,取消回到表單,確認後接著等核准並完成") {
            let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'connections.row.'"))
            let before = rows.count
            app.buttons["connections.add"].tapWhenReady()
            app.descendants(matching: .any)["hostEditor.method.https"].firstMatch.tapWhenReady()
            let address = app.textFields["hostEditor.address"]
            XCTAssertTrue(app.scrollIntoView(address, search: .down, limit: 8, timeout: 5), "表單沒有位址欄位")
            address.tap()
            address.typeEnglish("203.0.113.5")
            let code = app.textFields["hostEditor.pairingCode"]
            XCTAssertTrue(app.scrollIntoView(code, search: .down, limit: 8, timeout: 5), "表單沒有配對碼欄位")
            code.tap()
            code.typeEnglish("PEND-0001")
            app.buttons["hostEditor.keyboardDone"].tapWhenReady()
            let test = app.buttons["hostEditor.test"]
            XCTAssertTrue(app.scrollIntoView(test, search: .down, limit: 8, timeout: 5), "表單沒有測試連線")
            test.tap()

            let trust = app.buttons["hostTrust.tlsTrust"]
            XCTAssertTrue(trust.waitUntilExists(timeout: 15), "沒有請使用者確認指紋\n\(app.debugDescription)")
            XCTAssertTrue(app.element("hostEditor.testPage").exists)
            XCTAssertTrue(app.element("hostTrust.tlsFingerprint").exists)
            app.buttons["hostTrust.tlsCancel"].tap()
            XCTAssertTrue(trust.waitUntilGone(timeout: 5), "取消後還停在確認那一頁")
            XCTAssertTrue(app.scrollIntoView(test, search: .down, limit: 8, timeout: 5), "取消後沒有回到表單")
            test.tap()
            trust.tapWhenReady(timeout: 15)
            XCTAssertTrue(app.element("deviceApproval.waiting.code").waitUntilExists(timeout: 15), "確認後沒有在同一頁等核准")
            XCTAssertTrue(app.buttons["hostEditor.close"].waitUntilGone(timeout: 40), "核准後新增流程沒有收起")
            XCTAssertTrue(UITestWait.until(timeout: 10) { rows.count == before + 1 }, "核准後沒有自動完成新增\n\(app.debugDescription)")
        }

        step("引導掃到內部位址:先問在哪裡用,設定外部位址後可以再掃") {
            openPairStep(app)
            app.buttons["guide.scan"].tapWhenReady()
            app.buttons["guide.option.away"].tapWhenReady(timeout: 15)
            XCTAssertFalse(app.buttons["guide.option.relay"].exists, "沒有提供中繼的情境不該列中繼模式")
            app.buttons["guide.option.publicAddress"].tapWhenReady()
            let address = app.textFields["guide.field.publicAddress"]
            address.tapWhenReady()
            address.typeEnglish("10.0.0.5")
            XCTAssertTrue(app.staticTexts["guide.publicAddress.problem"].waitUntilExists(timeout: 5), "填內部位址沒有提醒")
            XCTAssertFalse(app.buttons["guide.next"].isEnabled)
            address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
            address.typeEnglish("203.0.113.5")
            app.buttons["guide.next"].tapWhenReady()
            let command = app.staticTexts["purrdr https set 203.0.113.5:47821 --listen-port 47821"]
            XCTAssertTrue(command.waitUntilExists(timeout: 5), "沒有可拷貝的指令\n\(app.debugDescription)")
            app.buttons["guide.scan"].tapWhenReady()
            app.buttons["guide.option.sameNetwork"].tapWhenReady(timeout: 15)
            let waiting = app.element("deviceApproval.waiting.code")
            XCTAssertTrue(waiting.waitUntilExists(timeout: 20), "選只在家裡後沒有繼續配對")
            app.buttons["guide.connectingCancel"].tapWhenReady()
            XCTAssertTrue(app.buttons["guide.option.sameNetwork"].waitUntilExists(timeout: 5), "取消後沒有回到在哪裡用")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(command.waitUntilExists(timeout: 5), "返回後沒有回到主機步驟")

            app.buttons["guide.enterManually"].tapWhenReady()
            let code = app.textFields["guide.field.pairingCode"]
            // 配對頁可能已經展開手動輸入,也可能要自己點開:等其中一個出現再決定。
            _ = UITestWait.until(timeout: 10) { code.existsWithoutIdle || app.buttons["Enter It Manually"].firstMatch.existsWithoutIdle }
            if !code.exists { app.openManualPairing() }
            XCTAssertEqual(app.textFields["guide.field.pairAddress"].value as? String, "203.0.113.5")
            code.tapWhenReady()
            code.typeEnglish("PEND-0001")
            app.buttons["guide.next"].tap()
            let trust = app.buttons["guide.trustTLS"]
            XCTAssertTrue(trust.waitUntilExists(timeout: 15), "外部位址沒有請使用者確認指紋\n\(app.debugDescription)")
            XCTAssertTrue(app.element("guide.tlsFingerprint").exists)
            app.buttons["guide.trustTLSCancel"].tap()
            XCTAssertTrue(trust.waitUntilGone(timeout: 5))
            // 配對頁可能已經展開手動輸入,也可能要自己點開:等其中一個出現再決定。
            _ = UITestWait.until(timeout: 10) { code.existsWithoutIdle || app.buttons["Enter It Manually"].firstMatch.existsWithoutIdle }
            if !code.exists { app.openManualPairing() }
            XCTAssertEqual(code.value as? String, "PEND-0001", "取消後配對碼不見了")
            app.buttons["guide.next"].tapWhenReady()
            trust.tapWhenReady(timeout: 15)
            XCTAssertTrue(waiting.waitUntilExists(timeout: 15), "確認指紋後沒有接著等核准")
            XCTAssertTrue(app.buttons["guide.save"].waitUntilExists(timeout: 30), "核准後沒有自動連上")
        }
    }

    // MARK: - 輔助

    /// 從主機清單的「＋」(不在清單時先從「⋯」選單開)開引導，選 HTTPS、Linux，到配對那一頁。
    @MainActor
    private func openPairStep(_ app: XCUIApplication) {
        // 已在主機清單(例如取消上一段引導後)就直接用「＋」。
        // 上一段引導的 sheet 收掉後,停在主機清單(有「＋」)或別的 tab(有 tab bar)。
        _ = UITestWait.until(timeout: 10) {
            !app.buttons["guide.next"].existsWithoutIdle && (app.buttons["hosts.add"].existsWithoutIdle || app.tabBars.firstMatch.existsWithoutIdle)
        }
        if !app.buttons["hosts.add"].exists {
            app.openSettingsTab()
        }
        let add = app.buttons["hosts.add"]
        XCTAssertTrue(add.waitUntilExists(timeout: 5))
        add.tap()
        app.buttons["guide.option.linux"].tapWhenReady()
        app.buttons["guide.option.https"].tapWhenReady()
        app.buttons["guide.next"].tapWhenReady()
        XCTAssertTrue(app.buttons["Enter It Manually"].firstMatch.waitUntilExists(timeout: 5), "沒有到配對那一頁")
    }

    /// 手動輸入位址與配對碼，按下一步開始測試連線。
    @MainActor
    private func pairManually(_ app: XCUIApplication, code: String) {
        openPairStep(app)
        app.openManualPairing()
        let address = app.textFields["guide.field.pairAddress"]
        address.tapWhenReady()
        address.typeEnglish("studio.tail1234.ts.net")
        let field = app.textFields["guide.field.pairingCode"]
        field.tap()
        field.typeEnglish(code)
        app.buttons["guide.next"].tap()
    }
}

