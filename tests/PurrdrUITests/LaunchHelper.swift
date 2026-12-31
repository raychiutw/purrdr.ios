import XCTest

extension XCUIApplication {
    /// 以 UI 測試模式啟動 app:`-uiTesting` 一律帶(只用 Demo 主機、不連網路)。
    ///
    /// UI 測試一律經過這裡(或 `uiTesting`)啟動，不在測試檔裡自己拼 `launchArguments`。
    /// `flags` 是情境旗標(`LaunchFlag`,與 app 端同一份清單);`arguments` 是系統參數(例如 `-AppleLanguages`);
    /// `contentSize` 是系統字級類別(例如 `UICTContentSizeCategoryAccessibilityXXXL`)。
    ///
    /// 啟動帶看門狗(#718):app 在 30 秒內(只算有回應的時間)沒有出現主視窗就結束後重來一次;
    /// 每次重來都寫一行 `[launch-watchdog]` 到測試輸出,有崩潰報告就不重來、直接失敗(不掩蓋真實崩潰)。
    /// 只涵蓋「app 已啟動但沒就緒」;`launch()` 本身卡在「Setting up automation session」時它還在 XCUITest 裡,看門狗插不上手。
    @MainActor
    static func launchUITesting(flags: [LaunchFlag] = [], arguments: [String] = [], contentSize: String? = nil,
                                file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = uiTesting(flags: flags, arguments: arguments, contentSize: contentSize)
        app.launchWithWatchdog(file: file, line: line)
        return app
    }

    /// 帶看門狗的啟動。`forcedUnready`:前 N 次啟動一律當成沒就緒(`LaunchWatchdogUITests` 用來驗證重來路徑)。
    @MainActor
    func launchWithWatchdog(policy: LaunchWatchdogPolicy = LaunchWatchdogPolicy(), forcedUnready: Int = 0,
                            log: (String) -> Void = { print($0) }, file: StaticString = #filePath, line: UInt = #line) {
        var launchedAt = Date()
        let failure = LaunchWatchdog.run(
            policy: policy,
            launch: {
                launchedAt = Date()
                launch()
            },
            awaitReady: { attempt, timeout in
                guard attempt > forcedUnready else { return false }
                return UITestWait.until(timeout: timeout) { self.state == .runningForeground && self.windows.firstMatch.existsWithoutIdle }
            },
            diagnose: {
                LaunchDiagnosis(
                    appState: Self.describe(state), appIsGone: state == .notRunning,
                    crashReportFound: Self.crashReportExists(since: launchedAt))
            },
            terminate: { terminate() },
            log: log)
        if let failure { XCTFail(failure, file: file, line: line) }
    }

    private static func describe(_ state: XCUIApplication.State) -> String {
        switch state {
        case .notRunning: "notRunning"
        case .runningBackgroundSuspended: "runningBackgroundSuspended"
        case .runningBackground: "runningBackground"
        case .runningForeground: "runningForeground"
        case .unknown: "unknown"
        @unknown default: "unknown"
        }
    }

    /// 啟動之後,主機的 DiagnosticReports 有沒有 Purrdr 的崩潰報告(模擬器程序能讀主機家目錄)。讀不到回 nil。
    private static func crashReportExists(since date: Date) -> Bool? {
        let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] ?? NSHomeDirectory()
        let directory = URL(filePath: home).appending(path: "Library/Logs/DiagnosticReports")
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
        return files.contains { url in
            guard url.lastPathComponent.hasPrefix("Purrdr"), ["ips", "crash"].contains(url.pathExtension) else { return false }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return modified >= date
        }
    }

    /// 設定好 UI 測試啟動參數、但還沒啟動的 app。給要由 `open(_:)`(深層連結)冷啟動的測試用。
    @MainActor
    static func uiTesting(flags: [LaunchFlag] = [], arguments: [String] = [], contentSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        // 介面語言固定英文(斷言用英文字);模擬器系統語言可能是繁中。要測繁中時在 arguments 帶 `-AppleLanguages`。
        let language = arguments.contains("-AppleLanguages") ? [] : ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments = [LaunchFlag.uiTesting.rawValue] + flags.map(\.rawValue) + arguments + language
            + (contentSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
        return app
    }
}

extension XCUIApplication {
    /// 列被底部工具列(搜尋欄)蓋住時，把列表往上拖到列整個露出來，再滑動或點它。
    /// 列表上方有「You should know」列(#23)、各組標題帶數量(#41)時，最後一組的列會落在工具列底下，
    /// 這時滑動與點擊會打在工具列上。
    ///
    /// Spaces 檢視(#40)的卡片較高，最後一組的列可能整個在畫面外;列表是 lazy,這時列還不在 accessibility tree 裡，
    /// 所以先等列表載入，列不存在就一次往下捲一點，直到列出現。回傳列最後是否存在(取代 `waitForExistence`)。
    @MainActor
    @discardableResult
    func reveal(_ row: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        // iPad 兩欄時第一個 collection view 是左邊的 Agent 列表(對話欄在它後面)。
        let list = collectionViews.firstMatch
        guard list.waitUntilExists(timeout: timeout) else { return false }
        // 列表載入中：等列出現或清單有了任何一格;畫面上沒有那一列才往下捲。
        _ = UITestWait.until(timeout: timeout) { row.existsWithoutIdle || list.cells.firstMatch.existsWithoutIdle }
        if !row.exists {
            // AX 字級時每列很高,列表比預設字級長好幾倍。
            scrollUntil(in: list, drag: { drag(list) }, done: { row.exists })
            guard row.waitUntilExists(timeout: timeout) else { return false }
        }
        let limit = windows.firstMatch.frame.maxY - 150
        // 列的位置以一次 snapshot 取得(`frame` 與 `exists` 各是一次跨行程查詢,#720);取不到就不再拖。
        scrollUntil(in: list, maxDrags: 3, drag: { drag(list) }, done: { ((try? row.snapshot())?.frame.maxY ?? 0) <= limit })
        return row.exists
    }

    /// 點列「沒被蓋住」的部分:導覽列下緣到 tab bar、「結束 Demo」膠囊上緣之間。最大字級的聊天列可能比整個畫面還高,
    /// `tap()` 挑的點可能落在膠囊或 tab bar 上(點下去變成開結束確認、沒有進聊天)。安全範圍裡露出不到 44pt 就先捲。
    @MainActor
    func tapUncovered(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let window = windows.firstMatch.frame
        // 位置以一次 snapshot 取得(#720);iPad 的 tab bar 在上方,只有畫面下半部的才算蓋住底部。
        func minY(of element: XCUIElement) -> CGFloat? {
            guard let frame = try? element.snapshot().frame, frame.minY > window.midY else { return nil }
            return frame.minY
        }
        let top = (try? navigationBars.firstMatch.snapshot())?.frame.maxY ?? window.minY
        let covers = [minY(of: tabBars.firstMatch), minY(of: buttons["demo.exit"].firstMatch)].compactMap { $0 }
        let bottom = covers.min() ?? window.maxY
        /// 安全範圍裡露出的部分;不到 44pt 回傳 `nil`。
        func visibleMidpoint() -> CGPoint? {
            guard let frame = try? row.snapshot().frame else { return nil }
            let visibleTop = max(frame.minY, top)
            let visibleBottom = min(frame.maxY, bottom)
            return visibleBottom - visibleTop >= 44 ? CGPoint(x: frame.midX, y: (visibleTop + visibleBottom) / 2) : nil
        }
        scrollUntil(maxDrags: 4, drag: {
            guard let frame = try? row.snapshot().frame else { return }
            frame.minY > top ? swipeUp(velocity: .slow) : swipeDown(velocity: .slow)
        }, done: { visibleMidpoint() != nil })
        if let point = visibleMidpoint() {
            coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            return
        }
        XCTFail("列捲不到沒被蓋住的範圍(\(top)...\(bottom)):\((try? row.snapshot())?.frame ?? .zero)", file: file, line: line)
    }

    /// 把列表往上拖四分之一高(內容往下捲)。
    @MainActor
    private func drag(_ list: XCUIElement) {
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
    }
}

/// 聊天列(Spaces 的 Tab 列,#501 起聊天只有 Spaces)的識別碼。Demo 主機每個 workspace 只有一個 Tab:`w1:p1` 在 `w1:t1`。
/// 同一個 Tab 有多個 Pane 的(Demo 的 `w3`)是版面圖列:點開後在版面圖選 Pane(`layout.block.<paneID>`)。
func chatRowID(_ paneID: String, host: String = "demo") -> String {
    let workspace = paneID.split(separator: ":").first.map(String.init) ?? paneID
    return "spaces.tab.\(host)/\(workspace):t1"
}

extension XCUIApplication {
    /// 第一階 tab 頂列的搜尋欄(#615:系統 `searchable`,沒有自訂識別碼,一個畫面只有一個搜尋欄)。
    var chatSearch: XCUIElement { searchFields.firstMatch }

    /// 聊天搜尋欄平常收起(`displayMode: .automatic`,與系統「訊息」一致):還沒出現就在列表往下拉,再回傳搜尋欄。
    @MainActor
    func revealChatSearch(timeout: TimeInterval = 5) -> XCUIElement {
        // 往下拉會被捲動慣性或轉場吃掉:等列表停下再拉一次。
        if !chatSearch.exists {
            let list = collectionViews.firstMatch
            list.waitUntilFrameStops()
            _ = waitForSettledLayout([list.cells.firstMatch], timeout: 3)
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
                .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
        }
        _ = chatSearch.waitUntilExists(timeout: timeout)
        return chatSearch
    }

    /// 第一階 tab 的大標題(#615:系統導覽列的大標題,識別碼 `topBar.title` 已不存在,以標題文字找)。
    func topBarTitle(_ title: String) -> XCUIElement { navigationBars.staticTexts[title].firstMatch }

    /// 聊天列表已經出現(取代舊的 Agents／Spaces 切換鈕:用來等列表載入完成;頂列的新增聊天鈕一直都在)。
    var chatListReady: XCUIElement { buttons["toolbar.newChat"].firstMatch }

    /// 左上角的主機篩選選了某一項(#244)。
    @MainActor
    func filterHosts(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let filter = buttons["toolbar.currentHost"].firstMatch
        XCTAssertTrue(filter.waitUntilExists(timeout: 10), "左上角沒有主機篩選", file: file, line: line)
        filter.tap()
        let item = buttons[name].firstMatch
        XCTAssertTrue(item.waitUntilExists(timeout: 5), "主機篩選選單沒有 \(name)", file: file, line: line)
        item.tap()
    }
}

/// 頂層 tab(#848、#1739:聊天、Bot、檔案、流量、設定;名稱是 tab bar 按鈕的英文標籤)。
enum AppTab: String {
    case chats = "Chats"
    case bots = "Bot"
    case files = "Files"
    case traffic = "Traffic"
    case settings = "Settings"

    /// 繁體中文介面的 tab 標籤。
    var traditionalChinese: String {
        switch self {
        case .chats: "聊天"
        case .bots: "Bot"
        case .files: "檔案"
        case .traffic: "流量"
        case .settings: "設定"
        }
    }
}

extension XCUIApplication {
    /// 點底部 tab bar 的 tab(聊天 tab 有「需要你」badge 時標籤尾端會多念數量,所以比對開頭)。
    @MainActor
    func openTab(_ tab: AppTab, file: StaticString = #filePath, line: UInt = #line) {
        // iPad 寬視窗的 tab bar 在上方(浮動工具列),不一定在 `tabBars` 底下:找不到再找一般按鈕。
        let labels = NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", tab.rawValue, tab.traditionalChinese)
        let inTabBar = tabBars.buttons.matching(labels).firstMatch
        let anywhere = buttons.matching(labels).firstMatch
        _ = UITestWait.until(timeout: 10) { inTabBar.existsWithoutIdle || anywhere.existsWithoutIdle }
        let button = inTabBar.exists ? inTabBar : anywhere
        XCTAssertTrue(button.waitUntilExists(timeout: 10), "tab bar 沒有 \(tab.rawValue)", file: file, line: line)
        if !button.isSelected { button.tap() }
    }

    /// 設定 tab 根頁的一般設定分類或支援、關於(#853):`notifications`、`appearance`、`appLock`、`demoMode`、`support`、`about`。
    /// 在根頁捲到那一列(lazy 清單)再點,推入那一頁短頁。
    @MainActor
    func openSettingsPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        openSettingsTab(file: file, line: line)
        let row = buttons["settings.nav.\(page)"].firstMatch
        scrollIntoView(row, search: .down)
        XCTAssertTrue(row.waitUntilExists(timeout: 10), "設定根頁沒有 \(page) 這一列", file: file, line: line)
        // Demo 模式下 tab bar 上方有「結束 Demo」膠囊(系統 accessory)。系統已替它留出捲動空間(各 tab 捲到底,最後一列都在膠囊上方,
        // 由 `assertLastRowClearsDemoCapsule` 在 Daily 與 DemoModeUITests 守住),所以這裡不是產品的遮擋問題;
        // 只是內容捲動途中會從膠囊底下經過,`scrollIntoView` 一看到 isHittable 就停,列可能正好在膠囊後面、點下去變成開結束確認:
        // 所以點之前把列捲到膠囊之上。
        let cover = buttons["demo.exit"].firstMatch
        // 膠囊的存在與位置用 snapshot 一次取(先 exists 再讀 frame 是兩次查詢,膠囊剛好消失時第二次會報 "No matches found",AGENTS G8)。
        func coverMinY() -> CGFloat? { try? cover.snapshot().frame.minY }
        scrollUntil(maxDrags: 4, drag: { swipeUp() }, done: { coverMinY().map { row.frame.maxY <= $0 - 8 } ?? true })
        // 捲完仍被膠囊蓋住就明確失敗(否則 tap 會落在「結束 Demo」上、變成開結束確認)。
        let finalCoverMinY = coverMinY()
        XCTAssertFalse(finalCoverMinY.map { row.frame.maxY > $0 } ?? false, "\(page) 這一列被「結束 Demo」膠囊蓋住:\(row.frame) 膠囊上緣 \(String(describing: finalCoverMinY))", file: file, line: line)
        row.tap()
    }

    /// 等帳號頁出現(`sheet.account` 或沒登入的 `account.signedOut`)。
    @MainActor
    func waitForAccountSheet(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            UITestWait.until(timeout: timeout) { self.element("sheet.account").exists || self.element("account.signedOut").exists },
            "沒有開出帳號與設定", file: file, line: line)
    }

    /// modal 的關閉鈕在左上、確認 ✓ 在右上(#613):以按鈕中心相對視窗中線判斷。
    @MainActor
    func assertModalToolbar(close: String, confirm: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let midX = windows.firstMatch.frame.midX
        let closeButton = buttons[close].firstMatch
        XCTAssertTrue(closeButton.waitUntilExists(timeout: 5), "沒有關閉鈕 \(close)", file: file, line: line)
        XCTAssertLessThan(closeButton.frame.midX, midX, "關閉鈕不在左上", file: file, line: line)
        if let confirm {
            let confirmButton = buttons[confirm].firstMatch
            XCTAssertTrue(confirmButton.exists, "沒有確認 ✓ \(confirm)", file: file, line: line)
            XCTAssertGreaterThan(confirmButton.frame.midX, midX, "確認 ✓ 不在右上", file: file, line: line)
        }
    }

    /// 硬體鍵盤 Option-Command-, 切到設定 tab(App Settings…,#852),再點帳號卡開帳號頁(App 設定在帳號頁裡)。
    /// 不是 Command-,:那是 iPadOS 選單列系統自動產生、不能取代的「Settings…」(開 iOS 設定 app 裡這個 app 的頁面),
    /// app 有設定頁後(同一輪測試第二次啟動起)系統會接走它——實測前景變成系統「設定」app(HIG〈The menu bar〉:
    /// Reserve the YourAppName > Settings menu item for opening your app's page in iPadOS Settings)。
    @MainActor
    func openAccountWithShortcut(file: StaticString = #filePath, line: UInt = #line) {
        typeKey(",", modifierFlags: [.command, .option])
        XCTAssertTrue(buttons["settings.accountCard"].firstMatch.waitUntilExists(timeout: 10), "快捷鍵沒有切到設定 tab", file: file, line: line)
        buttons["settings.accountCard"].firstMatch.tap()
        waitForAccountSheet(file: file, line: line)
        XCTAssertNotEqual(
            XCUIApplication(bundleIdentifier: "com.apple.Preferences").state, .runningForeground,
            "快捷鍵開成了系統設定 app", file: file, line: line)
    }

    /// 從帳號頁(或它的子頁)一層層返回到設定根頁(#852:帳號頁是設定 tab 堆疊裡的一頁,沒有 X)並等它消失。
    @MainActor
    func closeAccountSheet(file: StaticString = #filePath, line: UInt = #line) {
        // 沒登入時帳號卡開的是登入／加入 sheet(#1263),不是推入的帳號頁:先按左上關閉鈕收掉它
        // (sheet 蓋住設定根頁時 hosts.add 仍在階層裡,不收掉的話 openSettingsTab 看不出來)。
        let cancel = buttons["member.signIn.cancel"].firstMatch
        if cancel.exists || element("account.signedOut").exists {
            XCTAssertTrue(cancel.waitUntilExists(timeout: 5), "登入／加入 sheet 沒有關閉鈕", file: file, line: line)
            cancel.tap()
        }
        openSettingsTab(file: file, line: line)
        XCTAssertTrue(
            UITestWait.until(timeout: 5) { !self.element("sheet.account").exists && !self.element("account.signedOut").exists },
            "返回後帳號頁沒有離開", file: file, line: line)
    }

    /// 設定 tab 的根頁(主機清單;右上的新增主機鈕只在根頁):已經推進子頁時先一層層返回。
    @MainActor
    func openSettingsTab(file: StaticString = #filePath, line: UInt = #line) {
        openTab(.settings, file: file, line: line)
        popBack(to: buttons["hosts.add"].firstMatch)
        scrollToTopBar(containing: "hosts.add")
        XCTAssertTrue(buttons["hosts.add"].waitUntilExists(timeout: 10), "沒有開出設定 tab 的根頁", file: file, line: line)
    }

    /// 設定 tab 的主機清單裡某台主機的列(`name` 為 `nil` 是第一台)。
    @MainActor
    func settingsHostRow(_ name: String? = nil) -> XCUIElement {
        if let name { return buttons["settings.host.\(name)"].firstMatch }
        return buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "settings.host.")).firstMatch
    }

    /// 設定 tab → 點主機清單的一列,開那台主機的詳細頁(`name` 為 `nil` 是第一台)。不改選取中主機。
    @MainActor
    func openHostDetail(_ name: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        openSettingsTab(file: file, line: line)
        let row = settingsHostRow(name)
        XCTAssertTrue(row.waitUntilExists(timeout: 10), "設定根頁沒有主機 \(name ?? "(第一台)")", file: file, line: line)
        scrollIntoView(row, timeout: 5)
        row.tap()
        XCTAssertTrue(element("hosts.status").waitUntilExists(timeout: 10), "沒有開出主機詳細頁", file: file, line: line)
    }

    /// 設定根頁 → 「用量」列,推入用量頁(#1267:全 app 唯一的用量頁,所有主機合併)。
    @MainActor
    func openUsagePage(file: StaticString = #filePath, line: UInt = #line) {
        openSettingsTab(file: file, line: line)
        let row = buttons["hosts.allUsage"].firstMatch
        XCTAssertTrue(scrollIntoView(row, search: .down) || row.exists, "設定根頁沒有用量入口", file: file, line: line)
        row.tap()
        XCTAssertTrue(element("crossHostUsage.display").waitUntilExists(timeout: 10), "沒有開出用量頁", file: file, line: line)
    }

    /// 主機詳細頁 → 「通知」列,推入通知子頁(#854)。
    @MainActor
    func openHostNotifications(file: StaticString = #filePath, line: UInt = #line) {
        let row = element("hosts.notifications")
        XCTAssertTrue(scrollIntoView(row, search: .down, limit: 12, timeout: 5), "主機頁沒有通知列", file: file, line: line)
        row.tap()
        XCTAssertTrue(element("hosts.notifications.page").waitUntilExists(timeout: 10), "沒有開出通知子頁", file: file, line: line)
    }

    /// 主機詳細頁的 Agent 區(每種 Agent 一列、啟用開關 `hosts.agents.<名稱>` 在列上,就地展開,#1148、#1265、#1354):沒有獨立的 Agent 頁,捲到區塊即可。
    @MainActor
    func openHostAgentsList(file: StaticString = #filePath, line: UInt = #line) {
        let codex = switches["hosts.agents.codex"]
        XCTAssertTrue(scrollIntoView(codex, search: .both, limit: 12, timeout: 10), "主機頁沒有 Agent 區", file: file, line: line)
    }

    /// 返回上一頁(導覽列左上的返回鈕)。
    @MainActor
    func goBackOnePage() {
        let started = Date()
        navigationBars.buttons.element(boundBy: 0).tap()
        // 點按後 XCTest 會等 app 的動畫結束,等不到時一次卡 60 秒(#1713):此時印出 app 還掛著的圖層動畫。
        // 只影響診斷輸出,不影響成敗;要有 `-uiTestingAnimationReport`。
        if Date().timeIntervalSince(started) > 30 { printRemainingAnimations() }
    }

    /// 返回鈕點完卡很久時的診斷輸出(#1713)。
    @MainActor
    func printRemainingAnimations(label: String = "stuck") {
        let probe = otherElements["testing.animations"].firstMatch
        guard probe.exists else { return }
        print("[remaining-animations] \(label): \(probe.value as? String ?? "")")
    }

    /// 聊天 tab 右上的新增聊天(`square.and.pencil`)。
    @MainActor
    func openNewChat(file: StaticString = #filePath, line: UInt = #line) {
        openTab(.chats, file: file, line: line)
        let button = buttons["toolbar.newChat"].firstMatch
        XCTAssertTrue(button.waitUntilExists(timeout: 10), "聊天 tab 沒有新增聊天", file: file, line: line)
        button.tap()
    }

    /// 帳號鈕(#246)開帳號頁，再點步驟卡的「加入」進登入頁(UI 測試沒有會員後台，一律未加入會員)。
    @MainActor
    func openSignInFromAccount(file: StaticString = #filePath, line: UInt = #line) {
        // 沒登入時帳號頁先選登入或加入(#408):選「登入」進登入頁。
        openAccount(file: file, line: line)
        let signIn = buttons["account.entry.signIn"].firstMatch
        XCTAssertTrue(element("account.signedOut").waitUntilExists(timeout: 10), "帳號頁沒有選擇頁", file: file, line: line)
        // 大字級下選擇頁的列在畫面外(lazy,不在 accessibility tree):先捲到看得到。
        scrollIntoView(signIn, search: .down)
        XCTAssertTrue(signIn.waitUntilExists(timeout: 5), "選擇頁沒有「登入」", file: file, line: line)
        signIn.tap()
        XCTAssertTrue(buttons["member.signIn.apple"].firstMatch.waitUntilExists(timeout: 10), "沒有登入頁", file: file, line: line)
    }

    /// 目標就在目前位置附近(同一個區塊的相鄰列):先小幅往回找、再往下找,不從一個方向捲到底再回頭(#1417)。
    @MainActor
    @discardableResult
    func scrollNear(_ target: XCUIElement) -> Bool {
        scrollIntoView(target, search: .up, limit: 3, timeout: 0) || scrollIntoView(target, search: .down, limit: 8, timeout: 5)
    }

    /// 主機詳細頁很長(Agent 設定直接展開,#1417):以快速滑動衝到最底(`hosts.delete` 可點為止),
    /// 底部的區塊(工具、主機服務、名稱與外觀)再從底部往上找,不必一格一格慢慢捲。
    @MainActor
    func flingToBottom() {
        let end = buttons["hosts.delete"]
        scrollUntil(drag: { swipeUp(velocity: .fast) }, done: { end.exists && end.isHittable })
    }

    /// 主機詳細頁的一列(`hosts.connection`、`hosts.delete`…):清單是 lazy 的,先捲到看得到再回傳。
    @MainActor
    func overviewRow(_ identifier: String) -> XCUIElement {
        let row = buttons[identifier].firstMatch
        _ = row.waitUntilExists(timeout: 10)
        scrollIntoView(row, limit: 24, timeout: 5)
        bringIntoVisibleBand(row)
        return row
    }

    @MainActor
    func bringIntoVisibleBand(_ row: XCUIElement) {
        let navBar = navigationBars.firstMatch
        let tabBar = tabBars.firstMatch
        guard row.exists, navBar.exists, tabBar.exists else { return }
        let top = navBar.frame.maxY + 8
        let bottom = tabBar.frame.minY - 8
        scrollUntil(maxDrags: 4, drag: {
            let frame = row.frame
            let delta = frame.maxY > bottom ? -(frame.maxY - bottom + 24) : top - frame.minY + 24
            let start = windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: delta)))
        }, done: { row.frame.maxY <= bottom && row.frame.minY >= top })
    }

    /// 主機詳細頁 → 連線方式頁(設定第 3 層,#1269)→ 點目前使用那一組:推入「Connection Settings」頁(單組連線的編輯器,設定第 4 層,#1375)。
    @MainActor
    func openConnectionSettings(file: StaticString = #filePath, line: UInt = #line) {
        overviewRow("hosts.connection").tap()
        XCTAssertTrue(navigationBars["Connection Methods"].waitUntilExists(timeout: 5), "沒有開出連線方式頁", file: file, line: line)
        let rows = descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'connections.row.'"))
        XCTAssertTrue(rows.firstMatch.waitUntilExists(timeout: 5), "連線方式頁沒有任何一列", file: file, line: line)
        rows.firstMatch.tap()
        XCTAssertTrue(navigationBars["Connection Settings"].waitUntilExists(timeout: 5), "沒有推入連線設定頁", file: file, line: line)
    }

    /// 檔案 tab 右上電腦圖示選單選了某一台:改選取中主機(選單的項目名稱是主機名稱)。
    @MainActor
    func selectHostOnFilesTab(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        openTab(.files, file: file, line: line)
        let picker = buttons["files.host"].firstMatch
        XCTAssertTrue(picker.waitUntilExists(timeout: 10), "檔案 tab 右上沒有電腦圖示選單", file: file, line: line)
        picker.tap()
        let item = buttons[name].firstMatch
        XCTAssertTrue(item.waitUntilExists(timeout: 5), "主機選單沒有 \(name)", file: file, line: line)
        item.tap()
    }

    /// 開帳號頁:切到設定 tab 的根頁,點帳號卡(#852;沒有頭像鈕)。
    @MainActor
    func openAccount(file: StaticString = #filePath, line: UInt = #line) {
        openSettingsTab(file: file, line: line)
        let card = buttons["settings.accountCard"].firstMatch
        XCTAssertTrue(card.waitUntilExists(timeout: 10), "設定根頁沒有帳號卡", file: file, line: line)
        card.tap()
    }

    /// 收起對話的「⋯」選單:點螢幕左緣的留白(選單從右上展開、蓋得到導覽列中央,點那裡會點到選單項目;
    /// 點視窗中段會落在對話內容上)。
    @MainActor
    func dismissConversationMenu(file: StaticString = #filePath, line: UInt = #line) {
        windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        let more = buttons["conversation.more"].firstMatch
        let overflow = buttons["OverflowBarButtonItem"].firstMatch
        let menuItem = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Usage & Context,")).firstMatch
        XCTAssertTrue(UITestWait.until(timeout: 10) {
            !menuItem.exists && ((more.exists && more.isHittable) || (overflow.exists && overflow.isHittable))
        },
                      "「更多」選單沒有收起", file: file, line: line)
    }

    /// 打開對話右上角的「更多」選單並回傳其中的項目(`changes.open`,#381;做完再送與顯示版面已移除,#1193;終端機在頂列,用 `openConversationTerminal`,#844)。
    @MainActor
    func conversationMoreItem(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // 系統選單分段後不帶項目的 identifier,以標題(英文)找。
        let titles = [
            "menu.usage": "Usage & Context", "menu.permissionMode": "Permission Mode", "menu.model": "Model & Effort",
            "menu.todos": "Todos", "menu.backgroundAgents": "Background Agents",
            "changes.open": "Git Changes",
        ]
        let item = buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", identifier, (titles[identifier] ?? identifier) + ",")).firstMatch
        tapToolbarItem("conversation.more", overflowLabel: "More", file: file, line: line)
        // 開一次:選單內容在聊天讀到狀態(Agent 種類、模型)時自己更新,在開著的選單裡等項目出現。
        XCTAssertTrue(item.waitUntilExists(timeout: 10), "「更多」選單沒有 \(identifier)", file: file, line: line)
        return item
    }

    /// 點對話頂列第一層的終端機按鈕(#844);AX 字級時系統把它收進工具列的溢出選單。
    @MainActor
    func openConversationTerminal(file: StaticString = #filePath, line: UInt = #line) {
        tapToolbarItem("terminal.open", overflowLabel: "Terminal", file: file, line: line)
    }

    /// 往下捲過的頁面頂列會收合(收合後只剩小標題、不渲染右側的按鈕):要點頂列按鈕前先把頁面捲回最上面。
    /// 按鈕已經在畫面上就不動;捲不回來不在這裡失敗(後面的斷言會說明找不到什麼)。
    @MainActor
    func scrollToTopBar(containing identifier: String) {
        _ = navigationBars.firstMatch.waitUntilExists(timeout: 10)
        guard !buttons[identifier].firstMatch.exists, !buttons["OverflowBarButtonItem"].firstMatch.exists else { return }
        scrollUntil(maxDrags: 10, drag: {
            windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                .press(forDuration: 0.05, thenDragTo: windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        }, done: { buttons[identifier].firstMatch.exists })
    }

    /// 點工具列右側的項目。AX 字級時系統把右側的項目收進工具列的溢出選單(More):
    /// 選單項目沒有 identifier,以 VoiceOver 也會念的名稱找(名稱不對就是 a11y 問題)。
    @MainActor
    func tapToolbarItem(_ identifier: String, overflowLabel: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = buttons[identifier].firstMatch
        let overflow = buttons["OverflowBarButtonItem"].firstMatch
        scrollToTopBar(containing: identifier)
        XCTAssertTrue(UITestWait.until(timeout: 15) { item.exists || overflow.exists }, "工具列沒有 \(identifier) 也沒有溢出選單", file: file, line: line)
        if item.exists {
            item.tap()
            return
        }
        overflow.tap()
        // 溢出鈕自己的名稱也是「More」。
        let overflowItem = buttons.matching(
            NSPredicate(format: "label == %@ AND identifier != %@", overflowLabel, "OverflowBarButtonItem")).firstMatch
        XCTAssertTrue(overflowItem.waitUntilExists(timeout: 5), "溢出選單裡沒有「\(overflowLabel)」", file: file, line: line)
        overflowItem.tap()
    }

    /// 付費牆沒有固定入口,未加入會員時帳號頁也還沒有「開通」:以深層連結開(#246)。
    @MainActor
    func openPlusPaywall() {
        open(URL(string: "purrdr://plus")!)
    }
}

/// 觸控目標至少 44×44pt。畫面座標是浮點數，44pt 的按鈕可能量成 43.99999999999994,只容許浮點誤差。
@MainActor
func XCTAssertHitTarget(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    let floatingPointError = 0.001
    XCTAssertGreaterThanOrEqual(
        element.frame.width + floatingPointError, 44, "\(element.identifier) 寬度不到 44pt:\(element.frame)", file: file, line: line)
    XCTAssertGreaterThanOrEqual(
        element.frame.height + floatingPointError, 44, "\(element.identifier) 高度不到 44pt:\(element.frame)", file: file, line: line)
}

/// 軟體鍵盤的輸入法。模擬器用系統鍵盤清單的第一個或上次用的(`-AppleKeyboards` 啟動參數不會換掉它)。
enum KeyboardLayout {
    case english
}

extension XCUIApplication {
    /// 軟體鍵盤不是指定的輸入法時按地球鍵切過去(切換會被模擬器記成上次用的)。沒有軟體鍵盤時不做事。
    @MainActor
    func switchKeyboard(to layout: KeyboardLayout) {
        let keyboard = keyboards.firstMatch
        guard keyboard.exists else { return }
        let markers = ["q", "Q"]
        // 地球鍵在鍵盤元素外(底部 home indicator 旁)。
        let nextKeyboard = buttons["Next keyboard"].firstMatch
        // `for … where` 條件不成立時不會結束迴圈,而是空轉剩下的次數、每次還是查詢鍵盤(每次 typeEnglish 白白多約 1 秒):
        // 已經是指定的輸入法就第一次檢查後直接返回。每一圈按一次地球鍵換到下一個輸入法(輪流切換,不是重做失敗的操作)。
        for _ in 0..<5 {
            // iPad 的鍵盤框在 AX 樹裡是未轉向的座標,地球鍵可能在畫面外、點不到(`Failed to scroll to visible`):點不到就放棄切換。
            if markers.contains(where: { keyboard.keys[$0].exists }) || !nextKeyboard.exists || !nextKeyboard.isHittable { return }
            nextKeyboard.tap()
        }
    }
}

extension XCUIElement {
    /// 清空輸入框的草稿(聚焦後連按刪除)。
    @MainActor
    func clearDraft() {
        // 游標不一定在最後：點右下角把游標放到尾端，再依目前字數刪光。
        coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.95)).tap()
        let count = (value as? String)?.count ?? 0
        typeEnglish(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count + 5))
    }

    /// 以英文軟體鍵盤打字：注音等輸入法會把英文變成組字。
    @MainActor
    func typeEnglish(_ text: String) {
        // 點下輸入框後焦點要一下子才到：沒有焦點就 typeText 會失敗。
        // 接收者是 app(終端機的輸入元件不是 XCUIElement 欄位,沒有 `hasKeyboardFocus`):以軟體鍵盤出現為準,不固定白等。
        if elementType == .application {
            _ = XCUIApplication().waitForKeyboard(timeout: 3)
        } else {
            _ = wait(timeout: 3) { ($0.value(forKey: "hasKeyboardFocus") as? Bool) == true }
        }
        let app = XCUIApplication()
        app.switchKeyboard(to: .english)
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, !keyboard.keys["q"].exists, !keyboard.keys["Q"].exists {
            // 軟體鍵盤不是英文、也切不過去(iPad 實測:模擬器記住上次的輸入法「繁體手寫」,地球鍵在畫面外):
            // 不退回 `typeKey`——它會把 `HardwareKeyboardLastSeen` 寫進模擬器的鍵盤偏好,之後所有軟體鍵盤測試都失敗。
            // 直接清楚失敗,請人在模擬器的「設定 > 一般 > 鍵盤」把英文放第一個(或 `xcrun simctl erase "iPhone 17"`)。
            XCTFail("軟體鍵盤不是英文、地球鍵也切不過去,無法輸入「\(text)」。請在模擬器的鍵盤設定把英文放第一個,或 xcrun simctl erase \"iPhone 17\" 後重跑")
            return
        }
        typeText(text)
    }
}

extension XCUIApplication {
    /// 輸入列要「需要第二行、有換行或有附件」才展開(#512):點輸入框後打一個換行，露出模型膠囊。
    @MainActor
    func expandComposer() {
        let text = element("composer.text")
        text.tap()
        text.typeEnglish("\n")
    }
}
