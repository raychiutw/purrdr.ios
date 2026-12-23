import Foundation
import PurrdrTestSupport
import Testing

/// 測試的牆鐘期限只有一處實作(`PurrdrTestSupport/AsyncWait.swift` 的 `pollUntil`／`pollWhile`,會補回行程被卡住的時間)。
/// CI runner 曾整個停住近 150 秒,swift-testing 的 `.timeLimit`(以及各測試自寫的 `ContinuousClock.now + 期限` 迴圈)
/// 把「機器卡住」誤判成測試失敗。卡住不結束的測試由 CI job 的 `timeout-minutes` 擋。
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
