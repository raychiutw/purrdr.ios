import Foundation
import PurrdrTestSupport
import Testing

/// 測試裡實際等待的守門(#703、#1682):不新增固定秒數等待,也不用空轉的 `Task.yield` 湊時間。
/// 新測試要等時間,改用注入的 `RecordingSleeper`／`SteppingSleeper`／手動閘門,或等明確的訊號(`waitUntil`、`mainActorSentinel`、哨兵事件、
/// `suspendUntilCancelled`)。時間與並行的完整規則見 `NoWallClockTimeLimitGuardTests` 檔頭。
/// 單元測試(Core、Features、TestSupport)逐檔登記留下的每一處與原因;移除了就同時刪掉登記。
/// UI 測試與 iOS 專用測試只設總數上限(只准調低)。歷史:#703 由 215 降到 119;#1682 單元測試剩下面這些。
@Suite("測試實際等待守門")
struct ActualSleepGuardTests {
    /// 路徑(相對於 tests/)→(出現次數, 留下的原因)。
    static let allowed: [String: (count: Int, reason: String)] = [
        "PurrdrCoreTests/AsyncDefaultArgumentTests.swift": (3, "守門自己的範例字串與說明,不執行"),
        "PurrdrCoreTests/HTTPSAgentListLiveTests.swift": (1, "model 的多個週期迴圈壓短成 10 ms;立刻返回的替身會讓它們空轉"),
        "PurrdrCoreTests/HTTPSHostConnectionRaceTests.swift": (2, "模擬慢的送出、斷言後來的訊息沒有插隊;正確實作的結果與長短無關"),
        "PurrdrCoreTests/RealHerdrTabRefreshTests.swift": (3, "只在指定真 herdr 時跑;外部行程的變化沒有可等的訊號"),
        "PurrdrCoreTests/TrafficGuardTests.swift": (1, "真 socket 的靜止判定,沒有單一的完成訊號"),
        "PurrdrFeaturesTests/ConversationHostUpdatesTests.swift": (1, "假的輪詢間隔;立刻返回會空轉占住 main actor"),
        "PurrdrFeaturesTests/LiveActivityTrackerTests.swift": (1, "斷言沒有一直重算,需要一段觀察時間"),
        "PurrdrTestSupport/AsyncWait.swift": (2, "共用輪詢的唯一一處與它的說明"),
    ]

    /// PurrdrUITests 與 PurrdrIOSTests 的總數上限。
    static let uiAndIOSCeiling = 40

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

    @Test("固定秒數等待只有登記過的那幾處;UI 與 iOS 測試不增加")
    func sleepCountDoesNotGrow() throws {
        let tokens = ["Task" + "." + "sleep", "Thread" + "." + "sleep"]
        var unit: [String: Int] = [:]
        var others = 0
        for (path, text) in try Self.sources() {
            let count = tokens.reduce(0) { $0 + text.components(separatedBy: $1).count - 1 }
            guard count > 0 else { continue }
            if Self.isUnit(path) { unit[path] = count } else { others += count }
        }
        let expected = Self.allowed.mapValues(\.count)
        #expect(unit == expected, "固定秒數等待與登記不同:改用注入時鐘或明確訊號;移除時同時更新 allowed")
        #expect(others <= Self.uiAndIOSCeiling, "UI／iOS 測試的固定等待變多了(\(others) > \(Self.uiAndIOSCeiling))")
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
