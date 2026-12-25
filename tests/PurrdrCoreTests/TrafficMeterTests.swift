import Foundation
import PurrdrCore
import Synchronization
import Testing

/// 數據用量的流量計量(#353):依主機 × 網路類型 × 方向累計，按日(本地時區)存 30 天。
@Suite("流量計量")
struct TrafficMeterTests {
    /// 手動撥的時鐘，時區固定 UTC+8(台灣)，跨日以本地午夜為界。
    final class Clock: @unchecked Sendable {
        var now: Date
        let calendar: Calendar
        init(_ iso: String) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
            self.calendar = calendar
            now = ISO8601DateFormatter().date(from: iso)!
        }
        func advance(days: Int) { now = now.addingTimeInterval(Double(days) * 86400) }
    }

    private func meter(_ clock: Clock, store: any TrafficStore = InMemoryTrafficStore(), network: TrafficNetwork = .wifi) -> TrafficMeter {
        TrafficMeter(store: store, now: { clock.now }, calendar: clock.calendar, network: network)
    }

    @Test("依主機、網路類型與方向累計，今天與這次開啟都看得到")
    func accumulatesByHostNetworkAndDirection() {
        let clock = Clock("2026-11-21T10:00:00+08:00")
        let meter = meter(clock)
        meter.record(hostID: "a", direction: .sent, bytes: 100)
        meter.record(hostID: "a", direction: .received, bytes: 4000)
        meter.setNetwork(.cellular)
        meter.record(hostID: "a", direction: .received, bytes: 500)
        meter.record(hostID: "b", direction: .sent, bytes: 7)

        let today = meter.today()
        #expect(today["a"]?[.wifi] == TrafficBytes(sent: 100, received: 4000))
        #expect(today["a"]?[.cellular] == TrafficBytes(sent: 0, received: 500))
        #expect(today["b"]?[.cellular] == TrafficBytes(sent: 7, received: 0))
        #expect(meter.sinceLaunch() == today)
    }

    @Test("零或負的位元組不記")
    func ignoresNonPositive() {
        let meter = meter(Clock("2026-11-21T10:00:00+08:00"))
        meter.record(hostID: "a", direction: .sent, bytes: 0)
        meter.record(hostID: "a", direction: .sent, bytes: -5)
        #expect(meter.days().isEmpty)
    }

    @Test("跨過本地午夜就記到新的一天，舊的一天保留")
    func rollsOverAtLocalMidnight() throws {
        let clock = Clock("2026-11-21T23:59:00+08:00")
        let meter = meter(clock)
        meter.record(hostID: "a", direction: .received, bytes: 10)
        clock.now = clock.now.addingTimeInterval(120)  // 隔天 00:01
        meter.record(hostID: "a", direction: .received, bytes: 20)

        let days = meter.days()
        #expect(days.map(\.day) == ["2026-11-21", "2026-11-22"])
        #expect(try days.element(at: 0).hosts["a"]?[.wifi]?.received == 10)
        #expect(try days.element(at: 1).hosts["a"]?[.wifi]?.received == 20)
        #expect(meter.today()["a"]?[.wifi]?.received == 20)
        #expect(meter.sinceLaunch()["a"]?[.wifi]?.received == 30)
    }

    @Test("只保留最近 30 天(含今天);更早的丟掉")
    func keepsThirtyDays() {
        let clock = Clock("2026-11-01T12:00:00+08:00")
        let meter = meter(clock)
        meter.record(hostID: "a", direction: .sent, bytes: 1)
        clock.advance(days: 29)  // 第 30 天:第一天還在
        meter.record(hostID: "a", direction: .sent, bytes: 1)
        #expect(meter.days().count == 2)
        clock.advance(days: 1)  // 第 31 天:第一天掉出
        meter.record(hostID: "a", direction: .sent, bytes: 1)
        #expect(meter.days().map(\.day) == ["2026-11-30", "2026-12-01"])
    }

    @Test("只讀不寫也會丟掉過期的天")
    func readingPrunes() {
        let clock = Clock("2026-11-01T12:00:00+08:00")
        let meter = meter(clock)
        meter.record(hostID: "a", direction: .sent, bytes: 1)
        clock.advance(days: 40)
        #expect(meter.days().isEmpty)
    }

    @Test("存到本機，重開後讀回;「這次開啟」不跟著回來")
    func persistsButLaunchIsMemoryOnly() {
        let clock = Clock("2026-11-21T10:00:00+08:00")
        let store = InMemoryTrafficStore()
        let first = meter(clock, store: store)
        first.record(hostID: "a", direction: .received, bytes: 123)
        first.flush()

        let second = meter(clock, store: store)
        #expect(second.today()["a"]?[.wifi]?.received == 123)
        #expect(second.sinceLaunch().isEmpty)
    }

    @Test("連續寫入合併成一次排程，節流間隔內的排程帶延遲;flush 一定寫")
    func throttlesSaving() {
        let clock = Clock("2026-11-21T10:00:00+08:00")
        let store = InMemoryTrafficStore()
        let jobs = Mutex<[(delay: TimeInterval, work: @Sendable () -> Void)]>([])
        let meter = TrafficMeter(
            store: store, now: { clock.now }, calendar: clock.calendar, network: .wifi,
            scheduler: { delay, work in jobs.withLock { $0.append((delay, work)) } })
        func runJobs() { jobs.withLock { let all = $0; $0 = []; return all }.forEach { $0.work() } }

        meter.record(hostID: "a", direction: .sent, bytes: 1)
        meter.record(hostID: "a", direction: .sent, bytes: 1)
        _ = meter.sinceLaunch()  // 彙總在背景;讀取會先同步彙總
        #expect(jobs.withLock { $0.map(\.delay) } == [0])
        runJobs()
        #expect(store.saveCount == 1)

        clock.now = clock.now.addingTimeInterval(2)
        meter.record(hostID: "a", direction: .sent, bytes: 1)  // 距上次存 2 秒:排在剩下的 3 秒後
        _ = meter.sinceLaunch()
        #expect(jobs.withLock { $0.map(\.delay) } == [3])
        clock.now = clock.now.addingTimeInterval(3)
        runJobs()
        #expect(store.saveCount == 2)

        meter.record(hostID: "a", direction: .sent, bytes: 1)
        meter.flush()
        #expect(store.saveCount == 3)
        #expect(store.load().first?.hosts["a"]?[.wifi]?.sent == 4)
        runJobs()  // flush 已寫完，排程的那次沒有新內容就不再寫
        #expect(store.saveCount == 3)
    }

    @Test("進背景存檔丟給背景佇列:呼叫端不同步寫檔，完成後才寫、之後 flush 沒有新內容不重寫(#498)")
    func flushInBackgroundDoesNotWriteOnCaller() {
        let clock = Clock("2026-11-21T10:00:00+08:00")
        let store = InMemoryTrafficStore()
        let jobs = Mutex<[(delay: TimeInterval, work: @Sendable () -> Void)]>([])
        let meter = TrafficMeter(
            store: store, now: { clock.now }, calendar: clock.calendar, network: .wifi,
            scheduler: { delay, work in jobs.withLock { $0.append((delay, work)) } })
        meter.record(hostID: "a", direction: .sent, bytes: 7)
        _ = meter.sinceLaunch()  // 彙總在背景;讀取會先同步彙總

        meter.flushInBackground()
        #expect(store.saveCount == 0)
        let flushJobs = jobs.withLock { $0.filter { $0.delay == 0 } }
        flushJobs.forEach { $0.work() }
        #expect(store.load().first?.hosts["a"]?[.wifi]?.sent == 7)
        let written = store.saveCount
        meter.flush()
        #expect(store.saveCount == written)
    }

    @Test("重設清掉所有歷史與這次開啟，之後重新累計")
    func resetClearsEverything() {
        let clock = Clock("2026-11-21T10:00:00+08:00")
        let store = InMemoryTrafficStore()
        let meter = meter(clock, store: store)
        meter.record(hostID: "a", direction: .sent, bytes: 9)
        clock.advance(days: 1)
        meter.record(hostID: "a", direction: .sent, bytes: 9)

        meter.reset()
        #expect(meter.days().isEmpty)
        #expect(meter.sinceLaunch().isEmpty)
        #expect(store.load().isEmpty)
        meter.record(hostID: "a", direction: .sent, bytes: 3)
        #expect(meter.today()["a"]?[.wifi]?.sent == 3)
    }

    @Test("檔案存放:寫入再讀回相同;壞檔當作沒有資料")
    func fileStore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("traffic-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = FileTrafficStore(url: url)
        #expect(store.load().isEmpty)
        let day = TrafficDay(day: "2026-11-21", hosts: ["a": [.cellular: TrafficBytes(sent: 1, received: 2)]])
        store.save([day])
        #expect(FileTrafficStore(url: url).load() == [day])
        try Data("not json".utf8).write(to: url)
        #expect(store.load().isEmpty)
    }

    @Test("用量檔排除 iCloud 備份(每次原子寫入換新檔，每次都要標)")
    func fileStoreIsExcludedFromBackup() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("traffic-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = FileTrafficStore(url: url)

        store.save([TrafficDay(day: "2026-11-21")])
        store.save([TrafficDay(day: "2026-11-22")])

        #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test("TrafficSink 沒接計量時不記，接上後轉給計量")
    func sinkForwards() {
        let meter = meter(Clock("2026-11-21T10:00:00+08:00"))
        let sink = TrafficSink()
        sink.record(.sent, 5)
        #expect(meter.days().isEmpty)
        sink.attach(meter.recorder(for: "h"))
        sink.record(.sent, 5)
        #expect(meter.today()["h"]?[.wifi]?.sent == 5)
    }

    @Test("路徑走的介面換成網路類型:Wi-Fi 優先，其次行動網路，其餘是其他")
    func networkClassification() {
        #expect(TrafficNetwork(usesWiFi: true, usesCellular: true) == .wifi)
        #expect(TrafficNetwork(usesWiFi: false, usesCellular: true) == .cellular)
        #expect(TrafficNetwork(usesWiFi: false, usesCellular: false) == .other)
    }
}

/// #470:record 由 NIO 執行緒呼叫，不能在呼叫者的執行緒上做檔案 I/O(stack 溢位閃退)。
@Suite("流量計量不在呼叫者執行緒存檔")
struct TrafficMeterOffThreadSaveTests {
    final class ThreadRecordingStore: TrafficStore {
        let saved = DispatchSemaphore(value: 0)
        let threads = Mutex<[Thread]>([])
        func load() -> [TrafficDay] { [] }
        func save(_ days: [TrafficDay]) {
            threads.withLock { $0.append(Thread.current) }
            saved.signal()
        }
    }

    @Test("record 在呼叫者的執行緒上不存檔，存檔交給別的執行緒")
    func recordDoesNotSaveOnCallingThread() {
        let store = ThreadRecordingStore()
        let meter = TrafficMeter(store: store)
        let callers = Mutex<Thread?>(nil)
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            callers.withLock { $0 = Thread.current }
            meter.record(hostID: "a", direction: .sent, bytes: 10)
            done.signal()
        }
        thread.start()
        done.wait()
        #expect(store.saved.wait(timeout: .now() + 5) == .success)
        let caller = callers.withLock { $0 }
        #expect(store.threads.withLock { $0 }.allSatisfy { $0 !== caller })
    }

    @Test("record 只累加記憶體，排程的存檔執行前存放處沒被寫")
    func recordOnlyAccumulatesUntilScheduledWorkRuns() {
        let store = InMemoryTrafficStore()
        let jobs = Mutex<[@Sendable () -> Void]>([])
        let meter = TrafficMeter(store: store, scheduler: { _, work in jobs.withLock { $0.append(work) } })
        meter.record(hostID: "a", direction: .sent, bytes: 10)
        meter.record(hostID: "a", direction: .sent, bytes: 5)
        _ = meter.sinceLaunch()
        #expect(store.saveCount == 0)
        #expect(jobs.withLock { $0.count } == 1)  // 合併成一次排程
        jobs.withLock { $0 }.forEach { $0() }
        #expect(store.saveCount == 1)
        #expect(store.load().first?.hosts["a"]?[.other]?.sent == 15)
    }
}

/// #1620:彙總與排存檔的交錯。順序全部由測試指定:排程只收集、由測試放行;要停在彙總一半時用 `onAggregate` 卡住自己開的執行緒。
@Suite("流量計量:彙總與存檔的交錯")
struct TrafficMeterInterleavingTests {
    private enum Event: Equatable { case held, otherWaitsForDrain, otherFinished, backgroundFinished }
    private typealias Job = @Sendable () -> Void

    private final class Harness: Sendable {
        let store = InMemoryTrafficStore()
        let aggregations = Mutex<[Job]>([])
        let saves = Mutex<[Job]>([])
        private let holdsNext = Mutex(false)
        private let reportsDrainRequest = Mutex(false)
        private let release = DispatchSemaphore(value: 0)
        let events: AsyncStream<Event>
        private let continuation: AsyncStream<Event>.Continuation

        init() { (events, continuation) = AsyncStream.makeStream() }

        func meter() -> TrafficMeter {
            TrafficMeter(
                store: store, now: { Date(timeIntervalSince1970: 1_800_000_000) }, network: .wifi,
                scheduler: { [self] _, work in saves.withLock { $0.append(work) } },
                onAggregate: { [self] in
                    guard holdsNext.withLock({ let hold = $0; $0 = false; return hold }) else { return }
                    continuation.yield(.held)
                    release.wait()
                },
                onDrainRequest: { [self] in
                    if reportsDrainRequest.withLock({ $0 }) { continuation.yield(.otherWaitsForDrain) }
                },
                aggregateScheduler: { [self] work in aggregations.withLock { $0.append(work) } })
        }

        func runAggregations() { Self.take(aggregations).forEach { $0() } }
        func runSaves() { Self.take(saves).forEach { $0() } }

        private static func take(_ jobs: borrowing Mutex<[Job]>) -> [Job] {
            jobs.withLock { let all = $0; $0 = []; return all }
        }

        /// 背景彙總取走待處理記錄後停住,這時開始 `other`;等它走到要等彙總(或沒等就做完)才放行,兩邊都做完才返回。
        func interleave(_ other: @escaping @Sendable (_ finished: @escaping Job) -> Void) async {
            var iterator = events.makeAsyncIterator()
            holdsNext.withLock { $0 = true }
            let background = Self.take(aggregations)
            Thread { [self] in
                background.forEach { $0() }
                continuation.yield(.backgroundFinished)
            }.start()
            var seen: [Event] = []
            if let event = await iterator.next() { seen.append(event) }
            reportsDrainRequest.withLock { $0 = true }
            Thread { [self] in other { [self] in continuation.yield(.otherFinished) } }.start()
            if let event = await iterator.next() { seen.append(event) }
            reportsDrainRequest.withLock { $0 = false }
            release.signal()
            while !(seen.contains(.otherFinished) && seen.contains(.backgroundFinished)), let event = await iterator.next() {
                seen.append(event)
            }
        }
    }

    private func sent(_ days: [TrafficDay]) -> Int { days.reduce(0) { $0 + ($1.hosts["a"]?[.wifi]?.sent ?? 0) } }

    @Test("背景彙總做到一半時進背景:呼叫前記的用量在存檔完成時已寫入")
    func flushInBackgroundDuringAggregation() async {
        let harness = Harness()
        let meter = harness.meter()
        meter.record(hostID: "a", direction: .sent, bytes: 7)
        let writtenAtCompletion = Mutex(-1)
        await harness.interleave { finished in
            meter.flushInBackground {
                writtenAtCompletion.withLock { $0 = self.sent(harness.store.load()) }
                finished()
            }
            harness.runSaves()
        }
        #expect(writtenAtCompletion.withLock { $0 } == 7)
    }

    @Test("背景彙總做到一半時重設:重設前的用量不會在重設後冒出來")
    func resetDuringAggregation() async {
        let harness = Harness()
        let meter = harness.meter()
        meter.record(hostID: "a", direction: .sent, bytes: 7)
        await harness.interleave { finished in
            meter.reset()
            finished()
        }
        #expect(meter.sinceLaunch().isEmpty)
        #expect(meter.days().isEmpty)
        harness.runSaves()
        #expect(harness.store.load().isEmpty)
    }

    enum Write: CaseIterable { case flush, reset }

    @Test("flush 或重設彙總到的記錄照樣排了自動存檔,之後記的用量會自動寫入", arguments: Write.allCases)
    func autoSaveKeepsBeingScheduled(write: Write) {
        let harness = Harness()
        let meter = harness.meter()
        meter.record(hostID: "a", direction: .sent, bytes: 1)
        switch write {
        case .flush: meter.flush()
        case .reset: meter.reset()
        }
        let kept = write == .flush ? 1 : 0
        meter.record(hostID: "a", direction: .sent, bytes: 2)
        harness.runAggregations()
        harness.runSaves()
        #expect(sent(harness.store.load()) == kept + 2)
        meter.record(hostID: "a", direction: .sent, bytes: 4)
        harness.runAggregations()
        harness.runSaves()
        #expect(sent(harness.store.load()) == kept + 6)
    }
}
