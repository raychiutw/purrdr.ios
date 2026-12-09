import XCTest

/// 多主機合併成同一個 Agent 列表(#39)。Demo 模式的示範主機(`-demoCompanions`):「Studio Mac」的通道是 Demo 主機,
/// 「Build Box」一律連不上。Demo 模式中真實主機一律隱藏(#741),所以多主機合併在示範主機上演出。
final class MultiHostUITests: XCTestCase {
    static let studio = "DE300000-0000-4000-8000-000000000001"
    static let buildBox = "DE300000-0000-4000-8000-000000000002"

    override func setUp() {
        continueAfterFailure = false
    }

    /// 一台連不上不影響其他台：其他台的列照常顯示(每列預覽前都是主機名，#244),列表下方「主機名：原因」;
    /// 左上角篩選某一台時只剩那台的列，其他台的錯誤行也收起來，選回所有主機就回來。
    @MainActor
    func testUnreachableHostKeepsOtherHostsRowsAndSamePaneOnTwoHostsAreSeparateChats() {
        let app = XCUIApplication.launchUITesting(flags: [.demoCompanions])

        // 兩台主機有相同的 pane id:各自一列(「需要你」的 w2:p1 在最上面;列表是 lazy,畫面外的列不在 accessibility tree);
        // 開非選取中主機(選取中是 Demo)的聊天,開出的聊天有「需要你」的提問卡。
        let row = app.element("spaces.tab.\(Self.studio)/w2:t1")
        let demoRow = app.element("spaces.tab.demo/w2:t1")
        XCTAssertTrue(demoRow.waitUntilExists(timeout: 15))
        XCTAssertTrue(app.scrollIntoView(row, search: .down, timeout: 15), "另一台主機同一個 pane 沒有自己的列")
        // 兩行式的列較矮,列可能剛好落在底部的 tab bar 玻璃下:先捲到可點的位置再點(#1224)。
        XCTAssertTrue(app.reveal(row), "列沒有捲到可點的位置")
        row.tap()
        XCTAssertTrue(app.conversationBar.waitUntilExists(timeout: 10))
        // 聊天頂端沒有標題(#739):以「需要你」的 Bash 核准卡(#762)確認開到的是那個聊天。
        XCTAssertTrue(app.element("approval.card").waitUntilExists(timeout: 10), "沒有開到非選取中主機的聊天")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(app.scrollIntoView(row, search: .both, timeout: 15), "連不上的主機擋住了其他台的列")
        XCTAssertTrue(row.label.contains("On Studio Mac, "), "列的朗讀句沒有完整主機名:\(row.label)")
        let error = app.element("agentList.error.\(Self.buildBox)")
        XCTAssertTrue(app.scrollIntoView(error, search: .down, timeout: 15), "沒有「主機名：原因」")
        XCTAssertTrue(error.label.hasPrefix("Build Box: "), error.label)

        app.collectionViews.firstMatch.swipeDown()
        app.filterHosts("Studio Mac")
        XCTAssertTrue(app.buttons["toolbar.currentHost"].firstMatch.waitForLabel("Showing: Studio Mac", timeout: 5))
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        XCTAssertTrue(error.waitUntilGone(timeout: 5), "篩選 Studio Mac 時不該顯示 Build Box 的錯誤")

        app.filterHosts("All Hosts")
        XCTAssertTrue(app.scrollIntoView(error, search: .down, timeout: 5), "選回所有主機後錯誤行沒回來")
    }
}
