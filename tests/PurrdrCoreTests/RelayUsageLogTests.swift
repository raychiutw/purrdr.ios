import Foundation
import Testing

@testable import PurrdrCore

@Suite("中繼用量:每日統計")
struct RelayUsageLogTests {
    final class Clock: @unchecked Sendable {
        var date: Date
        init(_ date: Date) { self.date = date }
    }

    static let day = Date(timeIntervalSince1970: 1_797_100_000)  // 2026-12-12T18:26:40Z

    static func makeLog(store: InMemoryRelayUsageStore = InMemoryRelayUsageStore(), clock: Clock = Clock(day)) -> RelayUsageLog {
        RelayUsageLog(store: store, now: { clock.date }, scheduler: { work in work() })
    }

    static func usage(_ date: String, _ received: Int, _ sent: Int) -> RelayUsage {
        RelayUsage(date: date, messagesReceived: received, messagesSent: sent)
    }

    @Test("同一天重複讀取:各方向取較大值(主機重啟歸零時保留已記到的)")
    func sameDayKeepsMaximum() {
        let log = Self.makeLog()
        log.record(hostID: "h", usage: Self.usage("2026-12-12", 100, 50))
        log.record(hostID: "h", usage: Self.usage("2026-12-12", 10, 80))

        let days = log.days(for: "h")
        #expect(days.count == 1)
        #expect(days.first?.messagesReceived == 100)
        #expect(days.first?.messagesSent == 80)
    }

    @Test("日期變了是新的一筆,依日期新到舊排列")
    func newDateIsNewEntry() {
        let log = Self.makeLog()
        log.record(hostID: "h", usage: Self.usage("2026-12-11", 5, 6))
        log.record(hostID: "h", usage: Self.usage("2026-12-12", 7, 8))

        #expect(log.days(for: "h").map(\.date) == ["2026-12-12", "2026-12-11"])
    }

    @Test("每台主機各自記錄,互不影響")
    func hostsAreIndependent() {
        let log = Self.makeLog()
        log.record(hostID: "a", usage: Self.usage("2026-12-12", 1, 2))
        log.record(hostID: "b", usage: Self.usage("2026-12-12", 3, 4))

        #expect(log.days(for: "a").first?.messagesSent == 2)
        #expect(log.days(for: "b").first?.messagesSent == 4)
        #expect(log.days(for: "c").isEmpty)
    }

    @Test("只保留近 30 天(含今天,UTC):更早的丟掉")
    func retainsThirtyDays() {
        let log = Self.makeLog()
        log.record(hostID: "h", usage: Self.usage("2026-11-12", 1, 1))
        log.record(hostID: "h", usage: Self.usage("2026-11-13", 2, 2))
        log.record(hostID: "h", usage: Self.usage("2026-12-12", 3, 3))

        #expect(log.days(for: "h").map(\.date) == ["2026-12-12", "2026-11-13"])
    }

    @Test("時間往前走:已記的舊資料在讀取時依新的今天修剪")
    func pruningFollowsClock() {
        let clock = Clock(Self.day)
        let log = Self.makeLog(clock: clock)
        log.record(hostID: "h", usage: Self.usage("2026-11-13", 2, 2))

        clock.date = Self.day.addingTimeInterval(86_400)

        #expect(log.days(for: "h").isEmpty)
    }

    @Test("UTC 邊界:23:59:59Z 與 00:00:00Z 分屬不同日")
    func utcBoundary() {
        let before = Date(timeIntervalSince1970: 1_797_033_599)
        let after = Date(timeIntervalSince1970: 1_797_033_600)
        #expect(RelayUsage.utcDateString(for: before) == "2026-12-11")
        #expect(RelayUsage.utcDateString(for: after) == "2026-12-12")
        #expect(RelayUsageLog.recentDates(now: after, count: 2) == ["2026-12-12", "2026-12-11"])
    }

    @Test("寫進存放處,重建後讀回來")
    func persistsAcrossInstances() {
        let store = InMemoryRelayUsageStore()
        Self.makeLog(store: store).record(hostID: "h", usage: Self.usage("2026-12-12", 9, 8))

        let reopened = Self.makeLog(store: store)

        #expect(reopened.days(for: "h").first?.messagesReceived == 9)
    }

    @Test("清除一台主機:只清它的")
    func removeHostOnlyRemovesThatHost() {
        let store = InMemoryRelayUsageStore()
        let log = Self.makeLog(store: store)
        log.record(hostID: "a", usage: Self.usage("2026-12-12", 1, 1))
        log.record(hostID: "b", usage: Self.usage("2026-12-12", 2, 2))

        log.removeHost("a")

        #expect(log.days(for: "a").isEmpty)
        #expect(log.days(for: "b").count == 1)
        #expect(store.load().map(\.hostID) == ["b"])
    }

    @Test("清除全部")
    func removeAll() {
        let store = InMemoryRelayUsageStore()
        let log = Self.makeLog(store: store)
        log.record(hostID: "a", usage: Self.usage("2026-12-12", 1, 1))

        log.removeAll()

        #expect(log.days(for: "a").isEmpty)
        #expect(store.load().isEmpty)
    }

    @Test("檔案存放處:寫入後讀回,壞檔當作沒有資料")
    func fileStoreRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "relay-usage-\(UUID().uuidString)/log.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileRelayUsageStore(url: url)
        let day = RelayUsageDay(hostID: "h", date: "2026-12-12", messagesReceived: 1, messagesSent: 2)

        store.save([day])
        #expect(store.load() == [day])

        try Data("not json".utf8).write(to: url)
        #expect(store.load().isEmpty)
    }
}
