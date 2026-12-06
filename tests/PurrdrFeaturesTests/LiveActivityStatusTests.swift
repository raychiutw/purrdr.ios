#if os(macOS)
import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrFeatures
import PurrdrNotificationContent
import PurrdrTestSupport
import Testing

/// 設定裡「即時動態」列的狀態與「重新顯示」(#987)。Seam:`LiveActivityModel` 的 `status` 與 `redisplay()`;控制器用替身。
final class LiveStatusChangeCounter: @unchecked Sendable { var count = 0 }

@MainActor
@Suite("即時動態設定列")
struct LiveActivityStatusTests {
    let controller = FakeLiveActivityController()
    let snapshot = InMemoryLiveActivitySnapshot()
    let widgets = FakeWidgetReloader()

    func model() -> LiveActivityModel {
        LiveActivityModel(
            controller: controller, snapshot: snapshot, widgets: widgets, now: { 1_800_000_000 }, activityTokenChanged: { _ in })
    }

    static func busy() -> [LiveActivityAgent] { [LiveActivityModelTests.agent("p1", .working)] }

    @Test("開著而且鎖定畫面有一張:顯示中")
    func showing() async {
        let model = model()
        await model.update(Self.busy())
        model.refreshStatus()
        #expect(model.status == .showing)
    }

    @Test("沒有需要顯示的 Agent:無內容")
    func noContent() async {
        let model = model()
        await model.update([LiveActivityModelTests.agent("p1", .idle)])
        model.refreshStatus()
        #expect(model.status == .noContent)
    }

    @Test("使用者滑掉:狀態變已關閉,而且不會自動重開")
    func dismissedIsNotReopenedAutomatically() async {
        let model = model()
        await model.update(Self.busy())
        controller.hasLiveActivity = false
        controller.onActivityEnded?()
        #expect(model.status == .closed)
        // 內容沒變再更新一次:不重開
        await model.update(Self.busy())
        #expect(controller.applied.count == 1)
        #expect(model.status == .closed)
    }

    @Test("系統設定未允許:狀態說明,而且優先於其他狀態")
    func systemDisabled() async {
        let model = model()
        controller.areActivitiesEnabled = false
        await model.update([LiveActivityModelTests.agent("p1", .idle)])
        model.refreshStatus()
        #expect(model.status == .systemDisabled)
    }

    @Test("重新顯示:略過去重,以目前內容再要求一次")
    func redisplayAppliesAgain() async {
        let model = model()
        await model.update(Self.busy())
        controller.hasLiveActivity = false
        await model.redisplay()
        #expect(controller.applied.count == 2)
        #expect(controller.applied.last == controller.applied.first)
        #expect(model.status == .showing)
    }

    @Test("重新顯示:沒有內容時不要求、狀態是無內容")
    func redisplayWithoutContent() async {
        let model = model()
        await model.update([LiveActivityModelTests.agent("p1", .idle)])
        await model.redisplay()
        #expect(controller.applied.isEmpty)
        #expect(model.status == .noContent)
    }

    @Test("重新顯示:系統不允許時不要求")
    func redisplayWhenSystemDisabled() async {
        let model = model()
        await model.update(Self.busy())
        controller.areActivitiesEnabled = false
        await model.redisplay()
        #expect(controller.applied.count == 1)
        #expect(model.status == .systemDisabled)
    }

    @Test("重新顯示:要了但沒開成,狀態是失敗")
    func redisplayFailure() async {
        let model = model()
        await model.update(Self.busy())
        controller.nextResult = .notRunning
        await model.redisplay()
        #expect(controller.applied.count == 2)
        #expect(model.status == .failed)
    }

    @Test("重新顯示失敗的說明要留著:後續 update 與 refreshStatus 不會悄悄蓋回已關閉")
    func failureStaysUntilNextAttempt() async {
        let model = model()
        await model.update(Self.busy())
        controller.nextResult = .notRunning
        await model.redisplay()
        #expect(model.status == .failed)
        model.refreshStatus()
        #expect(model.status == .failed)
        await model.update(Self.busy())
        #expect(model.status == .failed)
        // 使用者再按、這次成功:說明消失
        controller.nextResult = .running
        await model.redisplay()
        #expect(model.status == .showing)
        model.refreshStatus()
        #expect(model.status == .showing)
    }

    @Test("失敗之後內容變了、自動開成功:說明消失")
    func failureClearsWhenAutomaticOpenSucceeds() async {
        let model = model()
        await model.update(Self.busy())
        controller.nextResult = .notRunning
        await model.redisplay()
        #expect(model.status == .failed)
        controller.nextResult = .running
        await model.update([LiveActivityModelTests.agent("p1", .working), LiveActivityModelTests.agent("p2", .blocked)])
        #expect(model.status == .showing)
    }

    @Test("系統設定關掉時,失敗說明讓位給「系統設定未允許」")
    func failureYieldsToSystemDisabled() async {
        let model = model()
        await model.update(Self.busy())
        controller.nextResult = .notRunning
        await model.redisplay()
        controller.areActivitiesEnabled = false
        model.refreshStatus()
        #expect(model.status == .systemDisabled)
    }

    @Test("狀態沒變就不寫:@Observable 不會多餘通知畫面重畫")
    func statusIsWrittenOnlyWhenChanged() async {
        let model = model()
        await model.update(Self.busy())
        let counter = LiveStatusChangeCounter()
        withObservationTracking { _ = model.status } onChange: { counter.count += 1 }
        model.refreshStatus()
        await model.update(Self.busy())
        model.refreshStatus()
        #expect(counter.count == 0)
        controller.hasLiveActivity = false
        model.refreshStatus()
        #expect(counter.count == 1)
    }

    @Test("「重新顯示」只在系統未允許或未登入時停用")
    func showAgainAvailability() {
        let all: [LiveActivityStatus] = [.showing, .closed, .systemDisabled, .noContent, .signedOut, .failed]
        #expect(all.filter { !$0.canShowAgain } == [.systemDisabled, .signedOut])
    }

    @Test("登出:狀態是未登入,重新顯示不動作;重新登入後恢復")
    func signedOut() async {
        let model = model()
        await model.update(Self.busy())
        await model.shutdown()
        #expect(model.status == .signedOut)
        let before = controller.applied.count
        await model.redisplay()
        #expect(controller.applied.count == before)
        model.resume()
        model.refreshStatus()
        #expect(model.status != .signedOut)
    }
}
#endif
