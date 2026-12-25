import XCTest

// UI 測試導航 module(#369):等待、捲動、打開畫面、收鍵盤只有這一份實作。
//
// 為什麼不用 `waitForExistence`:它在第一次檢查前固定等約 1.04 秒(依 2026-11-22 的 log 量測，
// 1,550 次等待裡 95% 第一次檢查就成立，全部白等)。這裡一律先立刻檢查、再以短間隔輪詢。
// 測試檔不要自己寫 `waitForExistence`、`XCTWaiter`、`scrollTo`、`tapWhenReady`、`openAccount`、
// `open(paneID:)`;缺什麼加在這裡。

enum UITestWait {
    /// 輪詢間隔。檢查本身(取 accessibility 快照)就要幾十毫秒，這個值只是不讓它空轉。
    static let pollInterval: TimeInterval = 0.1
    static let maxPollInterval: TimeInterval = 0.5

    /// 一次檢查超過這個秒數,就視為 app 的主執行緒被佔住(取快照要等它)。
    static let unresponsiveThreshold: TimeInterval = 1
    /// app 無回應的時間最多補償這麼久(再久就是真的卡死,讓等待逾時失敗)。
    static let maxUnresponsiveCredit: TimeInterval = 90

    /// 輪詢迴圈兩次取樣之間的間隔;只有這個檔的輪詢能用(`fileprivate`),不能拿來等固定秒數。
    @MainActor
    fileprivate static func pause(_ interval: TimeInterval) {
        // fixedWait: 所有條件輪詢的唯一一處間隔;用 run loop 睡,讓主執行緒仍處理 XCTest 的事件。
        RunLoop.current.run(until: Date().addingTimeInterval(interval))
    }

    /// 先立刻檢查一次，不成立才每隔 `pollInterval` 再查，到 `timeout` 為止。回傳條件最後是否成立。
    ///
    /// `timeout` 算的是 app **有回應**的時間:Debug 版在剛開機的模擬器上第一次畫出某一頁時,主執行緒會被
    /// Swift 型別與協定相符性的第一次查表佔住十幾秒(sample:主執行緒幾乎全在 `swift_conformsToProtocol`),
    /// 這段時間裡取快照的那次檢查本身就拖很久("Timed out while evaluating UI query")。
    /// 檢查拖超過 `unresponsiveThreshold` 的時間不算進 `timeout`(上限 `maxUnresponsiveCredit`),
    /// 所以「等 15 秒」是 app 回應後的 15 秒,不是被冷啟動吃掉的 15 秒。
    @MainActor
    static func until(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        if condition() { return true }
        var deadline = Date().addingTimeInterval(timeout)
        var credit: TimeInterval = 0
        var interval = pollInterval
        while Date() < deadline {
            pause(interval)
            let started = Date()
            if condition() { return true }
            let took = Date().timeIntervalSince(started)
            if took > unresponsiveThreshold, credit < maxUnresponsiveCredit {
                let granted = min(took, maxUnresponsiveCredit - credit)
                credit += granted
                deadline.addTimeInterval(granted)
            }
            // 每次取快照都在打擾 app 的主執行緒(終端機等忙碌畫面會被拖慢)：愈等愈疏，上限 0.5 秒。
            interval = min(interval * 1.5, maxPollInterval)
        }
        return condition()
    }
}

extension XCUIElement {
    /// 這個元素底下畫面樹的文字與位置;兩次相同代表內容沒有捲動或變化。取不到畫面樹回傳 `nil`。
    @MainActor
    var layoutSignature: [String]? {
        guard let root = try? snapshot() else { return nil }
        var result: [String] = []
        var pending: [any XCUIElementSnapshot] = [root]
        while let node = pending.popLast() {
            result.append("\(node.label)|\(String(describing: node.value))|\(Int(node.frame.minX)),\(Int(node.frame.minY))")
            pending += node.children
        }
        return result
    }

    /// 輸入框是不是鍵盤焦點(輸入列沒有收起鍵盤鈕可以當聚焦的訊號,#382)。
    var hasKeyboardFocus: Bool { value(forKey: "hasKeyboardFocus") as? Bool == true }

    /// 等元素出現(取代 `waitForExistence`:不固定多等 1 秒)。
    @MainActor
    @discardableResult
    func waitUntilExists(timeout: TimeInterval) -> Bool {
        UITestWait.until(timeout: timeout) { existsWithoutIdle }
    }

    /// 出現後等位置停下來(最多 1 秒)：換頁、sheet 轉場中元素已經存在，但這時點下去會落空
    /// (舊的 `waitForExistence` 固定多等 1 秒，剛好把這件事遮住)。位置一直在變的元素等滿 1 秒就放行。
    /// 只給確定唯一的元素用(`firstMatch`):查詢有多個符合時取 `frame` 會失敗，所以不放進一般的 `waitUntilExists`。
    @MainActor
    @discardableResult
    func waitUntilExistsAndSettled(timeout: TimeInterval) -> Bool {
        guard waitUntilExists(timeout: timeout) else { return false }
        waitUntilFrameStops()
        return true
    }

    @MainActor
    func waitUntilFrameStops() {
        let deadline = Date().addingTimeInterval(1)
        var previous = frame
        while Date() < deadline {
            UITestWait.pause(0.08)
            let current = frame
            if current == previous { return }
            previous = current
        }
    }

    /// 不等 app idle 的存在檢查(`waitForExistence` 內部用的 `existsNoRetry`)。
    /// 一般的 `exists` 會先等 app 閒置：畫面有持續動畫時一次就卡 60 秒，輪詢就變成輪流卡 60 秒。
    /// 等待用這個;已經確定畫面穩定、要斷言時才用 `exists`。
    @MainActor
    var existsWithoutIdle: Bool {
        Self.existsNoRetry.evaluate(with: self)
    }

    private static let existsNoRetry = NSPredicate(format: "existsNoRetry == 1")

    /// 等元素消失。
    @MainActor
    @discardableResult
    func waitUntilGone(timeout: TimeInterval) -> Bool {
        UITestWait.until(timeout: timeout) { !existsWithoutIdle }
    }

    /// 等元素出現且可點。
    @MainActor
    @discardableResult
    func waitUntilHittable(timeout: TimeInterval) -> Bool {
        UITestWait.until(timeout: timeout) { exists && isHittable }
    }

    /// 等元素出現(換頁動畫)再點。
    @MainActor
    func tapWhenReady(timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitUntilExists(timeout: timeout), "\(identifier) 沒有出現", file: file, line: line)
        tap()
    }

    /// 把開關切到指定值(`"1"`／`"0"`):等開關出現、可點且位置穩定後,點一次開關本身(內層的 UISwitch),
    /// 再等 value 改變;已經是目標值就不點。沒切成就回傳 `false`,不再點(重點一次會蓋住「點擊被吞掉」的問題)。
    /// 切換後版面重排、開關被捲出畫面(lazy 清單不在 accessibility tree)時,以 `reveal` 捲回來再讀 value。
    @MainActor
    func setSwitch(to value: String, timeout: TimeInterval = 5, reveal: (() -> Bool)? = nil) -> Bool {
        guard waitUntilExistsAndSettled(timeout: timeout) else { return false }
        if (self.value as? String) == value { return true }
        guard wait(timeout: timeout, until: { $0.isEnabled && $0.isHittable }) else { return false }
        waitUntilFrameStops()
        let inner = switches.firstMatch
        (inner.exists ? inner : self).tap()
        if waitForValue(value, timeout: timeout) { return true }
        if !exists, let reveal { _ = reveal() }
        return exists && (self.value as? String) == value
    }

    /// 等 accessibility label 變成指定值。
    @MainActor
    func waitForLabel(_ label: String, timeout: TimeInterval) -> Bool {
        UITestWait.until(timeout: timeout) { exists && self.label == label }
    }

    /// 等 accessibility value 變成指定字串。
    @MainActor
    func waitForValue(_ value: String, timeout: TimeInterval) -> Bool {
        UITestWait.until(timeout: timeout) { exists && (self.value as? String) == value }
    }

    /// 等 accessibility label 包含指定文字。
    @MainActor
    func waitForLabel(containing text: String, timeout: TimeInterval) -> Bool {
        UITestWait.until(timeout: timeout) { exists && label.contains(text) }
    }

    /// 等任意條件(給 `value` 以外的屬性，例如 `hasKeyboardFocus`、`isSelected`)。
    @MainActor
    func wait(timeout: TimeInterval, until condition: (XCUIElement) -> Bool) -> Bool {
        UITestWait.until(timeout: timeout) { condition(self) }
    }

    /// 等 NSPredicate(以元素為對象，例如 `"isEnabled == true"`)成立。
    @MainActor
    func wait(for predicate: NSPredicate, timeout: TimeInterval) -> Bool {
        UITestWait.until(timeout: timeout) { predicate.evaluate(with: self) }
    }

    /// 斷言 value 在期限內變成指定字串。
    @MainActor
    func expectValue(_ value: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForValue(value, timeout: timeout),
                      "\(identifier) 不是「\(value)」:\(String(describing: self.value))", file: file, line: line)
    }

    /// 斷言 value(字串)在期限內包含指定文字(終端機畫面等)。
    @MainActor
    func expectValue(containing text: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let found = UITestWait.until(timeout: timeout) { exists && (value as? String)?.contains(text) == true }
        XCTAssertTrue(found, "畫面沒有出現「\(text)」:\(value ?? "nil")", file: file, line: line)
    }

    /// 斷言 label 在期限內包含指定文字。
    @MainActor
    func expectLabel(containing text: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForLabel(containing: text, timeout: timeout), "\(identifier) 沒有「\(text)」:\(label)", file: file, line: line)
    }
}

extension XCUIApplication {
    /// 新增主機引導儲存 SSH 主機後的主機服務那一頁(#778):Demo 主機已裝好主機服務,顯示「已就緒」,按「繼續」往下。
    @MainActor
    func continuePastHostServiceCheck(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element("hostServiceInstall.done").waitUntilExists(timeout: 15), "儲存 SSH 主機後沒有主機服務已就緒", file: file, line: line)
        buttons["hostServiceInstall.continue"].tapWhenReady()
    }

    /// 以 accessibility identifier 找任何種類的元素(各類別不再各寫一份 `element(_:in:)`)。
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any)[identifier].firstMatch
    }

    /// 識別碼相同、label 以 `prefix` 開頭的元素(卡片標題、縮圖等同一種元素有好幾個時)。
    func element(_ identifier: String, labelPrefix prefix: String) -> XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", identifier, prefix)).firstMatch
    }

    /// 捲動搜尋的方向：`down` 內容往上捲(`swipeUp`,往下找)、`up` 往上找(`swipeDown`),`both` 先往下找再往上找。
    enum ScrollSearch {
        case down
        case up
        case both
    }

    /// 唯一的「捲到出現」迴圈(#1683):拖一次、看一次。停止條件:`done` 成立;拖完畫面內容沒變(到底了,再拖也不會有,
    /// 立刻回傳);`maxDrags` 只是內容一直在變(轉圈、串流)時的上限。回傳 `done()`,由呼叫端斷言並說明。
    /// `container` 是拿來判斷「有沒有捲動」的範圍(預設整個 app)。
    @MainActor
    @discardableResult
    func scrollUntil(in container: XCUIElement? = nil, maxDrags: Int = 40, drag: () -> Void, done: () -> Bool) -> Bool {
        let scroller = container ?? self
        var previous = scroller.layoutSignature
        for _ in 0..<maxDrags {
            if done() { return true }
            drag()
            let current = scroller.layoutSignature
            // 取不到畫面樹(轉場中)不算到底。畫面沒變時,內容可能還在非同步更新:再等它變一次才算到底。
            // fixedWait: 「已經到底」沒有任何完成訊號,只能以一段時間內畫面不變判定。
            if current != nil, current == previous, !UITestWait.until(timeout: 3, { done() || scroller.layoutSignature != previous }) { break }
            previous = current
        }
        return done()
    }

    /// 一層層返回到 `target` 出現(每一圈退一層,不是重做同一個操作):退完一層等導覽列換成上一層的內容再看。
    @MainActor
    func popBack(to target: XCUIElement, maxLevels: Int = 8) {
        for _ in 0..<maxLevels {
            if target.exists && target.isHittable { return }
            let bar = navigationBars.firstMatch
            let before = bar.layoutSignature
            bar.buttons.element(boundBy: 0).tap()
            _ = UITestWait.until(timeout: 5) { bar.layoutSignature != before || (target.existsWithoutIdle && target.isHittable) }
        }
    }

    /// 捲到元素出現、可點，且不在鍵盤底下。列表是 lazy,畫面外的列不在 accessibility tree,所以邊捲邊找。
    ///
    /// 先立刻檢查：已經看得到就不捲。`container` 是要滑動的捲動區(預設整個 app;帳號頁等 sheet 傳它的元素)。
    /// 捲完還沒看到、`timeout` 又大於 0 時，再輪詢到期限(內容是非同步才出現的，例如連線失敗後才冒出的錯誤行)。
    /// 回傳最後是否看得到(不 assert,由呼叫端決定)。
    @MainActor
    @discardableResult
    func scrollIntoView(_ target: XCUIElement, in container: XCUIElement? = nil,
                        search: ScrollSearch = .both, limit: Int = 6, timeout: TimeInterval = 0) -> Bool {
        let keyboard = keyboards.firstMatch
        func isReachable() -> Bool {
            guard target.exists && target.isHittable else { return false }
            // 鍵盤的存在與位置要一次取(snapshot):先 `exists` 再讀 `frame` 是兩次查詢,
            // 鍵盤正好在收起時第二次找不到("No matches found … Descendants matching type Keyboard"),整個測試就失敗。
            // snapshot 找不到鍵盤會丟錯,等於沒有鍵盤擋著。
            guard keyboard.exists, let keyboardTop = (try? keyboard.snapshot())?.frame.minY else { return true }
            return target.frame.maxY < keyboardTop
        }
        if isReachable() { return true }
        let scroller = container ?? self
        // 鍵盤開著時改用慢速拖:快速滑動的起點落在可選取文字(例如指令框)上時不會捲動,慢速拖可以。
        func scroll(up: Bool) {
            guard keyboard.exists else { return up ? scroller.swipeUp() : scroller.swipeDown() }
            let high = scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            let low = scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            (up ? low : high).press(forDuration: 0.05, thenDragTo: up ? high : low)
        }
        if search != .up {
            scrollUntil(in: container, maxDrags: limit, drag: { scroll(up: true) }, done: isReachable)
        }
        if search != .down {
            scrollUntil(in: container, maxDrags: limit, drag: { scroll(up: false) }, done: isReachable)
        }
        return UITestWait.until(timeout: timeout, isReachable)
    }

    /// 新增主機引導配對頁的「Enter It Manually」展開列(#865 起引導在設定 tab 裡,上面有 tab 列,底部面板的按鈕也變高):
    /// 頁面停在最上面時這一列在底部玻璃面板(`guide.panel`)底下,點下去落在面板上、展不開。
    /// 以沒有慣性的拖曳把它捲到面板上方再點,並等配對位址欄出現。
    @MainActor
    func openManualPairing(file: StaticString = #filePath, line: UInt = #line) {
        let row = buttons["Enter It Manually"].firstMatch
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "沒有「Enter It Manually」", file: file, line: line)
        let panel = descendants(matching: .any)["guide.panel"].firstMatch
        // `guide.panel` 是面板裡的 ScrollView(#1204),玻璃本身比它上緣再往上一個內距(14pt):以玻璃上緣計算蓋住的範圍。
        let glassInset: CGFloat = 14
        scrollUntil(maxDrags: 4, drag: {
            let overlap = row.frame.maxY - (panel.frame.minY - glassInset) + 40
            let start = windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -overlap)))
        }, done: { !panel.exists || row.frame.maxY <= panel.frame.minY - glassInset - 8 })
        XCTAssertFalse(panel.exists && row.frame.maxY > panel.frame.minY - glassInset, "「Enter It Manually」被底部面板蓋住:\(row.frame) \(panel.frame)", file: file, line: line)
        row.tap()
        // 欄位出現時還在展開動畫裡(實測第一次點到時只有 114×8、位置也不對,點下去沒有拿到焦點,`typeText` 失敗):
        // 等位置與大小停下來才回傳,呼叫端接著點欄位。
        let field = textFields["guide.field.pairAddress"]
        XCTAssertTrue(field.waitUntilExists(timeout: 5), "「Enter It Manually」沒有展開", file: file, line: line)
        // 展開後 app 還會再捲一次,把欄位捲到面板上緣之上(`onChange(of: manualExpanded)` 延後 350ms 才捲):
        // 展開動畫停下來時那一捲還沒開始(實測欄位 y 628 → 519 → 461),此時點欄位會點在移動中的位置、沒有拿到焦點。
        // 以「欄位已在面板玻璃上緣之上」當完成條件(不是等一段時間),之後再等位置停下。
        if panel.exists {
            XCTAssertTrue(field.wait(timeout: 5) { $0.frame.maxY <= panel.frame.minY - glassInset }, "欄位沒有捲到底部面板上方:\(field.frame) \(panel.frame)", file: file, line: line)
        }
        field.waitUntilFrameStops()
    }

    /// 帳號頁／設定頁等 sheet 是 lazy List:捲到元素出現。
    @MainActor
    @discardableResult
    func scrollSheet(_ sheetIdentifier: String, to target: XCUIElement, search: ScrollSearch = .both,
                     limit: Int = 8, timeout: TimeInterval = 0) -> Bool {
        scrollIntoView(target, in: element(sheetIdentifier), search: search, limit: limit, timeout: timeout)
    }

    /// 聊天頂列右上的用量環(#739:聊天頂端沒有標題;以這顆鈕當「聊天畫面已出現」的錨點)。
    var conversationBar: XCUIElement { buttons["conversation.usage"].firstMatch }

    /// 從聊天列表(Spaces)點開某台主機某個 Agent 的聊天(Tab 列 `spaces.tab.<主機身分>/<tab>`,見 `chatRowID`;Demo 主機身分是 `demo`)。
    /// Tab 有多個 Pane(Demo 的 `w3`)時先開版面圖、再點 Agent 方塊。
    @MainActor
    func openConversation(paneID: String, host: String = "demo", file: StaticString = #filePath, line: UInt = #line) {
        let row = element(chatRowID(paneID, host: host))
        XCTAssertTrue(reveal(row), "沒有看到 \(host) 主機的 Agent \(paneID)", file: file, line: line)
        tapUncovered(row, file: file, line: line)
        let block = buttons["layout.block.\(paneID)"]
        // Tab 有版面圖時先出現方塊,沒有就直接進聊天:等其中一個出現,不固定等版面圖。
        let list = descendants(matching: .any)["conversation.list"].firstMatch
        _ = UITestWait.until(timeout: 15) { block.existsWithoutIdle || conversationBar.existsWithoutIdle || list.existsWithoutIdle }
        if block.exists { block.tap() }
        // 推進聊天畫面的轉場中，標題列的按鈕已經存在但點不到：等標題列停下。
        XCTAssertTrue(waitForConversationScreen(), "沒有開出聊天畫面", file: file, line: line)
    }

    /// 對話內容載入完成:有 Agent 訊息、載入骨架不在。不拿使用者訊息當訊號——列表是 lazy、打開時停在最新,
    /// 較早的列依內容高度可能在畫面外、不在 accessibility tree。
    @MainActor
    @discardableResult
    func waitForConversationContent(timeout: TimeInterval = 10) -> Bool {
        element("conversation.agent").waitUntilExists(timeout: timeout)
            && element("conversation.loading").waitUntilGone(timeout: timeout)
    }

    /// 聊天畫面已出現:用量環在頂列、或(AX 字級時系統把它收進溢出選單)對話列表在畫面上。
    /// 只看用量環會在最大字級下誤判沒開出聊天;列表的識別碼只有聊天畫面有,不會被聊天列表誤認。
    @MainActor
    func waitForConversationScreen(timeout: TimeInterval = 15) -> Bool {
        let list = descendants(matching: .any)["conversation.list"].firstMatch
        guard UITestWait.until(timeout: timeout, { conversationBar.exists || list.exists }) else { return false }
        (conversationBar.exists ? conversationBar : list).waitUntilFrameStops()
        return true
    }

    /// 以 UI 測試模式啟動並進入某個 Demo 主機 Agent 的聊天。
    @MainActor
    static func launchUITestingConversation(paneID: String, host: String = "demo", flags: [LaunchFlag] = [],
                                            arguments: [String] = [], contentSize: String? = nil, viaLink: Bool = false,
                                            file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = launchUITesting(flags: flags, arguments: arguments, contentSize: contentSize)
        if viaLink {
            app.openConversationByLink(paneID: paneID, host: host, file: file, line: line)
        } else {
            app.openConversation(paneID: paneID, host: host, file: file, line: line)
        }
        return app
    }

    /// 以測試連結 `purrdr://testing-chat` 直接開到聊天(#723),不點列表。只有 `-uiTesting` 才認得這個連結。
    /// 連結在 app 啟動完成(列表出現)後才送;開出聊天標題列才算就緒,沒開出就失敗(不重送、不固定等待)。
    /// 日常組的 `DailySmokeUITests` 仍走 `openConversation` 真的點聊天列。
    @MainActor
    func openConversationByLink(paneID: String, host: String = "demo", file: StaticString = #filePath, line: UInt = #line) {
        var components = URLComponents()
        components.scheme = "purrdr"
        components.host = "testing-chat"
        components.queryItems = [URLQueryItem(name: "host", value: host), URLQueryItem(name: "pane", value: paneID)]
        guard let url = components.url else { return XCTFail("組不出測試連結", file: file, line: line) }
        // 連結要等列表上有這一列(不點它)才送:Agent 列表讀到之前聊天頁找不到它。
        XCTAssertTrue(reveal(element(chatRowID(paneID, host: host))), "連結送出前列表上沒有 \(host) 主機的 Agent \(paneID)", file: file, line: line)
        // 不用 `XCUIApplication.open(_:)`:它會重新啟動 app(測試輸出出現第二次 Launch),連結在冷啟動、列表還沒讀到 Agent 時就到,
        // 聊天頁找不到該 Agent 只顯示警告。系統的 open 送給執行中的 app(`onOpenURL`),不重啟、不彈確認。
        XCUIDevice.shared.system.open(url)
        XCTAssertTrue(conversationBar.waitUntilExistsAndSettled(timeout: 15), "測試連結沒有開出聊天畫面", file: file, line: line)
    }

    /// 開帳號頁(設定 tab 根頁的帳號卡,#852)並等 `sheet.account` 出現。
    @MainActor
    func openAccountSheet(file: StaticString = #filePath, line: UInt = #line) {
        openAccount(file: file, line: line)
        XCTAssertTrue(element("sheet.account").waitUntilExists(timeout: 10), "沒有開出帳號頁", file: file, line: line)
    }

    /// 收起軟體鍵盤：點對話的空白處(輸入列沒有收起鍵盤鈕,#382),等鍵盤消失。沒有鍵盤時立刻返回
    /// (送出後鍵盤本來就會收起,#329;不為了「也許還在」多等)。
    @MainActor
    func dismissKeyboard(file: StaticString = #filePath, line: UInt = #line) {
        let keyboard = keyboards.firstMatch
        guard keyboard.exists else { return }
        guard let height = blankTapHeight() else {
            return XCTFail("找不到不會點到連結或按鈕的空白處來收鍵盤", file: file, line: line)
        }
        var tapped = false
        let gone = UITestWait.until(timeout: 5) {
            if !tapped {
                windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: height)).tap()
                tapped = true
            }
            return !keyboard.exists
        }
        XCTAssertTrue(gone, "鍵盤沒有收起", file: file, line: line)
        // 鍵盤收起後輸入列與對話還在動(捲回最新一列)：等版面停下再讓測試去點。
        _ = waitForSettledLayout([element("composer.text")], timeout: 3)
    }

    /// 收鍵盤要點的高度(視窗比例):避開可以點的元素(連結、按鈕)。點到訊息裡的連結(或緊鄰它,
    /// 文字元件的可點範圍比外框大)會開 Safari,之後的長按落在切回 app 的途中而沒有作用;點到按鈕會
    /// 觸發動作。位置連續兩次相同才算數。
    @MainActor
    private func blankTapHeight() -> CGFloat? {
        var previous: [CGRect]?
        var hitAreas: [CGRect] = []
        _ = UITestWait.until(timeout: 3) {
            hitAreas = tappableAreas()
            defer { previous = hitAreas }
            return hitAreas == previous
        }
        let window = windows.firstMatch.frame
        return [0.25, 0.2, 0.3, 0.225, 0.275, 0.175, 0.325, 0.15, 0.35, 0.375, 0.4].first { fraction in
            let point = CGPoint(x: window.midX, y: window.minY + window.height * fraction)
            return !hitAreas.contains { $0.contains(point) }
        }
    }

    /// 可點元素的範圍(含外擴):連結 24pt(文字元件的命中容許範圍)、啟用的按鈕 8pt。
    @MainActor
    private func tappableAreas() -> [CGRect] {
        guard let root = try? snapshot() else { return [] }
        var pending: [any XCUIElementSnapshot] = [root]
        var areas: [CGRect] = []
        while let node = pending.popLast() {
            if node.elementType == .link { areas.append(node.frame.insetBy(dx: -24, dy: -24)) }
            if node.elementType == .button, node.isEnabled { areas.append(node.frame.insetBy(dx: -8, dy: -8)) }
            pending += node.children
        }
        return areas
    }

    /// 等這些元素的位置連續兩次取樣都不變(動畫、捲動停下)。
    @MainActor
    @discardableResult
    func waitForSettledLayout(_ elements: [XCUIElement], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var previous = elements.map(\.frame)
        while Date() < deadline {
            UITestWait.pause(0.2)
            let current = elements.map(\.frame)
            if current == previous { return true }
            previous = current
        }
        return false
    }

    /// 等軟體鍵盤出現並停止移動(動畫中點擊或滑動會落在還沒定位的版面上)。
    @MainActor
    @discardableResult
    func waitForKeyboard(timeout: TimeInterval = 5) -> Bool {
        let keyboard = keyboards.firstMatch
        guard keyboard.waitUntilExists(timeout: timeout) else { return false }
        let deadline = Date().addingTimeInterval(3)
        // 以 snapshot 一次取得位置(鍵盤收起中時 `frame` 會因找不到鍵盤而讓測試失敗);找不到就當這次取樣沒有鍵盤。
        var previous = (try? keyboard.snapshot())?.frame
        while Date() < deadline {
            UITestWait.pause(0.15)
            let current = (try? keyboard.snapshot())?.frame
            if current != nil, current == previous { return true }
            previous = current
        }
        return false
    }

    /// 對話列表(`UICollectionView`,ADR-0014);原本的 `ScrollView` 查詢改指到它。
    @MainActor
    var conversationList: XCUIElement { collectionViews["conversation.list"] }

    /// 點文字欄叫出鍵盤,以「欄位真的取得焦點」為準:剛推進頁面時欄位的轉場還沒停,點擊可能落空,
    /// 所以等欄位可點且位置停下才點一次;焦點沒到就回傳 `false`。
    @MainActor
    func focusTextField(_ field: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        guard field.waitUntilHittable(timeout: timeout) else { return false }
        field.waitUntilFrameStops()
        field.tap()
        return field.wait(timeout: timeout) { ($0.value(forKey: "hasKeyboardFocus") as? Bool) == true }
    }

    /// 等鍵盤收起(自己按「完成」或 return 之後)。
    @MainActor
    func waitForKeyboardToHide(timeout: TimeInterval = 3) -> Bool {
        keyboards.firstMatch.waitUntilGone(timeout: timeout)
    }
}

extension XCUIApplication {
    /// 對話從底部開啟、列是 lazy 的：元素還沒建立或在畫面外時一次捲一點(先往下找較新的訊息，再往上找)，
    /// 直到它整個在對話區內。
    @MainActor
    @discardableResult
    func revealInConversation(_ target: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let list = conversationList
        guard list.waitUntilExists(timeout: timeout) else { return false }
        _ = target.waitUntilExists(timeout: 3)
        for attempt in 0..<16 {
            // 每一輪:畫面樹取一次(列表、導覽列、遮蓋元素的位置),目標取一次(存在與位置);
            // 不再逐項跨行程查 exists／frame(#720)。可點擊只在位置已經在範圍內時才問。
            let layout = ConversationLayout(app: self, fallbackList: list)
            let visible = layout.visibleRange
            // 目標還沒排出來(LazyVStack)時不取快照:對不存在的元素取快照會內建重試約 3 秒,
            // 16 輪下來光這項就吃掉 testAgentFiles 的一半時間(3 分鐘上限,#1474)。`exists` 不重試。
            let targetFrame = target.exists ? (try? target.snapshot())?.frame : nil
            if let frame = targetFrame, frame.minY >= visible.lowerBound, frame.maxY <= visible.upperBound, target.isHittable {
                return true
            }
            // 還沒排出來(LazyVStack 只排可見附近的列):先往下(較新的訊息)找幾次，再往上找(#251)。
            let isBelow = targetFrame.map { $0.midY > (visible.lowerBound + visible.upperBound) / 2 } ?? (attempt < 8)
            // 在看得到的範圍裡拖，不從蓋在對話上的卡片開始。
            let height = visible.upperBound - visible.lowerBound
            let origin = coordinate(withNormalizedOffset: .zero)
            func point(_ fraction: CGFloat) -> XCUICoordinate {
                origin.withOffset(CGVector(dx: layout.listMidX, dy: visible.lowerBound + height * fraction))
            }
            let start = point(isBelow ? 0.8 : 0.2)
            let end = point(isBelow ? 0.3 : 0.7)
            start.press(forDuration: 0.1, thenDragTo: end)
            _ = target.waitUntilExists(timeout: 1)
        }
        return target.exists && target.isHittable
    }
}

extension XCUIApplication {
    /// 對話真正看得到的範圍(一次畫面樹取樣,見 `ConversationLayout`)。
    @MainActor
    func visibleConversationRange(of list: XCUIElement) -> ClosedRange<CGFloat> {
        ConversationLayout(app: self, fallbackList: list).visibleRange
    }
}

/// 對話畫面一次畫面樹取樣的結果(#720):對話真正看得到的範圍是導覽列下緣到輸入列上方的元素
/// (建議卡、註記、停止列、輸入框)之間。捲動視圖本身一路延伸到輸入列與導覽列底下，
/// 只看它的 frame 會點到蓋在上面的卡片(#251)。整棵畫面樹只取一次 snapshot，位置在測試端計算。
struct ConversationLayout {
    /// 蓋在對話底部的元素:提問期間頁籤與動作(`question.dock`,#807)取代輸入列;Demo 模式的結束膠囊(`demo.exit`,#741)浮在最下面。
    static let coverIdentifiers = [
        "conversation.suggestion", "youShouldKnow.note", "youShouldKnow.compact", "composer.stop", "composer.text", "composer.denyReasonHint", "question.dock", "demo.exit",
    ]
    /// 蓋在對話頂端的元素(跨聊天「需要你」橫幅在導覽列下面,#530):列表內容在它底下捲過,點到會變成點橫幅(換去別的聊天)。
    static let topCoverIdentifiers = ["needsYou.banner"]

    let visibleRange: ClosedRange<CGFloat>
    let listMidX: CGFloat

    /// 取一次畫面樹；取不到(畫面正在轉場)時退回只查列表本身。
    @MainActor
    init(app: XCUIApplication, fallbackList: XCUIElement) {
        guard let tree = try? app.snapshot() else {
            let frame = fallbackList.frame
            visibleRange = frame.minY...max(frame.minY, frame.maxY)
            listMidX = frame.midX
            return
        }
        var listFrame: CGRect?
        var navigationBarMaxY: CGFloat?
        var topCoverMaxY: CGFloat?
        var coverTops: [CGFloat] = []
        var seen = Set<String>()
        func walk(_ node: any XCUIElementSnapshot) {
            let id = node.identifier
            if id == "conversation.list", node.elementType == .collectionView, listFrame == nil { listFrame = node.frame }
            if node.elementType == .navigationBar, navigationBarMaxY == nil { navigationBarMaxY = node.frame.maxY }
            if Self.topCoverIdentifiers.contains(id), topCoverMaxY == nil { topCoverMaxY = node.frame.maxY + 8 }
            // 與 `element(id).exists` 一樣，同一個識別碼取第一個。
            if Self.coverIdentifiers.contains(id), seen.insert(id).inserted { coverTops.append(node.frame.minY - 8) }
            node.children.forEach(walk)
        }
        walk(tree)
        let list = listFrame ?? fallbackList.frame
        let top = max(list.minY, navigationBarMaxY ?? list.minY, topCoverMaxY ?? list.minY)
        let bottom = min(list.maxY, coverTops.min() ?? list.maxY)
        visibleRange = top...max(top, bottom)
        listMidX = list.midX
    }
}

extension XCUIApplication {
    /// 等整個畫面停下來：連續兩張截圖相同(最多等 `timeout` 秒;有永遠在動的元素就放行)。
    /// 比對的是像素，不受查詢是否唯一影響;每張截圖約 0.2 秒，只給稽核這類要量畫面的地方用。
    @MainActor
    @discardableResult
    func waitForVisualSettle(timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var previous = screenshot().pngRepresentation
        while Date() < deadline {
            UITestWait.pause(0.1)
            let current = screenshot().pngRepresentation
            if current == previous { return true }
            previous = current
        }
        return false
    }
}

extension XCUIApplication {
    /// 終端機的標題與副標題(系統導覽列的標題＋副標題,#621):名稱與連線狀態,以「 | 」連起來。
    @MainActor
    var terminalHeader: String {
        // 有標題選單(#920,Agent 狀態與停止、建議)時標題是按鈕,所以一併取。
        // 一次取整棵導覽列快照再走訪:`allElementsBoundByIndex` 先數個數、再逐個查,導覽列元素在兩次查詢之間變動
        // (系統邊緣效果、標題在 StaticText 與 Button 之間切換)時會報 "No matches found for Element at index N"。
        guard let snapshot = try? navigationBars.firstMatch.snapshot() else { return "" }
        var labels: [String] = []
        func collect(_ node: XCUIElementSnapshot) {
            if node.elementType == .staticText || node.elementType == .button, !node.label.isEmpty {
                labels.append(node.label)
            }
            node.children.forEach(collect)
        }
        snapshot.children.forEach(collect)
        return labels.joined(separator: " | ")
    }

    /// 等終端機的標題或狀態含指定文字。
    /// Demo 模式中,浮動 tab 膠囊上方的「Demo 模式 · 結束 Demo」膠囊(#741)。
    var demoExitCapsule: XCUIElement { descendants(matching: .any)["demo.exit"].firstMatch }

    /// Demo 模式中,把目前 tab 的列表捲到底,最後一列要完整在「結束 Demo」膠囊上方、而且點得到(#995):
    /// 否則靠底的列被膠囊蓋住,點下去變成開結束確認。
    /// 以畫面樹一次取所有 cell 的位置,最底的一列 = 最大的 maxY;連續兩次捲動位置不變就算到底。
    /// 兩道檢查:frame 在膠囊 minY 之上,且該列 `isHittable`(被別的元素蓋住時系統回 false)。結束時捲回原位。
    @MainActor
    func assertLastRowClearsDemoCapsule(_ tab: AppTab, file: StaticString = #filePath, line: UInt = #line) {
        let capsule = demoExitCapsule
        XCTAssertTrue(capsule.waitUntilExists(timeout: 10), "\(tab.rawValue) 沒有結束膠囊", file: file, line: line)
        let capsuleTop = capsule.frame.minY

        // 取不到畫面樹(轉場中)不算「位置沒變」:等到取得為止;逾時明確失敗。
        func lowestCellBottom() -> CGFloat? {
            var result: CGFloat?
            _ = UITestWait.until(timeout: 5) {
                guard let tree = try? snapshot() else { return false }
                var maxY: CGFloat?
                @MainActor func walk(_ node: any XCUIElementSnapshot) {
                    if node.elementType == .cell, node.frame.height > 0 { maxY = max(maxY ?? node.frame.maxY, node.frame.maxY) }
                    node.children.forEach(walk)
                }
                walk(tree)
                result = maxY
                return true
            }
            return result
        }

        var previous: CGFloat?
        var unchanged = 0
        var swipes = 0
        while unchanged < 2, swipes < 12 {
            swipeUp(velocity: .fast)
            swipes += 1
            guard let current = lowestCellBottom() else {
                XCTFail("\(tab.rawValue) 取不到畫面樹或列表沒有任何 cell(結構不是 List/Collection?)", file: file, line: line)
                return
            }
            unchanged = current == previous ? unchanged + 1 : 0
            previous = current
        }
        guard unchanged >= 2, let bottom = previous else {
            XCTFail("\(tab.rawValue) 捲了 \(swipes) 次還沒到底", file: file, line: line)
            return
        }
        XCTAssertLessThanOrEqual(bottom, capsuleTop + 1, "\(tab.rawValue) 捲到底後最後一列(最底 maxY \(bottom))被結束膠囊(minY \(capsuleTop))蓋住", file: file, line: line)
        // 最底的那一列:同一個位置的 cell 必須是 isHittable(沒被膠囊或別的元素蓋住)。
        let lowest = cells.allElementsBoundByIndex.max { $0.frame.maxY < $1.frame.maxY }
        XCTAssertTrue(lowest?.isHittable == true, "\(tab.rawValue) 捲到底後最後一列點不到(被蓋住或不在畫面內)", file: file, line: line)
        XCTAssertFalse(alerts.firstMatch.exists, "\(tab.rawValue) 檢查期間不該出現結束確認", file: file, line: line)
        scrollUntil(drag: { swipeDown(velocity: .fast) }, done: { false })
    }

    /// 點結束膠囊並在確認對話框按「End Demo Mode」(#741)。
    @MainActor
    func endDemoMode(file: StaticString = #filePath, line: UInt = #line) {
        demoExitCapsule.tapWhenReady(file: file, line: line)
        XCTAssertTrue(alerts.firstMatch.waitUntilExists(timeout: 5), "結束 Demo 沒有先確認", file: file, line: line)
        alerts.buttons["demo.exit.confirm"].firstMatch.tapWhenReady(file: file, line: line)
    }

    @MainActor
    func waitForTerminalHeader(containing text: String, timeout: TimeInterval) -> Bool {
        UITestWait.until(timeout: timeout) { terminalHeader.contains(text) }
    }
}
