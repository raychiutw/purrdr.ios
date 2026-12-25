import Foundation
import PurrdrTestSupport
import Testing

/// 測試的牆鐘期限只有一處實作(`PurrdrTestSupport/AsyncWait.swift` 的 `pollUntil`／`pollWhile`,會補回行程被卡住的時間)。
/// CI runner 曾整個停住近 150 秒,swift-testing 的 `.timeLimit`(以及各測試自寫的 `ContinuousClock.now + 期限` 迴圈)
/// 把「機器卡住」誤判成測試失敗。卡住不結束的測試由 CI job 的 `timeout-minutes` 擋。
///
/// ## 測試的時間與並行規則(唯一寫全的地方,`ActualSleepGuardTests` 與 README 引用這裡)
/// - **不斷言真實經過時間、不依賴機器效能**(「耗時小於 N 秒」「比較快」)。時間行為用注入的假時鐘
///   (`RecordingSleeper`、`SteppingSleeper`、`SimulatedClock`);也不寫短於 10 秒又連動被測行為的真實等待。CI 比本機慢數倍。
/// - **不測競態**:不用多個 Task 同時搶、不用 sleep／yield 湊交錯、不靠大量嘗試去撞。交錯順序由測試明確指定、
///   完全決定性的可以(假時鐘、`hold`／`releaseHeld`、`GatedChannel`、手動推進的 continuation);真競態由外部反覆執行、施加負載。
/// - **測試本身不做多輪**:不迴圈重複同一斷言、不內部重試。迴圈只用在表格式案例(優先 `arguments:`);
///   等明確條件的輪詢(`pollUntil`／`pollWhile`)不在此限。要多輪時由外部重複呼叫 `swift test --filter`。
/// - **固定秒數等待非必要不用,也不空轉 `Task.yield`**(#1682):斷言「沒發生」時依序用:等得到的 Task 結束 → 排在後面一定會被處理的
///   哨兵事件 → `mainActorSentinel`／注入時鐘。留下的固定等待逐檔登記在 `ActualSleepGuardTests.allowed`。
/// - **逾時、缺一筆只失敗那一條**(#1681):`pollWhile`／`waitUntil` 到期限丟 `PollTimeoutError`,不往下執行,各檔不要再自寫包裝;
///   `pollUntil`(回 `Bool`)只用在「等不到也是合法結果」。取陣列元素用 `try x.element(at:)`、改寫用 `x.update(at:)`,
///   不寫 `陣列[0]`(超出範圍整個測試行程當掉);`NumericSubscriptGuardTests` 守門。
@Suite("測試牆鐘期限守門")
struct NoWallClockTimeLimitGuardTests {
    private static var testsRoot: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// 只掃 `swift test` 的測試與支援程式(UI 測試有自己會補回卡住時間的 `UITestWait`)。
    private static func sources() throws -> [SourceTree.Source] {
        try SourceTree.swiftSources(under: testsRoot).filter { source in
            let path = source.url.path
            return !path.contains("/PurrdrUITests/") && !path.contains("/PurrdrIOSTests/")
                && source.url.lastPathComponent != "NoWallClockTimeLimitGuardTests.swift"
                && source.url.lastPathComponent != "AsyncWait.swift"
        }
    }

    @Test("沒有 .timeLimit 特性")
    func noTimeLimitTrait() throws {
        let token = "." + "timeLimit("
        let offenders = try Self.sources().filter { $0.contains(token) }.map(\.url.lastPathComponent)
        #expect(offenders.isEmpty, "\(offenders):不要用 .timeLimit(不補回卡住時間);等待用 pollUntil／pollWhile")
    }

    @Test("沒有自寫的牆鐘期限迴圈")
    func noHandRolledDeadline() throws {
        let tokens = ["ContinuousClock.now" + " + ", "Date().add" + "ingTimeInterval(1", "Date().add" + "ingTimeInterval(2"]
        let offenders = try Self.sources().filter { source in
            tokens.contains { source.contains($0) } && source.contains("deadline")
        }.map(\.url.lastPathComponent)
        #expect(offenders.isEmpty, "\(offenders):自寫的 deadline 迴圈不補回卡住時間,改用 pollUntil／pollWhile")
    }
}
