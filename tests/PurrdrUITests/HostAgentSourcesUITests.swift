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

    /// 點通知或即時動態開 Orca 對話(#1604):同一條落點路徑;已經不在的回列表並說明。
    @MainActor
    func testPushLinkOpensOrcaChatAndExplainsAGoneOne() {
        let host = "5EED0000-0000-4000-8000-000000000001"
        let app = XCUIApplication.launchUITesting(flags: [.seedHost, .demoAgentSources], contentSize: Self.xxxl)
        XCTAssertTrue(app.reveal(app.element("spaces.tab.\(host)/orca:demo-1")), "列表上沒有 Orca 那一列")
        func open(_ paneID: String) {
            var components = URLComponents()
            components.scheme = "purrdr"
            components.host = "activity"
            components.queryItems = [URLQueryItem(name: "pairing", value: "local:\(host)"), URLQueryItem(name: "id", value: paneID)]
            guard let url = components.url else { return XCTFail("組不出連結") }
            XCUIDevice.shared.system.open(url)
        }

        open("orca:gone")
        let ok = app.alerts.buttons["chats.pushedChatGone.ok"].firstMatch
        XCTAssertTrue(ok.waitUntilExists(timeout: 15), "沒有說明聊天已經不在")
        XCTAssertTrue(app.alerts.staticTexts["It ended or was removed on the host."].exists)
        ok.tap()
        XCTAssertTrue(app.element("spaces.tab.\(host)/orca:demo-1").waitUntilExists(timeout: 10), "沒有回到聊天列表")

        open("orca:demo-1")
        XCTAssertTrue(app.element("conversation.list").waitUntilExists(timeout: 15), "沒有開出 Orca 對話")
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
