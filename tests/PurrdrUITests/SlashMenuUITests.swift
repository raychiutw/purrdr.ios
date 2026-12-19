import XCTest

/// 輸入列上方的 slash 選單(#15)。資料來自 Demo 主機的 Claude Code plugin 結構，走正式的發現路徑。
final class SlashMenuUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// (單一啟動,原本 4 個測試合併)打 `/` 出現依來源分組的清單(plugin 宣告的巢狀 skill 在內、停用的 plugin 不在);
    /// 輸入名稱後是單一排名清單;點選有副作用的指令(說明提到 commit)只填入 `/名稱 `、選單收起，鍵盤仍在;模型膠囊點開 sheet 選模型,由主機切換、成功後收起(#1407)。
    @MainActor
    func testSlashMenuInlineAndModelCapsule() {
        let app = XCUIApplication.launchUITesting()
        let row = app.element("spaces.tab.demo/w1:t1")
        XCTAssertTrue(app.reveal(row))
        row.tap()

        let text = app.element("composer.text")
        XCTAssertTrue(text.waitUntilExists(timeout: 10))
        text.tap()
        text.typeEnglish("/")

        XCTAssertTrue(app.element("slash.menu").waitUntilExists(timeout: 10), "打 / 沒有出現選單")
        XCTAssertTrue(app.element("slash.row.demo-kit:changelog").waitUntilExists(timeout: 10), "plugin 宣告的巢狀 skill 沒有出現")
        XCTAssertTrue(app.staticTexts["demo-kit"].exists, "沒有 plugin 分組標題")
        XCTAssertFalse(app.staticTexts["old-kit"].exists, "停用的 plugin 不該出現")
        XCTAssertTrue(app.element("slash.row.compact").exists, "沒有內建指令")

        text.typeEnglish("check")
        XCTAssertTrue(app.element("slash.row.demo-kit:check-diff").waitUntilExists(timeout: 5))
        XCTAssertFalse(app.element("slash.row.compact").exists, "篩選後不該留下不符合的指令")
        XCTAssertFalse(app.staticTexts["demo-kit"].exists, "輸入名稱後是單一排名清單，不該有分組標題")

        app.element("slash.row.demo-kit:check-diff").tap()
        XCTAssertEqual(text.value as? String, "/demo-kit:check-diff ")
        XCTAssertTrue(app.element("slash.menu").waitUntilGone(timeout: 5), "選取後選單應收起")
        XCTAssertTrue(text.hasKeyboardFocus, "點選不該收起鍵盤")

        // 文字中間打「空格＋/」:出現只有 skill／自訂指令的選單，點選只換掉 `/字詞`,游標停在插入文字之後可接著打(#230)。
        text.clearAndType("run /")
        XCTAssertTrue(app.element("slash.row.demo-kit:changelog").waitUntilExists(timeout: 10), "文中打 / 沒有出現 skill")
        XCTAssertFalse(app.element("slash.row.compact").exists, "文中選單不該列內建指令")
        text.typeEnglish("check")
        let inlineRow = app.element("slash.row.demo-kit:check-diff")
        XCTAssertTrue(inlineRow.waitUntilExists(timeout: 5))
        inlineRow.tap()
        XCTAssertEqual(text.value as? String, "run /demo-kit:check-diff ")
        XCTAssertTrue(app.element("slash.menu").waitUntilGone(timeout: 5), "選取後選單應收起")
        text.typeEnglish("then fix")
        XCTAssertEqual(text.value as? String, "run /demo-kit:check-diff then fix")

        // 模型膠囊(#350):在附加鈕與權限模式膠囊之間;點開 sheet 以勾選列選模型,選定後收起(放最後,避免改了模型影響面板游標)。
        // 模型膠囊只在輸入列展開(第二行、換行或附件,#512)時顯示。
        app.expandComposer()
        let capsule = app.element("composer.model")
        let attach = app.element("composer.attach")
        XCTAssertTrue(capsule.waitUntilExists(timeout: 10), "沒有模型膠囊")
        XCTAssertGreaterThan(capsule.frame.minX, attach.frame.maxX - 1, "模型膠囊應在附加鈕右邊")
        XCTAssertEqual(capsule.frame.midY, attach.frame.midY, accuracy: 2, "模型膠囊應與附加鈕同一列")
        XCTAssertFalse((capsule.value as? String ?? "").isEmpty, "膠囊應顯示目前的模型")

        capsule.tap()
        let picker = app.element("model.picker")
        XCTAssertTrue(picker.waitUntilExists(timeout: 15), "sheet 裡沒有模型勾選列")
        let quick = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sonnet'")).firstMatch
        XCTAssertTrue(quick.waitUntilExists(timeout: 10), "sheet 裡沒有 Sonnet 勾選列")
        quick.tap()
        XCTAssertTrue(picker.waitUntilGone(timeout: 10), "選定模型後 sheet 沒有收起")
    }

    /// Codex 聊天(notes):打 `$` 只列 Codex 的 skill,選定只填入 `$名稱 `;打 `/` 只列內建指令,不混 skill(#1509)。
    @MainActor
    func testCodexDollarSkillMenu() {
        let app = XCUIApplication.launchUITesting()
        let row = app.element("spaces.tab.demo/w3:t1")
        XCTAssertTrue(app.reveal(row))
        row.tap()

        let text = app.element("composer.text")
        XCTAssertTrue(text.waitUntilExists(timeout: 10))
        text.tap()
        text.typeEnglish("$")

        XCTAssertTrue(app.element("slash.menu").waitUntilExists(timeout: 10), "打 $ 沒有出現選單")
        XCTAssertTrue(app.element("slash.row.imagegen").waitUntilExists(timeout: 10), "沒有 Codex 的 skill")
        XCTAssertFalse(app.element("slash.row.review").exists, "$ 選單不該列內建指令")

        text.typeEnglish("image")
        app.element("slash.row.imagegen").tap()
        XCTAssertEqual(text.value as? String, "$imagegen ")
        XCTAssertTrue(app.element("slash.menu").waitUntilGone(timeout: 5), "選取後選單應收起")

        text.clearAndType("/")
        XCTAssertTrue(app.element("slash.row.review").waitUntilExists(timeout: 10), "/ 選單沒有內建指令")
        XCTAssertFalse(app.element("slash.row.imagegen").exists, "/ 選單不該列 $ 的 skill")
    }
}
