import XCTest

/// 主機頁的 Orca 狀態(#1603),最大字級。四種狀態各啟動一次(狀態由啟動旗標決定)。
final class HostAgentSourcesUITests: XCTestCase {
    private static let xxxl = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUp() {
        continueAfterFailure = false
    }

    /// 開範例主機頁,回傳來源那一列。
    @MainActor
    private func openHost(_ flag: LaunchFlag) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication.launchUITesting(flags: [flag], contentSize: Self.xxxl)
        app.openHostDetail()
        let row = app.element("hosts.source.orca")
        XCTAssertTrue(app.scrollIntoView(row, search: .down, limit: 12, timeout: 10), "主機頁沒有來源列")
        return (app, row)
    }

    @MainActor
    private func assertCommand(_ app: XCUIApplication, _ command: String, file: StaticString = #filePath, line: UInt = #line) {
        let text = app.staticTexts[command].firstMatch
        XCTAssertTrue(app.scrollIntoView(text, search: .down, limit: 20, timeout: 3), "沒有指令 \(command)", file: file, line: line)
        let copy = app.buttons["Copy \(command)"].firstMatch
        XCTAssertTrue(app.scrollIntoView(copy, search: .down, limit: 20, timeout: 3), "指令 \(command) 不能拷貝", file: file, line: line)
    }

    @MainActor
    func testConnectedSourceIsAPlainRow() {
        let (app, row) = openHost(.demoAgentSources)

        XCTAssertTrue(row.label.contains("Orca") && row.label.contains("Connected"), "VoiceOver 沒念出名稱與狀態:\(row.label)")
        row.tap()
        XCTAssertFalse(app.element("agentSource.page").exists, "已連接不該進步驟頁")
    }

    @MainActor
    func testNotRunningSourceShowsWhatToDo() {
        let (app, row) = openHost(.demoAgentSourceNotRunning)

        row.tap()
        XCTAssertTrue(app.element("agentSource.page").waitUntilExists(timeout: 10))
        XCTAssertTrue(app.staticTexts["On that host, open Orca."].waitUntilExists(timeout: 5))
    }

    @MainActor
    func testReconnectShowsCopyableCommands() {
        let (app, row) = openHost(.demoAgentSourceReconnect)

        row.tap()
        XCTAssertTrue(app.element("agentSource.page").waitUntilExists(timeout: 10))
        assertCommand(app, "orca pair --mobile --address 127.0.0.1")
        assertCommand(app, "purrdr orca connect")
    }

    @MainActor
    func testUnsupportedVersionShowsUpdateCommand() {
        let (app, row) = openHost(.demoAgentSourceUnsupported)

        row.tap()
        XCTAssertTrue(app.element("agentSource.page").waitUntilExists(timeout: 10))
        assertCommand(app, "purrdr update --yes")
    }
}
