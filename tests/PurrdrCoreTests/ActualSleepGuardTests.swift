import Foundation
import PurrdrTestSupport
import Testing

/// 測試裡實際等待的守門(#703):`Task.sleep` 的數量只能減少、不能增加。
/// 新測試要等時間,改用注入的 `RecordingSleeper`／`HeldSleeper`,或等明確的訊號(`waitUntil`、請求數、`unmetExpectations`)。
/// 時間與並行的完整規則見 `NoWallClockTimeLimitGuardTests` 檔頭。
/// 每批移除後把 `ceiling` 調低(只准調低);移除紀錄在 #703 的 PR。
@Suite("測試實際等待守門")
struct ActualSleepGuardTests {
    /// 目前 tests/ 底下(不含本檔)`Task.sleep` 的出現次數上限。#1676:iOS 測試的固定等待全部改等可觀察的狀態(119 → 82);#1625:自寫期限的輪詢迴圈(滿載時自己的 2～5 秒期限先到)改 `pollUntil`／`pollWhile`(128 → 119)。牆鐘期限統一成 pollUntil(147 → 128);依真實秒數或機器效能的測試整批刪除(HostScriptTimeLimit 真實 2 秒時限、中繼 300 ms 真實逾時、卡頓記錄器真卡 90 ms 與開銷比例、追加耗時比例、量測用基準,155 → 147);CI 負載下不穩的真實時間測試整條移除(第二批:Demo 兩條 3 秒逾時測試,157 → 155);第一批:移除「不再讀時關閉訂閱」測試的一處固定等待(158 → 157);0.58.0 整合:中繼測試新增的 7 處固定等待改 `suspendUntilCancelled()`／`pollWhile`(165 → 158);#1076:否定斷言的固定等待改哨兵事件、自寫的 `waitWhile` 改 `pollWhile`(163 → 160);第四批:永不返回的替身統一成 `suspendUntilCancelled()`(PurrdrTestSupport,不靠時間)、2 處輪詢迴圈改 `pollWhile`(173 → 163);第三批:輪詢迴圈統一成 `pollWhile`(PurrdrTestSupport,輪詢只剩一處)、3 處多餘的固定等待改 `Task.yield()`(215 → 173);第一批:移除 DemoHostTests 一處 500 ms 的多餘等待(後面的 `eventually` 本來就會輪詢)。
    static let ceiling = 82

    private static var testsRoot: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test("tests/ 底下 Task.sleep 的數量不超過上限")
    func sleepCountDoesNotGrow() throws {
        let token = "Task" + "." + "sleep"
        var count = 0
        for source in try SourceTree.swiftSources(under: Self.testsRoot)
        where source.url.lastPathComponent != "ActualSleepGuardTests.swift" {
            count += source.text.components(separatedBy: token).count - 1
        }
        #expect(count <= Self.ceiling, "Task.sleep 變多了(\(count) > \(Self.ceiling)):改用注入時鐘或明確訊號;減少時請同時調低 ceiling")
        #expect(count >= Self.ceiling - 5, "已移除多於 5 處,請把 ceiling 調低到 \(count)")
    }
}
