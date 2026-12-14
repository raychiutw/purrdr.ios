import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

@Suite("中繼用量:主機頁摘要")
struct RelayUsageSummaryTests {
    static let now = Date(timeIntervalSince1970: 1_797_100_000)

    static func day(offset: Int, received: Int, sent: Int) -> RelayUsageDay {
        let date = RelayUsage.utcDateString(for: now.addingTimeInterval(Double(-offset) * 86_400))
        return RelayUsageDay(hostID: "h", date: date, messagesReceived: received, messagesSent: sent)
    }

    @Test("沒有任何記錄:空,今天與近 7 天都是 nil 不是 0")
    func emptyIsNotZero() {
        let summary = RelayUsageSummary(days: [], now: Self.now)
        #expect(summary.isEmpty)
        #expect(summary.todayEstimate == nil)
        #expect(summary.recentEstimate == nil)
        #expect(summary.history.count == RelayUsageLog.retentionDays)
    }

    @Test("今天與近 7 天:只加總有讀到的日子,第 8 天不算")
    func recentWindow() {
        let summary = RelayUsageSummary(
            days: [Self.day(offset: 0, received: 10, sent: 20), Self.day(offset: 3, received: 1, sent: 2), Self.day(offset: 7, received: 100, sent: 100)],
            now: Self.now)
        #expect(summary.todayEstimate == 30)
        #expect(summary.recentEstimate == 33)
        #expect(summary.recentDaysWithData.count == 2)
    }

    @Test("今天沒讀到但前幾天有:今天是 nil,近 7 天仍有數字")
    func todayMissing() {
        let summary = RelayUsageSummary(days: [Self.day(offset: 2, received: 5, sent: 5)], now: Self.now)
        #expect(summary.todayEstimate == nil)
        #expect(summary.recentEstimate == 10)
        #expect(!summary.isEmpty)
    }
}
