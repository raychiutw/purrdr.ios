import ActivityKit
import Foundation
import PurrdrFeatures
import PurrdrNotificationContent
import WidgetKit

/// 即時動態的 ActivityKit 實作(#763)。一張、`pushType: .token`:app 在前景開始或更新,
/// 背景時由後台用活動權杖推更新(權杖經 `onToken` 交給推播對帳,和配對同一輪註冊)。
@MainActor
final class SystemLiveActivityController: LiveActivityControlling {
    var onToken: (@MainActor (String?) -> Void)?
    private var current: Activity<PurrdrActivityAttributes>?
    private var tokenTask: Task<Void, Never>?

    func apply(_ content: LiveActivityContentState, staleDate: Date?) async {
        let activityContent = ActivityContent(
            state: content, staleDate: staleDate, relevanceScore: content.needsYou > 0 ? 100 : 50)
        if let activity = current ?? Activity<PurrdrActivityAttributes>.activities.first {
            adopt(activity)
            // ActivityKit 的 update 是 nonisolated async;活動物件只在主執行緒持有與使用,這裡不會有並行存取。
            nonisolated(unsafe) let unsafeActivity = activity
            await unsafeActivity.update(activityContent)
            return
        }
        // 使用者在系統設定關掉即時動態就不開;只能在前景開始,失敗(例如在背景)留給下一次前景。
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard let activity = try? Activity.request(
            attributes: PurrdrActivityAttributes(), content: activityContent, pushType: .token) else { return }
        adopt(activity)
    }

    func end() async {
        tokenTask?.cancel()
        tokenTask = nil
        current = nil
        for activity in Activity<PurrdrActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        onToken?(nil)
    }

    /// 接上這張活動(冷啟動時系統留著上一次的),開始收它的權杖。
    private func adopt(_ activity: Activity<PurrdrActivityAttributes>) {
        current = activity
        guard tokenTask == nil else { return }
        tokenTask = Task { [weak self] in
            for await data in activity.pushTokenUpdates {
                let hex = data.map { String(format: "%02x", $0) }.joined()
                self?.onToken?(hex)
            }
        }
    }
}

/// 桌面小工具重新讀內容。
@MainActor
final class SystemWidgetReloader: WidgetReloading {
    func reload() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// 不接 ActivityKit 與 WidgetKit(UI 測試):沒有任何系統副作用。
@MainActor
final class NoLiveActivityController: LiveActivityControlling {
    var onToken: (@MainActor (String?) -> Void)?
    func apply(_ content: LiveActivityContentState, staleDate: Date?) async {}
    func end() async {}
}

@MainActor
final class NoWidgetReloader: WidgetReloading {
    func reload() {}
}
