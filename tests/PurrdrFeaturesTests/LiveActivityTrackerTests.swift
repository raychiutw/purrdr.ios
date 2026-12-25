#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrNotificationContent
import PurrdrTestSupport
import Testing

/// 即時動態追蹤器的重算次數(#923)。0.56.0 實機的 CPU 報告顯示 `LiveActivityTracker.run()` 在主執行緒上
/// 不停重算整份合併列表(約一顆核心滿載):即時動態有到期時間時，每一輪開始前取消的計時器仍會 yield,
/// 喚醒下一輪，形成無限迴圈。Seam:追蹤器每次重算都會呼叫注入的 `pairings`,以它計數。
@MainActor
@Suite("即時動態追蹤器的重算次數")
struct LiveActivityTrackerTests {
    static let studio = HostSelection.host(UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!)

    final class Counter {
        var count = 0
    }

    /// 等主執行緒上排隊的工作跑完(追蹤器的迴圈、observation 的 onChange)。
    static func settle() async {
        // 固定等待:要斷言「沒有一直重算」。追蹤器的計時器在內部,空轉時沒有完成訊號,只能給一段觀察時間。
        try? await Task.sleep(for: .milliseconds(300))
    }

    static func tracker(merged: MergedAgentListModel, counter: Counter) -> LiveActivityTracker {
        LiveActivityTracker(
            merged: merged,
            model: LiveActivityModel(
                controller: FakeLiveActivityController(), snapshot: InMemoryLiveActivitySnapshot(),
                widgets: FakeWidgetReloader(), now: { 1_800_000_000 }, activityTokenChanged: { _ in }),
            pairings: { counter.count += 1; return [:] })
    }

    @Test("列表沒有任何變動時，追蹤器不會持續重算")
    func idleListDoesNotRecompute() async {
        let clock = MarkerClock(UnreadPinnedTests.t0)
        let host = await UnreadPinnedTests.host(Self.studio, clock: clock)
        let merged = UnreadPinnedTests.merged([host])
        await merged.load()
        let counter = Counter()
        let tracker = Self.tracker(merged: merged, counter: counter)

        tracker.drive(isActive: true)
        await Self.settle()
        tracker.drive(isActive: false)

        #expect(counter.count <= 2, "沒有變動卻重算了 \(counter.count) 次")
    }

    @Test("即時動態有到期時間時，列表變動一次只重算一次，之後就停")
    func oneChangeRecomputesOnceThenStops() async {
        let clock = MarkerClock(UnreadPinnedTests.t0)
        let host = await UnreadPinnedTests.host(Self.studio, clock: clock)
        let merged = UnreadPinnedTests.merged([host])
        await merged.load()
        let counter = Counter()
        let tracker = Self.tracker(merged: merged, counter: counter)
        tracker.drive(isActive: true)
        await Self.settle()
        let before = counter.count

        // 新回覆讓這個 Agent 變成「完成」,即時動態因此有到期時間(會排計時器)。
        host.source.list.previews = [
            "w1:p6": MessagePreview(text: "好了", date: UnreadPinnedTests.t0.addingTimeInterval(-60), isFromUser: false)
        ]
        await Self.settle()
        await Self.settle()
        tracker.drive(isActive: false)

        #expect(counter.count - before <= 1, "列表變動一次，之後重算了 \(counter.count - before) 次")
    }
}
#endif
