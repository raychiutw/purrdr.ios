import Foundation
import PurrdrTestSupport
import Testing

/// 測試裡實際等待的守門(#703、#1682):不新增固定秒數等待,也不用空轉的 `Task.yield` 湊時間。
/// 新測試要等時間,改用注入的 `RecordingSleeper`／`SteppingSleeper`／手動閘門,或等明確的訊號(`waitUntil`、`mainActorSentinel`、哨兵事件、
/// `suspendUntilCancelled`)。時間與並行的完整規則見 `NoWallClockTimeLimitGuardTests` 檔頭。
/// 單元測試(Core、Features、TestSupport)逐檔登記留下的每一處與原因;移除了就同時刪掉登記。
/// UI 測試與 iOS 專用測試(#1683):固定等待只在沒有任何可觀察的完成訊號時留下,每一處要在前面的註解寫 `// fixedWait: 原因`,
/// 總數只准調低。固定等待除了睡覺,還包括 `RunLoop.run`、`XCTWaiter`、`waitForExistence`,以及拿等待逾時當「不會出現」的證明
/// (否定斷言、`if`／`while` 條件、`!` 開頭的等待)。歷史:#703 由 215 降到 119;#1682 單元測試剩下面這些。
@Suite("測試實際等待守門")
struct ActualSleepGuardTests {
    /// 路徑(相對於 tests/)→(出現次數, 留下的原因)。
    static let allowed: [String: (count: Int, reason: String)] = [
        "PurrdrCoreTests/HTTPSAgentListLiveTests.swift": (1, "model 的多個週期迴圈壓短成 10 ms;立刻返回的替身會讓它們空轉"),
        "PurrdrCoreTests/HTTPSHostConnectionRaceTests.swift": (2, "模擬慢的送出、斷言後來的訊息沒有插隊;正確實作的結果與長短無關"),
        "PurrdrCoreTests/RealHerdrTabRefreshTests.swift": (3, "只在指定真 herdr 時跑;外部行程的變化沒有可等的訊號"),
        "PurrdrCoreTests/TrafficGuardTests.swift": (1, "真 socket 的靜止判定,沒有單一的完成訊號"),
        "PurrdrFeaturesTests/ConversationHostUpdatesTests.swift": (1, "假的輪詢間隔;立刻返回會空轉占住 main actor"),
        "PurrdrFeaturesTests/LiveActivityTrackerTests.swift": (1, "斷言沒有一直重算,需要一段觀察時間"),
        "PurrdrTestSupport/AsyncWait.swift": (1, "共用輪詢的唯一一處"),
    ]

    /// PurrdrUITests 與 PurrdrIOSTests 留下的固定等待總數:檔案卡片讀根目錄、「需要你」橫幅不自動消失、
    /// 輪詢間隔(唯一一處)、捲到底的判定、iOS 刻意卡住主執行緒、iOS 畫面更新的上限。
    static let uiAndIOSCeiling = 6

    private static let unitFolders = ["PurrdrCoreTests/", "PurrdrFeaturesTests/", "PurrdrTestSupport/"]
    private static let selfName = "ActualSleepGuardTests.swift"

    private static var testsRoot: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func sources() throws -> [(path: String, text: String)] {
        let root = testsRoot.path + "/"
        return try SourceTree.swiftSources(under: testsRoot)
            .filter { $0.url.lastPathComponent != selfName }
            .map { (String($0.url.path.dropFirst(root.count)), $0.text) }
    }

    private static func isUnit(_ path: String) -> Bool { unitFolders.contains { path.hasPrefix($0) } }

    /// 固定秒數等待的寫法(只看程式碼,註解與字串已去掉)。注入的假時鐘 `clock.sleep(x)` 不帶 `for:`／`until:`,不算。
    private nonisolated(unsafe) static let sleepPattern =
        /Task\.sleep|Thread\.sleep|usleep\(|asyncAfter\(|[cC]lock(\(\))?\.sleep\((for|until):|Clock\.(continuous|suspending)\.sleep/

    /// 去掉 `//`、`/* */` 註解與字串內容(含多行與 `#` 原始字串;字串內插裡的程式碼一併略過)。
    static func codeOnly(_ text: String) -> String {
        let characters = Array(text.unicodeScalars)
        var result = String.UnicodeScalarView()
        var index = 0
        func starts(_ token: String, at position: Int) -> Bool {
            token.unicodeScalars.enumerated().allSatisfy { position + $0.offset < characters.count && characters[position + $0.offset] == $0.element }
        }
        while index < characters.count {
            if starts("//", at: index) {
                while index < characters.count, characters[index] != "\n" { index += 1 }
            } else if starts("/*", at: index) {
                var depth = 0
                repeat {
                    if starts("/*", at: index) { depth += 1; index += 2 }
                    else if starts("*/", at: index) { depth -= 1; index += 2 }
                    else { index += 1 }
                } while depth > 0 && index < characters.count
            } else if characters[index] == "#" || characters[index] == "\"" {
                var hashes = 0
                while index + hashes < characters.count, characters[index + hashes] == "#" { hashes += 1 }
                guard index + hashes < characters.count, characters[index + hashes] == "\"" else {
                    result.append(characters[index])
                    index += 1
                    continue
                }
                let quote = starts("\"\"\"", at: index + hashes) ? "\"\"\"" : "\""
                let closing = quote + String(repeating: "#", count: hashes)
                index += hashes + quote.count
                while index < characters.count, !starts(closing, at: index) {
                    index += hashes == 0 && characters[index] == "\\" ? 2 : 1
                }
                index += closing.count
            } else {
                result.append(characters[index])
                index += 1
            }
        }
        return String(result)
    }

    @Test("掃描規則:只算程式碼裡的固定等待")
    func rule() {
        let slept = "Task" + ".sleep(for: .seconds(1))"
        let counted = [slept, "Thread" + ".sleep(forTimeInterval: 1)", "usle" + "ep(10)", "queue.asyncAf" + "ter(deadline: x) {}",
                       "ContinuousClock().sle" + "ep(for: .seconds(1))", "clock.sle" + "ep(until: x)", "let a = \"x\"; " + slept]
        for text in counted { #expect(Self.count(in: text) == 1, "應算一次:\(text)") }
        let ignored = ["// " + slept, "/* " + slept + " */", "\"" + slept + "\"", "#\"a\"b " + slept + "\"#",
                       "\"\"\"\n" + slept + "\n\"\"\"", "sleep: clock.sleep)", "try? await clock.sleep(.seconds(3))"]
        for text in ignored { #expect(Self.count(in: text) == 0, "不該算:\(text)") }
    }

    private static func count(in text: String) -> Int {
        // 快篩:沒有 sleep 或 asyncAfter 的檔不做去註解。
        guard text.contains("sle" + "ep") || text.contains("asyncAf" + "ter") else { return 0 }
        return codeOnly(text).matches(of: sleepPattern).count
    }

    /// UI 與 iOS 專用測試多擋的寫法(只看去掉註解與字串的程式碼),回傳有固定等待的行號(0 起)。
    static func uiWaitLines(in text: String) -> [Int] {
        // 快篩:沒有任何相關字樣的檔不做去註解。
        let tokens: [String] = ["sleep", "asyncAfter", "RunLoop", "XCTWaiter", "waitForExistence", "waitUntilExists", "UITestWait.until"]
        guard tokens.contains(where: text.contains) else { return [] }
        let code = codeOnly(text)
        var hits = Set<String.Index>()
        for match in code.matches(of: sleepPattern) { hits.insert(match.range.lowerBound) }
        for match in code.matches(of: otherWaitPattern) { hits.insert(match.range.lowerBound) }
        // 否定斷言:整組括號(可能跨行)裡有等待。
        for match in code.matches(of: /XCTAssertFalse\(/) {
            if span(of: code, from: match.range.upperBound, until: ")").contains(waitPattern) { hits.insert(match.range.lowerBound) }
        }
        // `if`／`while` 的條件(到 `{` 為止,可能跨行):沒等到就走另一條路,等於拿逾時當「不會出現」。
        for match in code.matches(of: /\b(if|while)\b/) {
            if span(of: code, from: match.range.upperBound, until: "{").contains(waitPattern) { hits.insert(match.range.lowerBound) }
        }
        // 同一行被兩條規則抓到只算一處。
        return Set(hits.map { code[..<$0].count { $0 == "\n" } }).sorted()
    }

    private nonisolated(unsafe) static let waitPattern = /waitUntilExists\(|waitForExistence\(|UITestWait\.until\(/
    private nonisolated(unsafe) static let otherWaitPattern =
        /RunLoop\.\w+\.run\(|XCTWaiter|waitForExistence\(|![\w.\[\]()]*\.waitUntilExists\(|!UITestWait\.until\(/

    /// 從 `start` 到括號深度 0 的第一個 `end` 之間的程式碼。
    private static func span(of code: String, from start: String.Index, until end: Character) -> Substring {
        var depth = 0
        var index = start
        while index < code.endIndex {
            let character = code[index]
            if depth == 0, character == end { break }
            if character == "(" || character == "[" { depth += 1 }
            if character == ")" || character == "]" { depth -= 1 }
            index = code.index(after: index)
        }
        return code[start..<index]
    }

    @Test("掃描規則:UI 與 iOS 測試的固定等待(含逾時當作不會出現)")
    func uiRule() {
        let counted: [String] = [
            "RunLoop.current.run(until: x)", "XCTWaiter().wait(for: [x], timeout: 1)", "_ = a.waitForExistence(timeout: 1)",
            "XCTAssertFalse(a.waitUntilExists(timeout: 1))", "XCTAssertFalse(\n    a.waitUntilExists(timeout: 1),\n    \"說明\")",
            "if a.waitUntilExists(timeout: 1) { a.tap() }", "if flag,\n   a.waitUntilExists(timeout: 1) {",
            "guard !a.waitUntilExists(timeout: 1) else { return }", "XCTAssertFalse(UITestWait.until(timeout: 8) { gone })",
        ]
        for text in counted { #expect(Self.uiWaitLines(in: text).count == 1, "應算一次:\(text)") }
        let ignored: [String] = [
            "XCTAssertTrue(a.waitUntilExists(timeout: 1))", "guard a.waitUntilExists(timeout: 1) else { return false }",
            "_ = a.waitUntilExists(timeout: 1)", "if a.exists { a.tap() }", "// if a.waitUntilExists(timeout: 1) {",
        ]
        for text in ignored { #expect(Self.uiWaitLines(in: text).isEmpty, "不該算:\(text)") }
    }

    @Test("固定秒數等待只有登記過的那幾處;UI 與 iOS 測試每一處寫原因且不增加")
    func sleepCountDoesNotGrow() throws {
        var unit: [String: Int] = [:]
        var others = 0
        var unexplained: [String] = []
        for (path, text) in try Self.sources() {
            if Self.isUnit(path) {
                let count = Self.count(in: text)
                if count > 0 { unit[path] = count }
                continue
            }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for line in Self.uiWaitLines(in: text) {
                others += 1
                // 原因寫在上方連續的註解裡。
                let comments = lines[..<line].reversed().prefix { $0.drop(while: \.isWhitespace).hasPrefix("//") }
                if !comments.contains(where: { $0.contains("// fixedWait:") }) { unexplained.append("\(path):\(line + 1)") }
            }
        }
        let expected = Self.allowed.mapValues(\.count)
        #expect(unit == expected, "固定秒數等待與登記不同:改用注入時鐘或明確訊號;移除時同時更新 allowed")
        #expect(unexplained.isEmpty, "固定等待要改成等可觀察的狀態;做不到才在上方寫 // fixedWait: 原因。\(unexplained)")
        #expect(others == Self.uiAndIOSCeiling, "UI／iOS 測試的固定等待有 \(others) 處,上限 \(Self.uiAndIOSCeiling):不准增加;減少時調低")
    }

    @Test("單元測試不用 Task.yield 湊時間")
    func noIdleYields() throws {
        let token = "Task" + "." + "yield"
        var offenders: [String] = []
        for (path, text) in try Self.sources() where Self.isUnit(path) && text.contains(token) {
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where line.contains(token) && !line.drop(while: \.isWhitespace).hasPrefix("//") {
                offenders.append("\(path):\(index + 1)")
            }
        }
        #expect(offenders.isEmpty, "空轉的 yield 是等待:改明確完成訊號、mainActorSentinel 或 waitUntil。\(offenders)")
    }
}
