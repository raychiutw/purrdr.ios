import XCTest

/// Codex 標題設定(#1014):設定 › 主機 › Agent › Codex 的一列。開啟前每次都先確認並說明會改的檔案、同意前不改;
/// 還原不用再問;找不到 Codex、設定檔讀不了、寫入失敗各自有白話說明。XXXL 字級。
final class CodexPaneTitleUITests: XCTestCase {
    static let xxxl = "UICTContentSizeCategoryXXXL"
    static let ax5 = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    @MainActor
    private func openCodexDetail(_ flags: [LaunchFlag], contentSize: String = xxxl) -> XCUIApplication {
        let app = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost] + flags, contentSize: contentSize)
        app.openHostDetail()
        app.openHostAgent("codex")
        let state = app.element("hostStatus.codexTitle.state")
        XCTAssertTrue(app.scrollIntoView(state, search: .down, limit: 10, timeout: 10), "Codex 詳細頁沒有「Codex 標題設定」")
        return app
    }

    /// 狀態列的文字(例:「Codex Title Setting, Off」)。
    @MainActor
    private func stateLabel(_ app: XCUIApplication) -> String {
        app.element("hostStatus.codexTitle.state").label
    }

    @MainActor
    func testTurnOnNeedsConsentThenRestore() {
        let app = openCodexDetail([])
        let turnOn = app.buttons["hostStatus.codexTitle.turnOn"]

        step("沒開:有「開啟」,沒有「還原」") {
            XCTAssertTrue(stateLabel(app).hasSuffix("Off"), "一開始應是沒開:\(stateLabel(app))")
            XCTAssertTrue(turnOn.waitUntilExists(timeout: 5), "沒有開啟鈕")
            XCTAssertFalse(app.buttons["hostStatus.codexTitle.restore"].exists, "沒開時不該有還原")
        }

        step("取消:什麼都不改") {
            turnOn.tap()
            XCTAssertTrue(app.buttons["hostStatus.codexTitle.confirmInstall"].firstMatch.waitUntilExists(timeout: 10), "開啟前沒有確認")
            XCTAssertTrue(
                app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "two files")).firstMatch.exists, "確認畫面沒有說明會改哪些檔案")
            // 對話框在這裡是浮出式(沒有 Cancel 鈕),點旁邊就是取消。
            let cancel = app.buttons["Cancel"].firstMatch
            if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap() }
            XCTAssertTrue(app.element("hostStatus.codexTitle.confirmInstall").waitUntilGone(timeout: 5), "取消後確認還在")
            XCTAssertTrue(stateLabel(app).hasSuffix("Off"), "取消後不該已開啟:\(stateLabel(app))")
        }

        step("同意:開啟(對話框按下去真的會送出,#1002),提示要重開 Codex,出現還原") {
            turnOn.tap()
            let confirm = app.buttons["hostStatus.codexTitle.confirmInstall"].firstMatch
            XCTAssertTrue(confirm.waitUntilExists(timeout: 10), "再開啟時沒有再問一次")
            confirm.tap()
            let restore = app.buttons["hostStatus.codexTitle.restore"]
            XCTAssertTrue(restore.waitUntilExists(timeout: 10), "開啟後沒有還原")
            XCTAssertTrue(stateLabel(app).hasSuffix("On"), "開啟後應顯示已開啟:\(stateLabel(app))")
            XCTAssertTrue(app.element("hostStatus.codexTitle.notice").waitUntilExists(timeout: 5), "沒有提示要重開 Codex")
            XCTAssertFalse(app.buttons["hostStatus.codexTitle.turnOn"].exists, "已開啟不該再有開啟鈕(不重複修改)")
        }

        step("還原:不用再問,回到沒開") {
            app.buttons["hostStatus.codexTitle.restore"].tap()
            XCTAssertTrue(turnOn.waitUntilExists(timeout: 10), "還原後沒有回到可開啟")
            XCTAssertTrue(stateLabel(app).hasSuffix("Off"), "還原後應是沒開:\(stateLabel(app))")
            XCTAssertFalse(app.buttons["hostStatus.codexTitle.confirmInstall"].exists, "還原不該再問")
        }
    }

    @MainActor
    func testCodexNotFoundExplainsAndOffersNothing() {
        let app = openCodexDetail([.demoCodexTitleNotFound])

        XCTAssertTrue(app.element("hostStatus.codexTitle.missing").waitUntilExists(timeout: 10), "找不到 Codex 沒有說明")
        XCTAssertFalse(app.buttons["hostStatus.codexTitle.turnOn"].exists, "找不到 Codex 不該能開啟")
    }

    @MainActor
    func testUnreadableConfigExplainsAndOffersNothing() {
        let app = openCodexDetail([.demoCodexTitleUnreadable])

        XCTAssertTrue(app.element("hostStatus.codexTitle.unreadable").waitUntilExists(timeout: 10), "設定檔讀不了沒有說明")
        XCTAssertFalse(app.buttons["hostStatus.codexTitle.turnOn"].exists, "設定檔讀不了不該能開啟")
    }

    @MainActor
    func testInstallFailureShowsReasonAndStaysOff() {
        let app = openCodexDetail([.demoCodexTitleInstallFails])

        app.buttons["hostStatus.codexTitle.turnOn"].tap()
        app.buttons["hostStatus.codexTitle.confirmInstall"].firstMatch.tap()

        XCTAssertTrue(app.element("hostStatus.codexTitle.actionError").waitUntilExists(timeout: 10), "寫入失敗沒有說明")
        XCTAssertTrue(stateLabel(app).hasSuffix("Off"), "失敗後仍應是沒開:\(stateLabel(app))")
        XCTAssertTrue(app.buttons["hostStatus.codexTitle.turnOn"].exists, "失敗後要能再試一次")
    }

    @MainActor
    func testAlreadyEnabledByPurrdrOffersRestoreOnly() {
        let app = openCodexDetail([.demoCodexTitleEnabled])

        XCTAssertTrue(app.buttons["hostStatus.codexTitle.restore"].waitUntilExists(timeout: 10), "已開啟(Purrdr 加的)沒有還原")
        XCTAssertTrue(stateLabel(app).hasSuffix("On"), "起始應是已開啟:\(stateLabel(app))")
        XCTAssertFalse(app.buttons["hostStatus.codexTitle.turnOn"].exists, "已開啟不該再有開啟鈕")
        app.buttons["hostStatus.codexTitle.restore"].tap()
        XCTAssertTrue(app.buttons["hostStatus.codexTitle.turnOn"].waitUntilExists(timeout: 10), "還原後沒有回到可開啟")
    }

    @MainActor
    func testUserConfiguredCannotBeRestored() {
        let app = openCodexDetail([.demoCodexTitleUserConfigured])

        XCTAssertTrue(app.element("hostStatus.codexTitle.onHint").waitUntilExists(timeout: 10), "沒有已開啟的說明")
        XCTAssertTrue(stateLabel(app).hasSuffix("On"), "起始應是已開啟:\(stateLabel(app))")
        XCTAssertFalse(app.buttons["hostStatus.codexTitle.restore"].exists, "使用者自己設的不該能還原")
        XCTAssertFalse(app.buttons["hostStatus.codexTitle.turnOn"].exists, "已開啟不該再有開啟鈕")
    }

    /// 主機連得上、但主機服務沒宣告這項功能:不給開關與按鈕,只有更新提示與指令(不退回 SSH)。
    @MainActor
    func testHostServiceWithoutFeatureShowsUpdateHintOnly() {
        let app = XCUIApplication.launchUITesting(flags: [.seedPairedHTTPSHost, .demoCodexTitleHostTooOld], contentSize: Self.xxxl)
        app.openHostDetail()
        app.openHostAgent("codex")

        XCTAssertTrue(app.element("hostStatus.codexTitle.needsUpdate").waitUntilExists(timeout: 10), "沒有更新提示")
        XCTAssertFalse(app.element("hostStatus.codexTitle.state").exists, "太舊時不該有狀態列")
        XCTAssertFalse(app.buttons["hostStatus.codexTitle.turnOn"].exists, "太舊時不該有開啟鈕")
        let command = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "purrdr-host-service")).firstMatch
        XCTAssertTrue(app.scrollIntoView(command, search: .down, limit: 8, timeout: 5), "更新提示沒有更新指令")
        XCTAssertFalse(app.element("hostStatus.codexTitle.restore").exists, "太舊時不該有還原")
    }

    /// AX5:字級真的變大(同一列的高度比 XXXL 高),列與按鈕仍可用、確認可以送出;元素都有 accessibility label。
    @MainActor
    func testAtAccessibilityLargestSize() {
        var heightAtXXXL: CGFloat = 0
        do {
            let app = openCodexDetail([])
            heightAtXXXL = app.element("hostStatus.codexTitle.state").frame.height
            XCTAssertGreaterThan(heightAtXXXL, 0, "量不到 XXXL 的列高")
            app.terminate()
        }
        let app = openCodexDetail([], contentSize: Self.ax5)
        let state = app.element("hostStatus.codexTitle.state")
        XCTAssertGreaterThan(state.frame.height, heightAtXXXL, "AX5 的列高沒有比 XXXL 高,字級可能沒生效")
        XCTAssertFalse(state.label.isEmpty, "狀態列沒有 accessibility label")
        let turnOn = app.buttons["hostStatus.codexTitle.turnOn"]
        XCTAssertTrue(app.scrollIntoView(turnOn, search: .down, limit: 10, timeout: 10), "AX5 找不到開啟鈕")
        XCTAssertFalse(turnOn.label.isEmpty, "開啟鈕沒有 accessibility label")
        turnOn.tap()
        let confirm = app.buttons["hostStatus.codexTitle.confirmInstall"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 10), "AX5 開啟前沒有確認")
        XCTAssertFalse(confirm.label.isEmpty, "確認鈕沒有 accessibility label")
        confirm.tap()
        let restore = app.buttons["hostStatus.codexTitle.restore"]
        XCTAssertTrue(app.scrollIntoView(restore, search: .both, limit: 10, timeout: 10), "AX5 開啟後沒有還原")
        XCTAssertFalse(restore.label.isEmpty, "還原鈕沒有 accessibility label")
    }
}
