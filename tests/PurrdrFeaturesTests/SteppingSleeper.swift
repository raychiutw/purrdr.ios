import Foundation
import PurrdrCore

/// 一秒一秒手動推進的 sleep:被測物等待時停住，測試呼叫 `advance()` 才讓最早的一個等待結束。
actor SteppingSleeper {
    private(set) var requested: [Duration] = []
    private var waiters: [CheckedContinuation<Void, Error>] = []

    nonisolated var sleep: Sleep {
        { duration in try await self.wait(duration) }
    }

    private func wait(_ duration: Duration) async throws {
        requested.append(duration)
        try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    var waiting: Int { waiters.count }

    /// 等到有人在等，讓最早的等待結束。
    func advance() async {
        while waiters.isEmpty { await Task.yield() }
        waiters.removeFirst().resume()
    }
}

/// 測試等待輔助。
@MainActor
enum TestWaiting {
    /// 讓出主執行緒直到條件成立(背景 task 在推進)。
    static func until(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<10_000 where !condition() { await Task.yield() }
    }
}
