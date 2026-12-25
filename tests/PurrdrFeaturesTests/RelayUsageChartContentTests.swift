import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 主機中繼用量頁的長條圖內容:期間、每天平均、選到的那天,以及「沒有資料」不當成 0。
@Suite("中繼用量:長條圖內容")
struct RelayUsageChartContentTests {
    typealias Counts = RelayUsageChartContent.Counts

    /// 近 30 天、今天(12-30)在前;`usage` 是「幾天前 → (收到, 送出)」。
    static func history(_ usage: [Int: (Int, Int)]) -> [RelayUsageModel.DayUsage] {
        (0..<30).map { offset in
            let date = String(format: "2026-12-%02d", 30 - offset)
            return RelayUsageModel.DayUsage(
                date: date,
                usage: usage[offset].map { RelayUsageDay(hostID: "h", date: date, messagesReceived: $0.0, messagesSent: $0.1) })
        }
    }

    @Test("期間:只留最近幾天,舊到新、今天在最後", arguments: [
        (RelayUsageChartContent.Period.week, 7, "2026-12-24"), (.month, 30, "2026-12-01"),
    ])
    func period(period: RelayUsageChartContent.Period, count: Int, first: String) {
        let content = RelayUsageChartContent(history: Self.history([:]), period: period)
        #expect(content.days.count == count)
        #expect(content.days.first?.date == first)
        #expect(content.days.last?.date == "2026-12-30")
    }

    @Test("沒讀到的日子是沒有資料;讀到 0 是 0")
    func missingIsNotZero() {
        let content = RelayUsageChartContent(history: Self.history([0: (0, 0)]), period: .week)
        #expect(content.days.last?.counts == Counts(received: 0, sent: 0))
        #expect(content.days.dropLast().allSatisfy { $0.counts == nil })
    }

    @Test("每天平均:只算期間內有讀到的日子,總數等於兩個方向的數字相加")
    func dailyAverage() {
        // 第 8 天的 1000 不在 7 天內;平均收到 10.5 → 11、送出 20.5 → 21。
        let history = Self.history([0: (10, 20), 2: (11, 21), 7: (1000, 1000)])
        let week = RelayUsageChartContent(history: history, period: .week).dailyAverage
        #expect(week == Counts(received: 11, sent: 21))
        #expect(week?.total == 32)
        #expect(RelayUsageChartContent(history: history, period: .month).dailyAverage == Counts(received: 340, sent: 347))
        #expect(RelayUsageChartContent(history: Self.history([:]), period: .month).dailyAverage == nil)
    }

    @Test("標題數字:選到某天是那天的,沒有資料就是沒有,不退回平均")
    func headlineFollowsSelection() {
        let history = Self.history([0: (10, 20), 1: (30, 40)])
        #expect(RelayUsageChartContent(history: history, period: .week).headline == Counts(received: 20, sent: 30))
        #expect(RelayUsageChartContent(history: history, period: .week, selectedDate: "2026-12-29").headline == Counts(received: 30, sent: 40))
        let missing = RelayUsageChartContent(history: history, period: .week, selectedDate: "2026-12-28")
        #expect(missing.selected?.date == "2026-12-28")
        #expect(missing.headline == nil)
    }

    @Test("選到的那天不在期間內就視為沒有選")
    func selectionOutsidePeriod() {
        let content = RelayUsageChartContent(history: Self.history([0: (1, 1)]), period: .week, selectedDate: "2026-12-01")
        #expect(content.selected == nil)
        #expect(content.headline == Counts(received: 1, sent: 1))
    }

    @Test("點一天選它,再點同一天取消")
    func tapping() {
        let content = RelayUsageChartContent(history: Self.history([:]), period: .week, selectedDate: "2026-12-29")
        #expect(content.selection(tapping: "2026-12-28") == "2026-12-28")
        #expect(content.selection(tapping: "2026-12-29") == nil)
        #expect(content.selection(tapping: nil) == nil)
    }

    @Test("日期字串在任何時區都是同一個日曆日", arguments: ["America/Los_Angeles", "Asia/Taipei", "Pacific/Kiritimati"])
    func displayDateKeepsDay(zone: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let date = try #require(RelayUsageChartContent.displayDate("2026-12-25", calendar: calendar))
        #expect(calendar.dateComponents([.year, .month, .day, .hour], from: date) == DateComponents(year: 2026, month: 12, day: 25, hour: 0))
        #expect(RelayUsageChartContent.displayDate("壞掉的日期", calendar: calendar) == nil)
    }
}
