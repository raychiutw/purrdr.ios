import Foundation
import Testing
import PurrdrCore

/// 畫面按鍵列長按重複(#897):間隔邏輯在核心,時鐘注入,不實際等待。
@Suite("KeyRepeat")
struct KeyRepeatTests {
    /// 前 `allowed` 次等待立刻結束,之後的等待以取消收尾(模擬放開)。
    private func run(allowed: Int, policy: KeyRepeatPolicy) async -> (sent: Int, waits: [Duration]) {
        let log = Log()
        let sleep: Sleep = { duration in
            guard log.recordWait(duration) <= allowed else { throw CancellationError() }
        }
        await KeyRepeat.run(policy: policy, sleep: sleep) { log.recordSend() }
        return (log.sends, log.waits)
    }

    @Test func firstSendWaitsForInitialDelayThenEachIntervalRepeats() async {
        let result = await run(allowed: 3, policy: .standard)
        #expect(result.sent == 3)
        #expect(result.waits == [.milliseconds(400), .milliseconds(100), .milliseconds(100), .milliseconds(100)])
    }

    @Test func zeroInitialDelayStartsWithIntervalOnly() async {
        let policy = KeyRepeatPolicy(initialDelay: .zero, interval: .milliseconds(50))
        let result = await run(allowed: 2, policy: policy)
        #expect(result.sent == 2)
        #expect(result.waits == [.zero, .milliseconds(50), .milliseconds(50)])
    }

    @Test func cancelledDuringTheInitialDelaySendsNothing() async {
        let result = await run(allowed: 0, policy: .standard)
        #expect(result.sent == 0)
    }
}

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var sendCount = 0
    private var waitLog: [Duration] = []
    var sends: Int { lock.withLock { sendCount } }
    var waits: [Duration] { lock.withLock { waitLog } }
    func recordSend() { lock.withLock { sendCount += 1 } }
    func recordWait(_ duration: Duration) -> Int { lock.withLock { waitLog.append(duration); return waitLog.count } }
}
