import Foundation
import PurrdrCore

@testable import PurrdrFeatures

/// 測試用的退役執行器(#1383):只存閉包,由測試同步驅動——`succeed`、`fail`、`fireDeadline`(不睡、不排程),
/// 呼叫完引擎事件已在同一個 main-actor 呼叫裡處理完,`settledOutcome`、孤兒帳本、撥號等待者緊接著就能斷言。
/// `run` 真的執行 adapter 給的撤銷工作(工作本身是 async,等它跑完)。
@MainActor
final class ManualRetirementExecutor: RetirementExecuting {
    struct Job {
        var work: RevocationWork
        var sink: RevocationSink
        var deadline: Duration
        var finish: @MainActor (RetirementFinish) -> Void
    }

    private(set) var jobs: [Int: Job] = [:]
    private(set) var cancelled: [Int] = []

    /// 已開始、還沒結算的退役編號(由小到大)。
    var runningIDs: [Int] { jobs.keys.sorted() }

    func deadline(of id: Int) -> Duration? { jobs[id]?.deadline }

    func start(
        _ id: Int, work: @escaping RevocationWork, sink: RevocationSink, deadline: Duration,
        finish: @escaping @MainActor (RetirementFinish) -> Void
    ) {
        jobs[id] = Job(work: work, sink: sink, deadline: deadline, finish: finish)
    }

    func cancel(_ id: Int) {
        cancelled.append(id)
        jobs[id] = nil
    }

    /// 被擋住(還沒結束)的撥號數:`dial` 開的撥號從開始到結束(通過、丟錯或取消)都算。
    /// 閘門只有被擋時才會讓 `permit` 懸著,所以這個數就是「正在等」的撥號;正式型別不為測試多開觀察點。
    private(set) var waitingDialCount = 0
    private var endedDials = 0
    private var observers: [CheckedContinuation<Void, Never>] = []

    /// 在這個執行器上開一個撥號(`permit`):結束時通知等待者——
    /// 所以「被擋的撥號」被改成丟錯時,`waitUntilDialWaiting` 立刻回 false,測試立刻失敗、不會卡到逾時。
    @discardableResult
    func dial(_ permit: @escaping @MainActor () async throws -> Void) -> Task<Void, any Error> {
        Task {
            waitingDialCount += 1
            wakeObservers()
            defer {
                waitingDialCount -= 1
                endedDials += 1
                wakeObservers()
            }
            try await permit()
        }
    }

    /// 等到懸著的撥號數變成 `count`(以續體等待,不輪詢、不睡),回 true;撥號在那之前就結束了(沒有被擋住)回 false。
    /// main actor 是序列化的:`permit` 沒被擋住時,整段在同一個執行片段內結束,等待者醒來時看到的已經是「撥號結束」。
    func waitUntilDialWaiting(_ count: Int) async -> Bool {
        while true {
            if waitingDialCount == count { return true }
            if endedDials > 0 { return false }
            await withCheckedContinuation { observers.append($0) }
        }
    }

    private func wakeObservers() {
        let ready = observers
        observers = []
        for observer in ready { observer.resume() }
    }

    func succeed(_ id: Int) { complete(id, .succeeded) }

    func fail(_ id: Int, code: String = "Failure") { complete(id, .failed(code: code)) }

    func fireDeadline(_ id: Int) { complete(id, .deadline) }

    /// 執行這筆的撤銷工作:成功回來算成功,丟錯算失敗。
    func run(_ id: Int) async {
        guard let job = jobs[id] else { return }
        do {
            try await job.work(job.sink)
            complete(id, .succeeded)
        } catch {
            complete(id, .failed(code: String(describing: type(of: error))))
        }
    }

    /// 依序執行所有已開始的(一筆結算後排隊中的才會開始,所以迴圈到沒有為止)。
    func runAll() async {
        while let id = runningIDs.first { await run(id) }
    }

    private func complete(_ id: Int, _ result: RetirementFinish) {
        guard let job = jobs.removeValue(forKey: id) else { return }
        job.finish(result)
    }
}

/// 一開始就同步結算的執行器:`start` 在同一個呼叫裡回報成功(不跑 adapter 的工作)。
/// 用來演出「第一筆已結算,第二筆才建立」的順序——這時引擎裡已經沒有第一筆,重複判斷靠不到它。
@MainActor
final class ImmediateRetirementExecutor: RetirementExecuting {
    func start(
        _ id: Int, work: @escaping RevocationWork, sink: RevocationSink, deadline: Duration,
        finish: @escaping @MainActor (RetirementFinish) -> Void
    ) {
        finish(.succeeded)
    }

    func cancel(_ id: Int) {}
}
