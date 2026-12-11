import XCTest

/// 主機 tab 的選單階層(#742,方案 B「攤平首頁」),XXXL 字級:首頁一頁長 List,通知、Agent 與主機同步的開關直接在首頁,
/// 低頻的收進各子頁(設定最多 3 層);帳號與設定裡沒有主機通知;沒登入帳號時通知與主機同步顯示「需要登入帳號」。
final class HostMenuUITests: XCTestCase {
    static let xxxl = "UICTContentSizeCategoryXXXL"
    static let seededHost = "5EED0000-0000-4000-8000-000000000001"

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    /// 由上到下依序找到每個元素:只往下捲,所以順序錯了(要往回捲才找得到)就會失敗。
    @MainActor
    private func assertTopToBottomOrder(_ app: XCUIApplication, _ ids: [(String, XCUIElement)], file: StaticString = #filePath, line: UInt = #line) {
        for (name, element) in ids {
            XCTAssertTrue(app.scrollIntoView(element, search: .down, limit: 12, timeout: 3), "往下捲沒有依序找到 \(name)", file: file, line: line)
        }
    }

    /// 首頁的區塊順序:狀態 → 通知 › → Agent › → 工具 → 主機 → 移除主機(最底);主機同步在帳號頁(#853);名稱與外觀、連線方式各一列,點進第 3 層頁。
    @MainActor
    func testHomeSectionOrderAtXXXL() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember, .seedHost], contentSize: Self.xxxl)
        app.openHostDetail()
        XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "沒有連線狀態")
        assertTopToBottomOrder(app, [
            ("連線狀態", app.element("hosts.status")),
            ("通知列", app.element("hosts.notifications")),
            ("Agent 列", app.element("hosts.agents")),
            ("登入 Shell", app.buttons["hosts.tool.loginShell"]),
            ("分享", app.buttons["hosts.share"]),
            ("主機服務", app.element("hosts.hostService")),
            ("名稱與外觀", app.element("hosts.nameAndAppearance")),
            ("連線方式", app.buttons["hosts.connection"]),
            ("移除主機", app.buttons["hosts.delete"]),
        ])
        for gone in ["hosts.settings", "hosts.edit", "hosts.settings.page"] {
            XCTAssertFalse(app.element(gone).exists, "舊入口 \(gone) 還在")
        }
    }

    /// SSH 主機也顯示主機服務版本與有新版的更新入口(#886):更新走 app 內的更新鈕,不出現「到主機貼指令」的說明。
    @MainActor
    func testSSHHostShowsServiceVersionAndInAppUpdateWithoutPasteCommands() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost])
        app.openHostDetail()
        let hostID = app.element("hosts.status")
        XCTAssertTrue(hostID.waitUntilExists(timeout: 10))

        let service = app.element("hosts.hostService")
        XCTAssertTrue(app.scrollIntoView(service, search: .down, limit: 12, timeout: 5), "主機頁沒有主機服務列")
        service.tap()

        let version = app.element("hostStatus.hostService.version")
        XCTAssertTrue(app.scrollIntoView(version, search: .down, limit: 12, timeout: 10), "沒有顯示主機服務版本")
        XCTAssertTrue(app.element("hostStatus.hostService.latest").exists, "沒有顯示最新版本")
        XCTAssertTrue(app.buttons["hostStatus.hostService.update"].waitUntilExists(timeout: 5), "有新版時沒有 app 內更新鈕")
        // 主機服務區沒有「怎麼更新」(貼指令)的入口。
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hosts.update.")).firstMatch.exists, "SSH 主機不該叫人貼指令更新")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hostServiceUpdate.command.")).firstMatch.exists, "不該出現貼指令的說明")
        XCTAssertFalse(app.element("hostServiceUpdate.explanation").exists, "不該出現貼指令的說明頁")

        step("維護區(還原筆記,#1264):沒同意過不出現;同意後收在「More Options」,展開才看得到還原") {
            XCTAssertFalse(app.element("hosts.maintenance").exists, "還沒同意寫入筆記,不該有維護區")
            // 在這台主機的 ledger 聊天略過註記並同意,維護區才有東西可還原。
            app.goBackOnePage()
            app.goBackOnePage()
            app.openTab(.chats)
            app.openConversation(paneID: "w1:p1", host: Self.seededHost)
            let note = app.element("youShouldKnow.note")
            XCTAssertTrue(note.waitUntilExists(timeout: 15), "ledger 沒有註記")
            app.buttons["youShouldKnow.dismiss"].tap()
            let allow = app.alerts.firstMatch.buttons["Allow"].firstMatch
            XCTAssertTrue(allow.waitUntilExists(timeout: 5), "略過註記沒有詢問同意")
            allow.tap()
            XCTAssertTrue(note.waitUntilGone(timeout: 10), "略過後註記沒有消失")
            app.goBackOnePage()
            app.openHostDetail()
            let serviceRow = app.element("hosts.hostService")
            XCTAssertTrue(app.scrollIntoView(serviceRow, search: .down, limit: 12, timeout: 5), "主機頁沒有主機服務列")
            serviceRow.tap()
            let maintenance = app.element("hosts.maintenance")
            XCTAssertTrue(app.scrollIntoView(maintenance, search: .down, limit: 14, timeout: 10), "同意後主機服務頁沒有維護區")
            XCTAssertTrue(app.staticTexts["More Options"].exists, "維護區沒有收在「More Options」")
            XCTAssertFalse(app.buttons["settings.youShouldKnow.undo"].exists, "還原不該在展開前就看得到")
            print("DBGM before \(maintenance.frame) value=\(String(describing: maintenance.value)) type=\(maintenance.elementType.rawValue)")
            maintenance.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            print("DBGM after value=\(String(describing: maintenance.value)) undoExists=\(app.buttons["settings.youShouldKnow.undo"].exists)")
            print("DBGTREE \(app.debugDescription)")
            let undo = app.buttons["settings.youShouldKnow.undo"]
            // 先等展開的內容出現再捲:展開動畫中就開始滑,滑動會把這一列在動畫中蓋掉,之後一直找不到。
            if !undo.waitUntilExists(timeout: 5) { print("DBGTREE \(app.debugDescription)") }
            XCTAssertTrue(undo.waitUntilExists(timeout: 5), "展開後沒有還原")
            XCTAssertTrue(app.scrollIntoView(undo, search: .down, limit: 6, timeout: 5), "展開後看不到還原")
        }
    }

    /// 通知與 Agent 的開關在首頁就能切換:開通知(先確認安裝)、展開種類、傳測試通知;關掉 Codex 後用量區不再列它。
    @MainActor
    func testNotificationsAndAgentSwitchesWorkOnHomeAtXXXL() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember, .seedHost], contentSize: Self.xxxl)
        let host = PushSettingsUITests.seededHost
        app.openHostDetail()
        app.openHostNotifications()

        step("通知:開關在通知子頁,開啟前先確認") {
            let toggle = app.switches["hosts.notifications.toggle"]
            XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 12, timeout: 5), "通知子頁沒有通知開關")
            XCTAssertFalse(app.element("hosts.notifications.signIn").exists, "已登入不該要求登入")
            toggle.tapSwitchControl()
            let install = app.alerts.buttons["settings.push.install"].firstMatch
            XCTAssertTrue(install.waitUntilExists(timeout: 10), "沒有先確認安裝外掛")
            install.tap()
            toggle.expectValue("Notifications On")
        }

        step("通知種類:勾選列直接在子頁,不用展開") {
            let kinds = app.element("hosts.notifications.kinds")
            XCTAssertTrue(app.scrollIntoView(kinds, search: .down, limit: 6, timeout: 5), "開啟後沒有通知種類")
            let daily = app.switches["hosts.push.\(host).kind.daily_limit_reached"]
            XCTAssertTrue(app.scrollIntoView(daily, search: .down, limit: 6, timeout: 5), "沒有種類開關")
            let queue = app.switches["hosts.push.\(host).kind.queue_paused"]
            XCTAssertTrue(queue.isEnabled, "SSH 主機也經主機服務,只給 HTTPS 的種類應該可以開(#932)")
        }

        step("測試通知:結果在子頁的列上") {
            let test = app.buttons["hosts.push.\(host).test"].firstMatch
            XCTAssertTrue(app.scrollIntoView(test, search: .down, limit: 6, timeout: 5), "開啟後沒有「傳送測試通知」")
            test.tap()
            XCTAssertTrue(app.element("hosts.push.\(host).test.result").waitUntilExists(timeout: 10), "測試通知沒有結果")
            XCTAssertFalse(app.alerts.firstMatch.exists, "測試通知結果不該彈 alert")
        }

        step("Agent:設定 › 主機 › Agent 列表頁直接關掉 Codex(#1148:開關在列表列上)") {
            app.goBackOnePage()
            app.openHostAgentsList()
            let codex = app.switches["hosts.agents.codex"]
            XCTAssertTrue(app.scrollIntoView(codex, search: .both, limit: 10, timeout: 10), "Agent 列表頁沒有 Codex 開關")
            XCTAssertTrue(codex.setSwitch(to: "0"), "Codex 開關沒有關掉")
        }
    }

    /// Antigravity 手機核准(#970):設定 › 主機 › Agent › Antigravity 的開關,開啟前先講清楚「主機上看不到提問」,同意後才開;關閉也要確認。
    @MainActor
    func testAntigravityPhoneApprovalConsentAndToggle() {
        let app = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost], contentSize: Self.xxxl)
        app.openHostDetail()
        app.openHostAgent("agy")

        let toggle = app.switches["hostStatus.antigravityHook.toggle"]
        XCTAssertTrue(app.scrollIntoView(toggle, search: .down, limit: 8, timeout: 10), "Antigravity 詳細頁沒有手機核准開關")
        toggle.expectValue("0")

        step("開啟前先同意:說明指令會先問手機、主機上看不到提問;同意後才開") {
            toggle.tapSwitchControl()
            let confirm = app.buttons["hostStatus.antigravityHook.consent.agree"].firstMatch
            XCTAssertTrue(confirm.waitUntilExists(timeout: 10), "開啟前沒有同意畫面")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "no question")).firstMatch.exists, "同意畫面沒有說明主機上看不到提問")
            XCTAssertEqual(toggle.value as? String, "0", "同意前不該已經開啟")
            confirm.tap()
            toggle.expectValue("1")
            toggle.tapSwitchControl()
            let off = app.buttons["hostStatus.antigravityHook.confirm"].firstMatch
            XCTAssertTrue(off.waitUntilExists(timeout: 10), "關閉前沒有確認")
            off.tap()
            toggle.expectValue("0")
        }

        step("Claude Code hook(#1002):確認對話框按下去真的會送出,開關跟著變") {
            app.expandHostAgent("claude")
            let claude = app.switches["hostStatus.claudeHook.toggle"]
            XCTAssertTrue(app.scrollIntoView(claude, search: .both, limit: 10, timeout: 10), "Claude Code 展開內沒有 hook 開關")
            // Demo 主機的 hook 一開始就是開的:先關(關閉確認),再開(開啟確認)
            claude.expectValue("1")
            claude.tapSwitchControl()
            let off = app.buttons["hostStatus.claudeHook.confirm"].firstMatch
            XCTAssertTrue(off.waitUntilExists(timeout: 10), "關閉前沒有確認")
            off.tap()
            claude.expectValue("0")
            claude.tapSwitchControl()
            let confirm = app.buttons["hostStatus.claudeHook.consent.agree"].firstMatch
            XCTAssertTrue(confirm.waitUntilExists(timeout: 10), "開啟前沒有確認")
            confirm.tap()
            claude.expectValue("1")
        }
    }

    /// 舊的 SSH 主機(舊版 app 升級上來、主機服務太舊):第一次開主機頁自動開安裝 sheet,關閉後不再自動問,
    /// 主機服務頁仍有「安裝或更新主機服務」入口(#778、#779)。
    @MainActor
    func testOutdatedSSHHostIsOfferedHostServiceInstallOnce() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .demoOutdatedHostService], contentSize: Self.xxxl)
        app.openSettingsTab()
        let row = app.settingsHostRow(nil)
        XCTAssertTrue(row.waitUntilExists(timeout: 10), "設定根頁沒有主機")
        app.scrollIntoView(row, timeout: 5)
        row.tap()

        step("第一次:自動開安裝 sheet,關閉後回到主機頁") {
            let screen = app.element("hostServiceInstall.done")
            let agree = app.buttons["hostServiceInstall.agree"]
            XCTAssertTrue(UITestWait.until(timeout: 20) { screen.exists || agree.exists }, "舊主機沒有自動開安裝 sheet")
            app.buttons["hostServiceInstall.close"].tapWhenReady()
            XCTAssertTrue(app.element("hosts.status").waitUntilExists(timeout: 10), "關閉後沒有回到主機頁")
        }

        step("關閉後不再自動問,但主機服務頁還有安裝入口") {
            XCTAssertFalse(app.element("hostServiceInstall.done").exists, "關閉後又自動開了安裝 sheet")
            let service = app.element("hosts.hostService")
            XCTAssertTrue(app.scrollIntoView(service, search: .down, limit: 12, timeout: 5), "主機頁沒有主機服務列")
            service.tap()
            let install = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hosts.install.'")).firstMatch
            XCTAssertTrue(install.waitUntilExists(timeout: 10), "主機服務頁沒有安裝或更新入口")
            // 版本與更新資訊讀到後(#886),SSH 主機仍只走 app 內流程,不給貼指令的「怎麼更新」。
            XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hosts.update.")).firstMatch.exists, "SSH 主機不該叫人貼指令更新")
        }
    }

    /// 「主機」區:名稱與外觀(名稱、圖示)是同一頁;連線方式是第 3 層頁,沒有名稱與圖示;移除主機要確認。
    @MainActor
    func testHostSectionNameAdvancedConnectionAndRemoveAtXXXL() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost], contentSize: Self.xxxl)
        app.openHostDetail()

        step("名稱與外觀頁:圖示與名稱同一頁,改名按 return 儲存並返回") {
            let row = app.element("hosts.nameAndAppearance")
            XCTAssertTrue(app.scrollIntoView(row, search: .down, limit: 12, timeout: 5), "主機頁沒有名稱與外觀列")
            XCTAssertFalse(app.buttons["hostEditor.icon.board"].exists, "主機頁不該直接看到圖示")
            row.tap()
            let board = app.buttons["hostEditor.icon.board"]
            XCTAssertTrue(app.scrollIntoView(board, search: .down, limit: 8, timeout: 5), "名稱與外觀頁沒有圖示")
            board.tap()
            XCTAssertTrue(board.isSelected, "點圖示後沒有選中")
            let name = app.textFields["hosts.name"]
            XCTAssertTrue(app.scrollIntoView(name, search: .up, limit: 8, timeout: 5), "名稱與外觀頁沒有名稱欄")
            XCTAssertEqual(name.value as? String, "Studio Mac")
            XCTAssertTrue(app.focusTextField(name), "名稱欄沒有取得焦點")
            name.typeEnglish(String(repeating: XCUIKeyboardKey.delete.rawValue, count: ((name.value as? String) ?? "").count))
            name.typeEnglish("Office Mac")
            app.keyboards.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Office Mac"].waitUntilExists(timeout: 10), "詳細頁的標題沒有換成新名稱")
        }

        step("首頁沒有「進階」(還原筆記搬到主機服務頁的維護區,Codex 啟動器在 Agent 頁)") {
            XCTAssertFalse(app.element("hosts.advanced").exists, "首頁不該再有進階")
        }

        step("連線方式頁(第 3 階)與連線設定 sheet:沒有名稱與圖示,只有連線的東西") {
            let connection = app.buttons["hosts.connection"]
            XCTAssertTrue(app.scrollIntoView(connection, search: .up, limit: 12, timeout: 5), "首頁沒有連線方式")
            app.openConnectionSettings()
            for raw in ["tailscaleSSH", "openSSH", "https"] {
                XCTAssertTrue(app.descendants(matching: .any)["hostEditor.method.\(raw)"].firstMatch.exists, "沒有連線方式 \(raw)")
            }
            XCTAssertFalse(app.textFields["hostEditor.name"].exists, "連線設定不該有名稱欄")
            XCTAssertFalse(app.buttons["hostEditor.icon.board"].exists, "連線設定不該有圖示")
            XCTAssertTrue(app.buttons["hostEditor.save"].exists, "連線設定右上是儲存")
            app.buttons["hostEditor.close"].tap()
            XCTAssertTrue(app.navigationBars["Connection Settings"].waitUntilGone(timeout: 5), "沒有關掉連線設定 sheet")
            app.goBackOnePage()
            // 回到主機頁:捲動位置停在連線方式那一列(最上面的連線狀態不在畫面上,lazy 清單查不到)。
            XCTAssertTrue(connection.waitUntilExists(timeout: 5), "沒有回到主機頁")
        }

        step("移除主機:只有最底一個入口,要先確認") {
            let remove = app.buttons["hosts.delete"]
            XCTAssertTrue(app.scrollIntoView(remove, search: .down, limit: 14, timeout: 5), "首頁最底沒有移除主機")
            remove.tap()
            let confirm = app.buttons["hosts.delete.confirm"].firstMatch
            XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "移除主機要先確認")
            app.otherElements["PopoverDismissRegion"].firstMatch.tap()
            XCTAssertTrue(confirm.waitUntilGone(timeout: 5))
            XCTAssertTrue(remove.exists, "取消後主機還在")
            XCTAssertLessThan(remove.frame.minX, app.frame.midX, "移除主機列要置左")
        }
    }

    /// 用量(#743、#1267),XXXL:用量只有設定根頁的「用量」頁,圓環卡(週期與重置時間)不被截斷;主機首頁沒有用量區。
    @MainActor
    func testUsageRingCardsInPlaceAtXXXL() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost], contentSize: Self.xxxl)
        app.openHostDetail()
        XCTAssertFalse(app.element("usage.card.claudeCode.fiveHour").exists, "主機首頁不該有用量圓環卡(#1267)")
        XCTAssertFalse(app.element("usage.agent").exists, "主機首頁不該有用量區的 Agent 選擇")
        app.goBackOnePage()

        step("用量頁:Claude 經 API 直接是圓環卡,每個帳號一組,Codex 也在") {
            app.openUsagePage()
            let claude = app.element("usage.card.claudeCode.fiveHour")
            XCTAssertTrue(app.scrollIntoView(claude, search: .down, limit: 10, timeout: 10), "用量頁沒有 Claude Code 圓環卡")
            let card = app.element("usage.card.codex.fiveHour")
            XCTAssertTrue(app.scrollIntoView(card, search: .both, limit: 10, timeout: 10), "用量頁沒有 Codex 5 小時圓環卡")
            XCTAssertTrue(card.label.hasPrefix("Codex, 5 Hours, "), "圓環卡的 VoiceOver 句子不對:\(card.label)")
            XCTAssertTrue(card.label.contains("used"), "圓環卡沒有寫已用:\(card.label)")
            XCTAssertTrue(card.label.contains("Resets"), "圓環卡沒有重置時間:\(card.label)")
            XCTAssertLessThanOrEqual(card.frame.maxX, app.frame.maxX, "XXXL 時圓環卡超出螢幕")
            XCTAssertGreaterThanOrEqual(card.frame.minX, app.frame.minX, "XXXL 時圓環卡超出螢幕")
            XCTAssertTrue(app.element("usage.card.codex.week").waitUntilExists(timeout: 5), "Codex 沒有 7 天圓環卡")
            XCTAssertLessThan(card.frame.minY, app.element("usage.card.codex.week").frame.minY, "5 小時要排在 7 天前面")
        }
    }

    /// 用量頁空狀態(#1267):沒有任何主機時說明下一步,一鍵到新增主機(深度不超過 3 層)。
    @MainActor
    func testUsageEmptyStateGuidesToAddHost() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingNoHosts])
        app.openUsagePage()
        XCTAssertTrue(app.element("crossHostUsage.empty").waitUntilExists(timeout: 10), "空狀態沒有說明")
        let add = app.buttons["crossHostUsage.addHost"].firstMatch
        XCTAssertTrue(app.scrollIntoView(add, search: .down) || add.exists, "空狀態沒有一鍵到達的下一步")
        add.tap()
        XCTAssertTrue(app.staticTexts["guide.title"].waitUntilExists(timeout: 10), "沒有開出新增主機引導")
    }

    /// 帳號與設定沒有主機通知的開關、種類與測試通知,只留帳號層級的「通知裝置」。
    @MainActor
    func testAccountHasNoHostNotificationsAtXXXL() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember, .seedHost], contentSize: Self.xxxl)
        app.openAccountSheet()
        let devices = app.element("member.pushDevices")
        XCTAssertTrue(app.scrollSheet("sheet.account", to: devices, search: .down, timeout: 10), "帳號頁沒有通知裝置")
        XCTAssertFalse(app.element("account.notifications").exists, "帳號頁還有通知入口")
        XCTAssertFalse(app.switches["account.push.\(PushSettingsUITests.seededHost)"].exists, "帳號頁還有主機通知開關")
        XCTAssertFalse(app.buttons["account.push.\(PushSettingsUITests.seededHost).test"].exists, "帳號頁還有測試通知")
    }

    /// 沒登入帳號:通知顯示「需要登入帳號」,沒有開關;點「登入」在同一個堆疊推入帳號頁,返回回到通知子頁(主機同步在帳號頁,#853)。
    @MainActor
    func testSignedOutShowsSignInPromptsAtXXXL() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingNoMember, .seedHost], contentSize: Self.xxxl)
        app.openHostDetail()

        step("通知:需要登入帳號,沒有開關") {
            app.openHostNotifications()
            let signIn = app.buttons["hosts.notifications.signIn"]
            XCTAssertTrue(app.scrollIntoView(signIn, search: .down, limit: 12, timeout: 5), "通知區沒有「需要登入帳號」的登入鈕")
            XCTAssertFalse(app.switches["hosts.notifications.toggle"].exists, "沒登入不該有通知開關")
            app.goBackOnePage()
        }

        step("主機首頁沒有主機同步") {
            XCTAssertFalse(app.buttons["hosts.sync.signIn"].exists, "主機首頁不該有主機同步的登入鈕")
            XCTAssertFalse(app.switches["hosts.sync"].exists, "主機首頁不該有主機同步開關")
        }

        step("點登入開登入 sheet(不推設定堆疊),關閉後回到通知子頁") {
            app.openHostNotifications()
            let signIn = app.buttons["hosts.notifications.signIn"]
            XCTAssertTrue(app.scrollIntoView(signIn, search: .down, limit: 12, timeout: 5), "通知子頁沒有登入鈕")
            signIn.tap()
            XCTAssertTrue(app.element("account.signedOut").waitUntilExists(timeout: 10), "沒有開出登入 sheet")
            app.buttons["member.signIn.cancel"].tap()
            XCTAssertTrue(app.buttons["hosts.notifications.signIn"].waitUntilExists(timeout: 5), "關閉 sheet 後沒有回到通知子頁")
        }
    }

    /// 已登入:主機同步開關只在帳號頁(#853),主機首頁沒有;通知子頁沒有登入提示。
    @MainActor
    func testSignedInShowsSwitchesNotPromptsAtXXXL() {
        let app = XCUIApplication.launchUITesting(flags: [.uiTestingPlusMember, .seedHost], contentSize: Self.xxxl)
        app.openAccount()
        app.waitForAccountSheet()
        let sync = app.switches["account.hostSync"]
        XCTAssertTrue(app.scrollSheet("sheet.account", to: sync, search: .down, timeout: 10), "已登入的帳號頁沒有主機同步開關")
        app.openHostDetail()
        XCTAssertFalse(app.switches["account.hostSync"].exists, "主機首頁不該有主機同步開關")
        XCTAssertFalse(app.buttons["hosts.sync.signIn"].exists)
        XCTAssertFalse(app.buttons["hosts.notifications.signIn"].exists)
        app.openHostNotifications()
        XCTAssertFalse(app.buttons["hosts.notifications.signIn"].exists, "已登入的通知子頁不該有登入提示")
    }
}

extension XCUIElement {
    /// 列有文字時列中心點到的是標籤、不會切換:點列裡真正的開關元素。
    @MainActor
    func tapSwitchControl() {
        let control = switches.firstMatch
        (control.exists ? control : self).tap()
    }

    /// 點這個元素,直到 `result` 出現(#972):點擊可能落在控制項還 disabled、鍵盤正在收起或重繪之前,
    /// 沒有任何反應也不報錯;以「結果出現」當訊號,沒出現就等它可點後再點一次(最多 `attempts` 次)。
    @MainActor
    func tapSwitchUntil(_ result: XCUIElement, attempts: Int = 3, perAttempt: TimeInterval = 6) -> Bool {
        for _ in 0..<attempts {
            _ = UITestWait.until(timeout: 5) { existsWithoutIdle && isEnabled }
            tapSwitchControl()
            if result.waitUntilExists(timeout: perAttempt) { return true }
        }
        return false
    }

    /// 同上,給一般按鈕:點下去直到 `result` 出現。
    @MainActor
    func tapUntil(_ result: XCUIElement, attempts: Int = 3, perAttempt: TimeInterval = 5) -> Bool {
        for _ in 0..<attempts {
            _ = UITestWait.until(timeout: 5) { existsWithoutIdle && isHittable }
            tap()
            if result.waitUntilExists(timeout: perAttempt) { return true }
        }
        return false
    }
}
