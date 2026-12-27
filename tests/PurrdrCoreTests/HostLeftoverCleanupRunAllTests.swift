import Foundation
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 一次連線的多個清理(#1484):唯讀只讀一次、各清理互不阻塞。
@MainActor
@Suite("連線後清理:多個清理一起跑")
struct HostLeftoverCleanupRunAllTests {
    @Test("唯讀狀態只讀一次,交給每個清理")
    func readsReadOnlyOnce() async {
        let a = Leftover(installed: true), b = Leftover(installed: true)
        let reads = Mutex(0)

        await HostLeftoverCleanup.runAll([a, b], isReadOnly: {
            reads.withLock { $0 += 1 }
            return false
        })

        #expect(reads.withLock { $0 } == 1)
        #expect(a.removeCount == 1)
        #expect(b.removeCount == 1)
    }

    @Test("唯讀:兩個清理都不動")
    func readOnlySkipsAll() async {
        let a = Leftover(installed: true), b = Leftover(installed: true)

        await HostLeftoverCleanup.runAll([a, b], isReadOnly: { true })

        #expect(a.statusCount == 0 && b.statusCount == 0)
        #expect(a.removeCount == 0 && b.removeCount == 0)
    }

    @Test("一個清理卡住:另一個仍會執行")
    func stuckCleanupDoesNotBlockTheOther() async throws {
        let stuck = Leftover(installed: true, hangsOnStatus: true)
        let other = Leftover(installed: true)

        let run = Task { await HostLeftoverCleanup.runAll([stuck, other], isReadOnly: { false }) }
        try await waitUntil(waitingFor: "另一個清理沒有被卡住的清理擋住") { other.removeCount == 1 }

        #expect(stuck.removeCount == 0)
        run.cancel()
        stuck.release()
        await run.value
    }
}

private final class Leftover: HostLeftoverClearing {
    private let installed: Bool
    private let hangsOnStatus: Bool
    private let counts = Mutex<(status: Int, remove: Int)>((0, 0))
    /// 放行旗標與等待中的 continuation 放在同一把鎖:檢查與寫入一次完成,`release()` 不會落在兩者之間而漏喚醒。
    private let gate = Mutex<(released: Bool, waiter: CheckedContinuation<Void, Never>?)>((false, nil))

    init(installed: Bool, hangsOnStatus: Bool = false) {
        self.installed = installed
        self.hangsOnStatus = hangsOnStatus
    }

    var statusCount: Int { counts.withLock { $0.status } }
    var removeCount: Int { counts.withLock { $0.remove } }

    func release() {
        let waiter = gate.withLock { state -> CheckedContinuation<Void, Never>? in
            state.released = true
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume()
    }

    func isInstalled() async throws -> Bool {
        counts.withLock { $0.status += 1 }
        if hangsOnStatus {
            await withCheckedContinuation { continuation in
                let alreadyReleased = gate.withLock { state -> Bool in
                    if state.released { return true }
                    state.waiter = continuation
                    return false
                }
                if alreadyReleased { continuation.resume() }
            }
        }
        return installed
    }

    func remove() async throws { counts.withLock { $0.remove += 1 } }
}
