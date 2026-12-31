import XCTest

/// 主機頁的 ADE 區(#1603、#1700),最大字級。每種狀態各啟動一次(狀態由啟動旗標決定)。
final class HostADEUITests: XCTestCase {
    private static let xxxl = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUp() {
        continueAfterFailure = false
    }

    /// 開範例主機頁,回傳 Orca 那一列。
    @MainActor
    private func openHost(_ flag: LaunchFlag) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication.launchUITesting(flags: [flag], contentSize: Self.xxxl)
        app.openHostDetail()
        let row = app.element("hosts.ade.orca")
        XCTAssertTrue(app.scrollIntoView(row, search: .down, limit: 12, timeout: 10), "主機頁沒有 Orca 那一列")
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

    /// 兩個 ADE 都在同一區;已配對的點進去有版本與重新配對的指令。
    @MainActor
    func testPairedADEsShowVersionAndPairingCommands() {
        let (app, row) = openHost(.demoAgentSources)
        XCTAssertTrue(row.label.contains("Orca") && row.label.contains("Paired"), "VoiceOver 沒念出名稱與狀態:\(row.label)")
        row.tap()
        XCTAssertTrue(app.element("ade.page").waitUntilExists(timeout: 10))
        XCTAssertEqual(app.element("ade.version").label, "Version 1.4.324")
        assertCommand(app, "orca pair --mobile --address 127.0.0.1")
        assertCommand(app, "purrdr orca connect")

        app.navigationBars.buttons.firstMatch.tap()
        let herdr = app.element("hosts.ade.herdr")
        XCTAssertTrue(app.scrollIntoView(herdr, search: .up, limit: 12, timeout: 10), "主機頁沒有 herdr 那一列")
        herdr.tap()
        XCTAssertTrue(app.element("ade.version").waitUntilExists(timeout: 10))
        XCTAssertEqual(app.element("ade.version").label, "Version 0.9.5")
        assertCommand(app, "herdr")
    }

    /// 沒裝:Bot 分頁提示安裝、按鈕直接到步驟頁(#1740);步驟先請使用者安裝,配對步驟收在「已經安裝了？」。
    @MainActor
    func testMissingADEAsksToInstallFirst() {
        let app = XCUIApplication.launchUITesting(flags: [.seedHost], contentSize: Self.xxxl)
        app.openTab(.bots)
        XCTAssertTrue(app.staticTexts["Install Orca to Use Bots"].waitUntilExists(timeout: 15), "Bot 分頁沒有安裝提示")
        let install = app.buttons["agentList.botSetup.action"].firstMatch
        XCTAssertTrue(app.scrollIntoView(install, search: .down, limit: 8, timeout: 5), "提示沒有按鈕")
        install.tap()
        XCTAssertTrue(app.element("ade.page").waitUntilExists(timeout: 10))
        assertCommand(app, "https://github.com/stablyai/orca/releases/latest")
        XCTAssertFalse(app.staticTexts["purrdr orca connect"].exists, "還沒裝就給了配對指令")
        let installed = app.buttons["Already Installed?"].firstMatch
        XCTAssertTrue(app.scrollIntoView(installed, search: .down, limit: 12, timeout: 5))
        installed.tap()
        assertCommand(app, "purrdr orca connect")
    }

    @MainActor
    func testNotRunningSourceShowsWhatToDo() {
        let (app, row) = openHost(.demoAgentSourceNotRunning)

        row.tap()
        XCTAssertTrue(app.element("ade.page").waitUntilExists(timeout: 10))
        XCTAssertTrue(app.staticTexts["On that host, open Orca."].waitUntilExists(timeout: 5))
    }

    @MainActor
    func testReconnectShowsCopyableCommands() {
        let (app, row) = openHost(.demoAgentSourceReconnect)

        row.tap()
        XCTAssertTrue(app.element("ade.page").waitUntilExists(timeout: 10))
        assertCommand(app, "orca pair --mobile --address 127.0.0.1")
        assertCommand(app, "purrdr orca connect")
    }

    @MainActor
    func testUnsupportedVersionShowsUpdateCommand() {
        let (app, row) = openHost(.demoAgentSourceUnsupported)

        row.tap()
        XCTAssertTrue(app.element("ade.page").waitUntilExists(timeout: 10))
        assertCommand(app, "purrdr update --yes")
    }
}
