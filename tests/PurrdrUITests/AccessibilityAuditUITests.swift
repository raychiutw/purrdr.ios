import XCTest

/// 無障礙總稽核(#35):以 Demo 主機逐一打開主要畫面，跑 Xcode 的 accessibility audit(`performAccessibilityAudit`)。
///
/// 預設字級跑全部稽核類型;AX5(`AccessibilityXXXL`)再跑一次，看 Dynamic Type 與文字截斷。
/// 確定是系統元件造成或屬於誤報的問題，在 `AccessibilityAuditExclusions` 逐筆寫明理由後排除;其餘一律算失敗。
/// iPad 的稽核在 `IPadLayoutUITests`。
final class AccessibilityAuditUITests: XCTestCase {
    static let ax5 = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUp() {
        continueAfterFailure = true
    }

    // MARK: - Agent 列表

    @MainActor
    func testAgentListSpaces() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            XCTAssertTrue(app.slowlyReveal(app.element("spaces.tab.demo/w3:t1")))
            try audit(app, "Agent 列表(Spaces)", contentSize: size)
            app.terminate()
        }
    }

    /// 沒有主機的空狀態(#332)。
    @MainActor
    func testAgentListNoHosts() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(flags: [.uiTestingNoHosts], contentSize: size)
            XCTAssertTrue(app.element("agentList.addHost").waitUntilExists(timeout: 15))
            try audit(app, "Agent 列表(沒有主機)", contentSize: size)
            app.terminate()
        }
    }

    /// 版面圖(Spaces 點有多個 pane 的 Tab,#275)。
    @MainActor
    func testLayout() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            // w3 的 Tab 列在長列表下方(lazy):先露出它,再點(同 SpacesUITests)。
            XCTAssertTrue(app.reveal(app.element("spaces.tab.demo/w3:t1")))
            let tab = app.element("spaces.tab.demo/w3:t1")
            XCTAssertTrue(tab.waitUntilExists(timeout: 5))
            tab.tap()
            XCTAssertTrue(app.buttons["layout.block.w3:p2"].waitUntilExists(timeout: 5))
            try audit(app, "版面圖", contentSize: size)
            app.terminate()
        }
    }

    // MARK: - 對話

    @MainActor
    private func openChat(_ paneID: String, in app: XCUIApplication) -> XCUIElement {
        app.openConversation(paneID: paneID)
        let text = app.element("composer.text")
        XCTAssertTrue(text.waitUntilExists(timeout: 10), "沒有輸入框")
        return text
    }

    @MainActor
    func testConversationNeedsYou() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            _ = openChat("w2:p1", in: app)
            XCTAssertTrue(app.element("approval.card").waitUntilExists(timeout: 15))
            try audit(app, "對話(需要你、subagent)", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testConversationWithNoteCard() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            _ = openChat("w1:p1", in: app)
            XCTAssertTrue(app.element("youShouldKnow.note").waitUntilExists(timeout: 15))
            try audit(app, "對話(You should know 卡片)", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testConversationWorking() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            _ = openChat("w3:p1", in: app)
            let stop = app.element("stopBar.stop")
            XCTAssertTrue(stop.waitUntilExists(timeout: 15))
            // 停止列出現時輸入卡片長高、對話跟著捲動：等版面停下再稽核。
            XCTAssertTrue(app.waitForSettledLayout([stop, app.element("conversation.working")], timeout: 5), "版面沒有停下")
            try audit(app, "對話(工作中)", contentSize: size)
            // 工作中指示在輸入卡片正上方的漸層帶：不論 audit 有沒有回報，都以截圖量實際對比(#220)。
            let workingLabel = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Writing'")).firstMatch
            XCTAssertTrue(workingLabel.exists, "沒有工作中指示")
            let contrast = measuredTextContrast(workingLabel) ?? 0
            XCTAssertGreaterThanOrEqual(contrast, 4.5, "工作中指示的實際對比只有 \(contrast)")

            // 強制結束的確認對話框(#220)。
            stop.press(forDuration: 1.0)
            let menuItem = app.buttons["Force Quit…"]
            XCTAssertTrue(menuItem.waitUntilExists(timeout: 5), "長按沒有強制結束的選項")
            menuItem.tap()
            let confirm = app.buttons["stopBar.forceQuit.confirm"].firstMatch
            XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "沒有強制結束的確認對話框")
            XCTAssertTrue(app.waitForSettledLayout([confirm], timeout: 5), "確認對話框沒有停下")
            try audit(app, "強制結束確認", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testSlashMenuAndPanels() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            let text = openChat("w1:p1", in: app)
            text.tap()
            text.typeEnglish("/")
            XCTAssertTrue(app.element("slash.row.demo-kit:changelog").waitUntilExists(timeout: 10))
            // 選單出現時輸入列上方的元素還在收合、玻璃在淡入：等版面停下再稽核(#249:量到的是動畫中被蓋住一半的加入圖片鈕)。
            let menu = app.element("slash.menu")
            XCTAssertTrue(app.waitForSettledLayout([menu, app.element("composer.attach"), text], timeout: 5), "版面沒有停下")
            try audit(app, "slash 選單", contentSize: size)
            text.typeEnglish("model")
            app.element("slash.row.model").tap()
            app.element("composer.send").tap()
            let panel = app.element("panel.bar")
            XCTAssertTrue(panel.waitUntilExists(timeout: 10))
            // 收起鍵盤後對話還在捲回最新一列：等版面停下再稽核(#251:AX5 量到捲動中的舊位置，截圖是另一塊)。
            XCTAssertTrue(app.waitForSettledLayout([panel, app.buttons["panel.cancel"]], timeout: 5), "版面沒有停下")
            try audit(app, "/model 面板", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testShellCommand() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            let text = openChat("w1:p1", in: app)
            text.tap()
            text.typeEnglish("!git status")
            app.element("composer.send").tap()
            XCTAssertTrue(app.element("conversation.shell").waitUntilExists(timeout: 15))
            // 送出就收起鍵盤(#329);還聚焦才點。
            app.dismissKeyboard()
            try audit(app, "! 指令", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testTerminal() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            _ = openChat("w1:p1", in: app)
            app.openConversationTerminal()
            XCTAssertTrue(app.element("terminal.screen").waitUntilExists(timeout: 10))
            try audit(app, "終端機", contentSize: size)
            app.terminate()
        }
    }

    // MARK: - Sheet

    @MainActor
    private func openMenu(_ item: String, in app: XCUIApplication) {
        switch item {
        case "menu.hosts": app.openHostDetail()
        case "menu.newChat": app.openNewChat()
        default: XCTFail("沒有這個入口 \(item)")
        }
    }

    @MainActor
    func testHostsEditorAndShare() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(flags: [.seedHost], contentSize: size)
            openMenu("menu.hosts", in: app)
            let share = app.overviewRow("hosts.share")
            XCTAssertTrue(share.exists)
            _ = app.overviewRow("hosts.delete")
            try audit(app, "主機總頁", contentSize: size)

            // 稽核可能捲動過頁面:重新找一次(lazy)再點。
            app.overviewRow("hosts.share").tap()
            XCTAssertTrue(app.element("hostShare.qr").waitUntilExists(timeout: 5))
            try audit(app, "分享主機", contentSize: size)
            // 分享是 sheet(#1266):以關閉鈕收起。
            app.buttons["hostShare.close"].tap()

            // 返回主機詳細頁後再返回設定根頁,「＋」只在根頁。
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.scrollToTopBar(containing: "hosts.add")
            XCTAssertTrue(app.buttons["hosts.add"].waitUntilExists(timeout: 5))
            app.buttons["hosts.add"].tap()
            XCTAssertTrue(app.buttons["guide.option.macOS"].waitUntilExists(timeout: 5))
            try audit(app, "新增主機", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testSettings() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.uiTesting(contentSize: size)
            app.launch()
            app.open(URL(string: "purrdr://settings")!)
            app.openAccount()
            app.waitForAccountSheet()
            try audit(app, "設定", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testPaywall() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            app.openPlusPaywall()
            // AX5 時方案卡在畫面外(List 是 lazy,不在無障礙樹),先等頁面出來再捲到方案卡。
            XCTAssertTrue(app.collectionViews.firstMatch.waitUntilExists(timeout: 15), "沒有開出付費牆")
            XCTAssertTrue(app.reveal(app.element("plus.plan.com.raychiu.purrdr.plus.monthly"), timeout: 15), "找不到月方案")
            try audit(app, "付費牆", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testSignIn() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            app.openAccount()
            // 沒登入時帳號頁先選登入或加入(#408)。
            XCTAssertTrue(app.element("account.signedOut").waitUntilExists(timeout: 10), "帳號頁沒有選擇頁")
            // 大字級下選擇頁的列在畫面外(lazy,不在 accessibility tree):先捲到看得到。
            app.scrollIntoView(app.buttons["account.entry.signIn"].firstMatch)
            XCTAssertTrue(app.buttons["account.entry.signIn"].firstMatch.waitUntilExists(timeout: 10))
            try audit(app, "登入或加入", contentSize: size)
            // 稽核可能捲動過頁面:重新捲到看得到(lazy)再點。
            app.scrollIntoView(app.buttons["account.entry.signIn"].firstMatch)
            app.buttons["account.entry.signIn"].firstMatch.tap()
            XCTAssertTrue(app.buttons["member.signIn.apple"].waitUntilExists(timeout: 10))
            try audit(app, "登入", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testWelcome() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(flags: [.showWelcome], contentSize: size)
            XCTAssertTrue(app.element("sheet.welcome").waitUntilExists(timeout: 10))
            try audit(app, "歡迎頁", contentSize: size)
            app.terminate()
        }
    }

    @MainActor
    func testNewChat() throws {
        for size in [nil, Self.ax5] {
            let app = XCUIApplication.launchAuditing(contentSize: size)
            openMenu("menu.newChat", in: app)
            XCTAssertTrue(app.element("newChat.page").waitUntilExists(timeout: 10))
            let chooseFolder = app.element("newChat.chooseFolder")
            if size == nil, chooseFolder.waitUntilExists(timeout: 5) {
                // 表單比畫面長:行落在底部玻璃與 home indicator 底下時 audit 量到的是被模糊的底色。把它拖到畫面中段再稽核。
                let window = app.windows.firstMatch.frame
                for _ in 0..<3 where chooseFolder.frame.midY > window.height * 0.7 {
                    let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -(chooseFolder.frame.midY - window.height * 0.5))))
                }
            }
            try audit(app, "新增對話", contentSize: size)
            app.terminate()
        }
    }
}
