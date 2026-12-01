import XCTest

/// PROTOTYPE #766(可丟,不進整合分支):捲動中 UILabel、停下換 UITextView 會不會位移或跟手勢衝突。
///
/// 每個模式啟動一次 app(環境變數 `PURRDR_PROTOTYPE_766` 換掉主畫面),做完所有量測後印一行 `[proto766] …` 並附在 xcresult。
/// 這裡只在量測本身失效時失敗(讀不到值);量到的數字由人判讀。在 Mac 上:
///   scripts/ui-test.sh -only-testing:PurrdrUITests/Prototype766TextSwapUITests
///   grep '\[proto766\]' 最新的 xcodebuild 輸出
final class Prototype766TextSwapUITests: XCTestCase {
    private static let environmentKey = "PURRDR_PROTOTYPE_766"
    private static let rowPrefix = "proto766.row."

    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor func testLabelMode() { runScenario(mode: "label") }
    @MainActor func testTextViewMode() { runScenario(mode: "textView") }
    @MainActor func testSwapMode() { runScenario(mode: "swap") }

    @MainActor func testScrollHitchesLabelMode() { measureScrolling(mode: "label") }
    @MainActor func testScrollHitchesTextViewMode() { measureScrolling(mode: "textView") }
    @MainActor func testScrollHitchesSwapMode() { measureScrolling(mode: "swap") }

    // MARK: - 情境

    @MainActor
    private func runScenario(mode: String) {
        let app = launch(mode: mode)
        let list = app.element("proto766.list")
        XCTAssertTrue(list.waitUntilExists(timeout: 20), "原型畫面沒有出現(環境變數沒生效?)")
        XCTAssertNotNil(Self.report("mode", of: list), "讀不到量測值")
        var findings = ["mode=\(mode)"]

        findings.append("voOrderTop=\(voiceOverOrder(app))")
        findings.append("linkTap=\(tapFirstLink(app, list: list))")
        findings.append("longPressIdle=\(longPressKind(app, list: list) { app.element(Self.rowPrefix + "0").press(forDuration: 1.2) })")

        // 往下捲,再用手指慢慢往下拖、往上讀(與 #765 的驗收同一種拖法)。
        for _ in 0..<5 { list.swipeUp(velocity: .fast) }
        waitUntilSettled(list, mode: mode)
        let frame = list.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = frame.minX + frame.width * 0.5
        for _ in 0..<15 {
            let start = origin.withOffset(CGVector(dx: x, dy: frame.minY + frame.height * 0.35))
            let end = origin.withOffset(CGVector(dx: x, dy: frame.minY + frame.height * 0.65))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        waitUntilSettled(list, mode: mode)
        for key in ["jumps", "swaps", "swapDriftMax", "swapHeightChanges", "swapMsMax"] {
            findings.append("\(key)=\(Self.report(key, of: list) ?? "?")")
        }

        for _ in 0..<4 {
            list.swipeUp(velocity: .fast)
            list.swipeUp(velocity: .fast)
            list.swipeDown(velocity: .fast)
        }
        waitUntilSettled(list, mode: mode)
        for key in ["frames", "p50", "p99", "hitches", "hitchMsPerS"] {
            findings.append("\(key)=\(Self.report(key, of: list) ?? "?")")
        }

        // 快滑後立刻長按:按下那一刻列表還在減速(swap 模式下還是 UILabel)。
        let stopsBefore = Int(Self.report("touchStops", of: list) ?? "") ?? 0
        let kindAfterFling = longPressKind(app, list: list) {
            list.swipeUp(velocity: .fast)
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(forDuration: 1.2)
        }
        let stopsAfter = Int(Self.report("touchStops", of: list) ?? "") ?? 0
        findings.append("longPressAfterFling=\(kindAfterFling),stoppedFling=\(stopsAfter > stopsBefore ? 1 : 0)")
        waitUntilSettled(list, mode: mode)
        findings.append("voOrderAfterScroll=\(voiceOverOrder(app))")

        let line = "[proto766] " + findings.joined(separator: " ")
        print(line)
        let attachment = XCTAttachment(string: line)
        attachment.name = "proto766-\(mode)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// XCTest 的捲動 hitch 指標(xcresult 裡的 Hitch Time Ratio);與 app 內的 p99 互相對照。
    @MainActor
    private func measureScrolling(mode: String) {
        let app = launch(mode: mode)
        let list = app.element("proto766.list")
        XCTAssertTrue(list.waitUntilExists(timeout: 20), "原型畫面沒有出現(環境變數沒生效?)")
        let options = XCTMeasureOptions()
        options.invocationOptions = [.manuallyStop]
        options.iterationCount = 5
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric], options: options) {
            list.swipeUp(velocity: .fast)
            stopMeasuring()
            list.swipeDown(velocity: .fast)
        }
    }

    // MARK: - 輔助

    @MainActor
    private func launch(mode: String) -> XCUIApplication {
        let app = XCUIApplication.uiTesting()
        app.launchEnvironment[Self.environmentKey] = mode
        app.launchWithWatchdog()
        return app
    }

    /// 停下來(swap 模式換回 UITextView)後,量測值連續三次不變。
    @MainActor
    private func waitUntilSettled(_ list: XCUIElement, mode: String) {
        var last = list.value as? String
        var stableReads = 0
        _ = UITestWait.until(timeout: 10) {
            let now = list.value as? String
            stableReads = now == last ? stableReads + 1 : 0
            last = now
            let presentationReady = mode == "label" || Self.report("presentation", of: list) == "textView"
            return presentationReady && stableReads >= 3
        }
    }

    /// 長按後出現的是文字選取選單(Copy)、列的長按選單(Row Menu),還是都沒有;接著關掉選單。
    @MainActor
    private func longPressKind(_ app: XCUIApplication, list: XCUIElement, press: () -> Void) -> String {
        press()
        var kind = "none"
        _ = UITestWait.until(timeout: 3) {
            if app.menuItems["Copy"].exists || app.buttons["Copy"].exists {
                kind = "text"
            } else if app.buttons["Row Menu"].exists || app.menuItems["Row Menu"].exists {
                kind = "row"
            }
            return kind != "none"
        }
        let recorded = Self.report("lastMenu", of: list) ?? "?"
        if kind != "none" { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).tap() }
        return "\(kind)(app:\(recorded))"
    }

    /// 點畫面上第一個連結;UILabel 沒有連結元素,記成 unsupported。
    @MainActor
    private func tapFirstLink(_ app: XCUIApplication, list: XCUIElement) -> String {
        let link = app.links.firstMatch
        guard link.waitUntilExists(timeout: 3) else { return "unsupported(no-link-element)" }
        link.tap()
        _ = UITestWait.until(timeout: 3) { Self.report("lastLink", of: list) != "none" }
        return Self.report("lastLink", of: list) ?? "?"
    }

    /// 文字元素的 accessibility 順序與列號一致、每個元素念得出自己那列的文字;附上元素種類。
    @MainActor
    private func voiceOverOrder(_ app: XCUIApplication) -> String {
        let elements = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", Self.rowPrefix)).allElementsBoundByIndex
        let rows = elements.compactMap { Int($0.identifier.dropFirst(Self.rowPrefix.count)) }
        let isOrdered = !rows.isEmpty && rows == rows.sorted() && Set(rows).count == rows.count
        let readsOwnText = zip(elements, rows).allSatisfy { element, row in
            let spoken = (element.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? element.label
            return spoken.contains(String(row))
        }
        let types = Set(elements.map { element -> String in
            switch element.elementType {
            case .textView: "textView"
            case .staticText: "staticText"
            default: "type\(element.elementType.rawValue)"
            }
        })
        return "\(isOrdered ? "ok" : "bad"),rows:\(rows.count),text:\(readsOwnText ? "ok" : "bad"),types:\(types.sorted().joined(separator: "+"))"
    }

    /// 量測值在 `proto766.list` 的 value(`key=value` 以空白分隔)。
    @MainActor
    private static func report(_ key: String, of list: XCUIElement) -> String? {
        guard let value = list.value as? String else { return nil }
        for field in value.split(separator: " ") {
            let parts = field.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == key { return String(parts[1]) }
        }
        return nil
    }
}
