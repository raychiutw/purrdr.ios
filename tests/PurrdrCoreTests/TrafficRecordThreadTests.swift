import Foundation
import PurrdrCore
import Synchronization
import Testing

/// #470:`TrafficSink.record` 在 NIO 執行緒(iOS 非主執行緒 stack 只有 512 KB)上呼叫,
/// 日期計算、格式化與字典更新不可在呼叫端執行緒做,否則 stack 溢位閃退。
@Suite("流量計量不在呼叫端執行緒彙總")
struct TrafficRecordThreadTests {
    private final class Clock: @unchecked Sendable {
        let lock = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        func advanceDay() { lock.withLock { $0 += 86400 } }
        var now: Date { lock.withLock { $0 } }
    }

    /// 系統核發、不重複使用的執行緒編號。不用 `pthread_self()`:它是位址,執行緒結束後會被下一條執行緒沿用,
    /// 背景彙總剛好拿到同一個位址時會被誤認成呼叫端(偶發紅燈)。
    private static func currentThreadID() -> UInt64 {
        var id: UInt64 = 0
        pthread_threadid_np(nil, &id)
        return id
    }

    private func utcPlus8() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }

    @Test("在小 stack(64 KB)執行緒連續記錄、跨日:彙總都不在該執行緒,總量正確")
    func aggregationRunsOffTheCallingThread() async {
        let clock = Clock()
        let aggregators = Mutex<[UInt64]>([])
        let meter = TrafficMeter(
            store: InMemoryTrafficStore(), now: { clock.now }, calendar: utcPlus8(), network: .wifi,
            onAggregate: { aggregators.withLock { $0.append(Self.currentThreadID()) } })

        let sink = TrafficSink(meter.recorder(for: "h"))
        let callerThread = Mutex<UInt64?>(nil)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let thread = Thread {
                callerThread.withLock { $0 = Self.currentThreadID() }
                for day in 0..<5 {
                    // 次數本身是要守的規則(#470):呼叫鏈曾隨 record 次數增長,要夠多次小 stack 才會爆。
                    for _ in 0..<1000 {
                        sink.record(.received, 10)
                        sink.record(.sent, 1)
                    }
                    if day < 4 { clock.advanceDay() }
                }
                done.resume()
            }
            thread.stackSize = 64 * 1024
            thread.start()
        }

        let caller = callerThread.withLock { $0 }
        #expect(caller != nil)
        #expect(!aggregators.withLock { $0 }.contains(caller ?? 0), "彙總不可在 record 的呼叫端執行緒執行")
        let days = meter.days()
        #expect(days.count == 5)
        #expect(days.allSatisfy { $0.hosts["h"]?[.wifi] == TrafficBytes(sent: 1000, received: 10000) })
        #expect(meter.sinceLaunch()["h"]?[.wifi] == TrafficBytes(sent: 5000, received: 50000))
    }

    @Test("TrafficMeter 原始碼不用 String(format:)(CoreFoundation 格式化吃 stack)")
    func sourceAvoidsStringFormat() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("src/PurrdrCore/TrafficMeter.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        #expect(!source.contains("String(format:"))
    }

    @Test("日期鍵是 yyyy-MM-dd(補零)")
    func dayKeyFormat() {
        let meter = TrafficMeter(
            store: InMemoryTrafficStore(), now: { Date(timeIntervalSince1970: 1_767_225_600) }, calendar: utcPlus8())
        meter.record(hostID: "h", direction: .sent, bytes: 1)
        #expect(meter.days().map(\.day) == ["2026-01-01"])
    }
}
