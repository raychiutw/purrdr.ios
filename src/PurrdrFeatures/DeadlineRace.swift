import Foundation
import PurrdrCore
import Synchronization

/// 有期限的等待(#1375):工作與計時賽跑,**先到的就返回**,不等落敗的那個(`withTaskGroup` 會等慢的子 task,卡住的連線會拖住期限)。
/// 期限先到時回 `false`、呼叫 `onTimeout`(呼叫端用它取消或關掉卡住的工作);計時以注入的 `sleep` 進行。
enum DeadlineRace {
    static func run(
        deadline: Duration, sleep: @escaping Sleep, work: @escaping @Sendable () async -> Bool, onTimeout: @escaping @Sendable () -> Void
    ) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let box = Box(continuation)
            let timer = Task {
                do { try await sleep(deadline) } catch { return }
                if box.resume(false) { onTimeout() }
            }
            Task {
                let result = await work()
                if box.resume(result) { timer.cancel() }
            }
        }
    }

    private final class Box: Sendable {
        private let continuation: Mutex<CheckedContinuation<Bool, Never>?>
        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = Mutex(continuation) }

        /// 第一個呼叫會恢復並回 `true`;之後都是 `false`。
        func resume(_ value: Bool) -> Bool {
            guard let taken = continuation.withLock({ stored -> CheckedContinuation<Bool, Never>? in
                defer { stored = nil }
                return stored
            }) else { return false }
            taken.resume(returning: value)
            return true
        }
    }
}
