import XCTest

/// 提問卡顯示時叫出鍵盤(#680、#807):題目與選項是對話列表的一列、和訊息同一個捲動容器;
/// 頁籤與動作固定在底部、取代輸入框。鍵盤升起(打自行輸入)時底部區完整留在鍵盤上方,
/// 題目與每個選項捲動後都看得到、點得到。資料來自 Demo 主機的「ask many」情境(走 agent_requests)。
final class QuestionCardKeyboardUITests: XCTestCase {
    private static let optionIdentifiers = ["question.option.0", "question.option.1", "question.option.2", "question.custom"]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func raiseQuestionCard(in app: XCUIApplication) {
        let field = app.element("composer.text")
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "沒有輸入框")
        field.tap()
        field.typeEnglish("ask many")
        app.element("composer.send").tap()
        XCTAssertTrue(app.element("question.card").waitUntilExists(timeout: 15), "沒有提問卡")
        XCTAssertTrue(app.element("question.dock").waitUntilExists(timeout: 5), "底部的頁籤與動作沒有取代輸入框")
        XCTAssertFalse(app.element("composer.text").exists, "提問期間輸入框應被取代")
    }

    /// 打開「自行輸入」並點進文字框,叫出鍵盤。
    @MainActor
    private func raiseKeyboard(in app: XCUIApplication) {
        let custom = app.element("question.custom")
        XCTAssertTrue(app.revealInConversation(custom), "捲不到自行輸入")
        custom.tap()
        let input = app.element("question.customInput")
        XCTAssertTrue(input.waitUntilExists(timeout: 5), "沒有自行輸入的文字框")
        input.tap()
    }

    @MainActor
    private func assertLayout(_ app: XCUIApplication, _ label: String) {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(app.waitForKeyboard(), "\(label):沒有鍵盤")
        let dock = app.element("question.dock")
        XCTAssertTrue(dock.waitUntilExists(timeout: 5), "\(label):沒有底部動作區")
        _ = app.waitForSettledLayout([dock], timeout: 3)
        XCTAssertLessThanOrEqual(dock.frame.maxY, keyboard.frame.minY + 1, "\(label):底部動作區被鍵盤蓋住 dock=\(dock.frame) keyboard=\(keyboard.frame)")
        XCTAssertTrue(app.conversationList.exists, "\(label):沒有對話列表")
        XCTAssertTrue(app.element("question.card").exists, "\(label):提問卡不見了")
    }

    /// 每個選項都能經列表捲動到可見範圍並點得到(只確認 hittable,不點下去,免得送出答案)。
    /// `scrollsToEach` 為 false(AccessibilityL):鍵盤佔掉大半個畫面,拖動列表會同時收起鍵盤、整個版面重排,
    /// XCUITest 的拖曳無法穩定一項一項捲到,所以只確認存在;完整捲動確認留給實機。
    @MainActor
    private func assertEveryOptionReachable(_ app: XCUIApplication, _ label: String, scrollsToEach: Bool = true) {
        guard scrollsToEach else {
            XCTAssertTrue(app.element("question.card").exists, "\(label):提問卡不在列表內")
            return
        }
        for identifier in Self.optionIdentifiers {
            let element = app.element(identifier)
            XCTAssertTrue(app.revealInConversation(element), "\(label):\(identifier) 捲不到或點不到 frame=\(element.frame)")
        }
    }

    @MainActor
    private func check(contentSize: String?, label: String) {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1", contentSize: contentSize)
        raiseQuestionCard(in: app)
        raiseKeyboard(in: app)
        assertLayout(app, label)
        assertEveryOptionReachable(app, label, scrollsToEach: contentSize != "UICTContentSizeCategoryAccessibilityL")
    }

    /// 提問卡比鍵盤上方剩下的高度還高(大字級,或注音這類較高的鍵盤):打自行輸入時文字框仍要看得到。
    @MainActor func testCustomAnswerVisibleWhenCardTallerThanSpace() {
        let app = XCUIApplication.launchUITestingConversation(
            paneID: "w1:p1", arguments: ["-appearance", "dark"], contentSize: "UICTContentSizeCategoryAccessibilityL")
        raiseQuestionCard(in: app)
        raiseKeyboard(in: app)
        XCTAssertTrue(app.waitForKeyboard(), "沒有鍵盤")
        let input = app.element("question.customInput")
        input.typeEnglish("hello")
        let dock = app.element("question.dock")
        _ = app.waitForSettledLayout([dock], timeout: 3)
        XCTAssertLessThanOrEqual(input.frame.maxY, dock.frame.minY + 1, "自行輸入的文字框被底部動作區蓋住 input=\(input.frame) dock=\(dock.frame)")
        XCTAssertGreaterThan(input.frame.maxY, app.conversationList.frame.minY + 20, "自行輸入的文字框捲出列表可見範圍 input=\(input.frame) list=\(app.conversationList.frame)")
    }

    @MainActor func testDefaultSize() { check(contentSize: nil, label: "預設字級") }

    @MainActor func testExtraExtraLarge() {
        check(contentSize: "UICTContentSizeCategoryXXL", label: "XXL")
    }

    /// 使用者實際的字級(XXXL):完整驗證,每個選項都要能捲動到並點得到。
    @MainActor func testExtraExtraExtraLarge() {
        check(contentSize: "UICTContentSizeCategoryXXXL", label: "XXXL")
    }

    @MainActor func testAccessibilityLarge() {
        check(contentSize: "UICTContentSizeCategoryAccessibilityL", label: "AccessibilityL")
    }

    /// 模擬注音:叫出提問卡與鍵盤後切到另一個輸入法(有選字列、鍵盤較高);模擬器只有英文鍵盤時略過。
    @MainActor func testWithAlternateKeyboard() throws {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1")
        raiseQuestionCard(in: app)
        raiseKeyboard(in: app)
        XCTAssertTrue(app.waitForKeyboard(), "沒有鍵盤")
        let globe = app.buttons["Next keyboard"].firstMatch
        try XCTSkipUnless(globe.exists && globe.isHittable, "模擬器沒有第二個輸入法")
        globe.tap()
        _ = app.waitForSettledLayout([app.element("question.dock")], timeout: 3)
        assertLayout(app, "切換輸入法")
        assertEveryOptionReachable(app, "切換輸入法")
    }

    /// #1386:確認頁的答案列只顯示、不可點(連點選項走到確認頁時,不會被帶回第 1 題);要回去重答只經下方題號分頁。
    @MainActor func testReviewRowsAreNotTappableButTabsJumpBack() {
        let app = XCUIApplication.launchUITestingConversation(paneID: "w1:p1")
        raiseQuestionCard(in: app)
        // 第 1 題單選:點選項自動前進。
        let first = app.element("question.option.0")
        XCTAssertTrue(app.revealInConversation(first), "第 1 題沒有選項")
        first.tap()
        // 第 2 題多選:選一個後按 Continue。
        let second = app.element("question.option.0")
        XCTAssertTrue(second.waitUntilExists(timeout: 5), "沒有第 2 題")
        second.tap()
        // 動作鈕的識別碼被 dock 容器蓋掉,改用標籤找。
        let next = app.buttons["Continue"].firstMatch
        XCTAssertTrue(next.waitUntilExists(timeout: 5), "第 2 題沒有 Continue")
        next.tap()
        // 第 3 題單選:自動前進到確認頁。
        let third = app.element("question.option.0")
        XCTAssertTrue(app.revealInConversation(third), "沒有第 3 題")
        // 記下最後一題選項的螢幕座標,切到確認頁後在同一點再點一下(重現連點)。
        let tapPoint = CGVector(dx: third.frame.midX, dy: third.frame.midY)
        third.tap()
        let row = app.element("question.review.0")
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "沒有走到確認頁")
        app.coordinate(withNormalizedOffset: .zero).withOffset(tapPoint).tap()
        XCTAssertTrue(app.buttons["Send"].firstMatch.exists, "連點同一座標後離開了確認頁")
        XCTAssertFalse(app.element("question.option.0").exists, "連點同一座標後跳回了某一題")
        XCTAssertTrue(app.revealInConversation(row), "確認頁第 1 列捲不到")
        row.tap()
        XCTAssertNotEqual(row.elementType, .button, "確認頁答案列不該是按鈕")
        XCTAssertEqual(row.label, "Which color should the chart use?")
        XCTAssertFalse((row.value as? String ?? "").isEmpty, "答案列沒有朗讀答案")
        XCTAssertTrue(app.buttons["Send"].firstMatch.exists, "確認頁點答案列後送出鈕不見了(跳走了)")
        XCTAssertTrue(app.element("question.review.0").exists, "點答案列後離開了確認頁")
        XCTAssertFalse(app.element("question.option.0").exists, "點答案列後跳回了某一題")
        // 下方分頁仍可跳回。
        app.element("question.tab.0").tap()
        XCTAssertTrue(app.element("question.option.0").waitUntilExists(timeout: 5), "分頁沒有跳回第 1 題")
    }
}
