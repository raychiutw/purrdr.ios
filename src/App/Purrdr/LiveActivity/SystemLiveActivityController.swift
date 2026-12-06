import ActivityKit
import Foundation
import PurrdrAgentFeatures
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
    private let diagnostics: DiagnosticEvents?

    init(diagnostics: DiagnosticEvents? = nil) {
        self.diagnostics = diagnostics
    }

    var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// 只有 `.active`／`.stale` 算還在;`.ended`／`.dismissed`(使用者滑掉或系統結束)不算(#988)。
    var hasActiveActivity: Bool { Self.liveActivity(current ?? Activity<PurrdrActivityAttributes>.activities.first) != nil }

    private static func liveActivity(_ activity: Activity<PurrdrActivityAttributes>?) -> Activity<PurrdrActivityAttributes>? {
        guard let activity else { return nil }
        switch activity.activityState {
        case .active, .stale: return activity
        default: return nil
        }
    }

    func apply(_ content: LiveActivityContentState, staleDate: Date?) async {
        let activityContent = ActivityContent(
            state: content, staleDate: staleDate, relevanceScore: content.needsYou > 0 ? 100 : 50)
        // 已結束或被滑掉的活動不能再更新:放掉舊的,走下面重新開一張。
        if let ended = current, Self.liveActivity(ended) == nil {
            current = nil
            tokenTask?.cancel()
            tokenTask = nil
        }
        let existing = Self.liveActivity(current) ?? Activity<PurrdrActivityAttributes>.activities.lazy.compactMap { Self.liveActivity($0) }.first
        if let activity = existing {
            adopt(activity)
            // ActivityKit 的 update 是 nonisolated async;活動物件只在主執行緒持有與使用,這裡不會有並行存取。
            nonisolated(unsafe) let unsafeActivity = activity
            await unsafeActivity.update(activityContent)
            return
        }
        // 使用者在系統設定關掉即時動態就不開;只能在前景開始,失敗(例如在背景)留給下一次前景。
        let enabled = areActivitiesEnabled
        let enabledValue = enabled ? 1 : 0
        guard enabled else {
            diagnostics?.record(.liveActivity(code: "request_skipped", reason: "disabled", value: enabledValue))
            return
        }
        do {
            let activity = try Activity.request(
                attributes: PurrdrActivityAttributes(), content: activityContent, pushType: .token)
            diagnostics?.record(.liveActivity(code: "request_ok", reason: nil, value: enabledValue))
            adopt(activity)
        } catch {
            // 只記錯誤的 domain 與代碼(種類,不含說明文字與內容)。
            let nsError = error as NSError
            diagnostics?.record(.liveActivity(code: "request_failed", reason: "\(nsError.domain).\(nsError.code)", value: enabledValue))
        }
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
    var hasActiveActivity: Bool { false }
    var areActivitiesEnabled: Bool { false }
    func apply(_ content: LiveActivityContentState, staleDate: Date?) async {}
    func end() async {}
}

@MainActor
final class NoWidgetReloader: WidgetReloading {
    func reload() {}
}
