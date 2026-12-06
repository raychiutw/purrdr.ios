import PurrdrFeatures
import Testing

/// 重開即時動態的判斷(#988):這兩個純函式由 app 的真實控制器使用,在這裡直接驗證(控制器本身需要真機)。
@Suite("即時動態:還在嗎、要做什麼")
struct LiveActivityLivenessTests {
    @Test("只有 active 與 stale 算還在;ended、dismissed、不認得的都不算")
    func onlyActiveAndStaleAreLive() {
        #expect(LiveActivityLiveness.isLive(.active))
        #expect(LiveActivityLiveness.isLive(.stale))
        #expect(!LiveActivityLiveness.isLive(.ended))
        #expect(!LiveActivityLiveness.isLive(.dismissed))
        #expect(!LiveActivityLiveness.isLive(.unknown))
    }

    @Test("有活動就更新;沒有活動且系統允許才開;沒有活動且系統不允許不開並記診斷")
    func decide() {
        #expect(LiveActivityOpenAction.decide(hasLiveActivity: true, areActivitiesEnabled: true) == .update)
        #expect(LiveActivityOpenAction.decide(hasLiveActivity: true, areActivitiesEnabled: false) == .update)
        #expect(LiveActivityOpenAction.decide(hasLiveActivity: false, areActivitiesEnabled: true) == .request)
        #expect(LiveActivityOpenAction.decide(hasLiveActivity: false, areActivitiesEnabled: false) == .skippedDisabled)
    }

    @Test("活動被滑掉後,下一次套用會重新開(系統不允許則跳過並記診斷)")
    func dismissedActivityIsReopened() {
        let alive = LiveActivityLiveness.isLive(.dismissed)
        #expect(LiveActivityOpenAction.decide(hasLiveActivity: alive, areActivitiesEnabled: true) == .request)
        #expect(LiveActivityOpenAction.decide(hasLiveActivity: alive, areActivitiesEnabled: false) == .skippedDisabled)
    }
}
