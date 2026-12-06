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
    var onActivityEnded: (@MainActor () -> Void)?
    var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    var hasLiveActivity: Bool { liveActivity() != nil }
    private var stateTask: Task<Void, Never>?
    private var watchedID: String?
    private var current: Activity<PurrdrActivityAttributes>?
    private var tokenTask: Task<Void, Never>?
    private let diagnostics: DiagnosticEvents?
    /// `request_skipped_disabled` 只在狀態轉換時記一次。
    private var skipLogGate = LiveActivitySkipLogGate()

    init(diagnostics: DiagnosticEvents? = nil) {
        self.diagnostics = diagnostics
    }

    /// ActivityKit 的狀態轉成可測的 `LiveActivityPhase`(「還在」的判斷在 `LiveActivityLiveness`)。
    private static func phase(of activity: Activity<PurrdrActivityAttributes>) -> LiveActivityPhase {
        switch activity.activityState {
        case .active: .active
        case .stale: .stale
        case .ended: .ended
        case .dismissed: .dismissed
        // `.pending`(還沒開始)這版不當成還在:我們只在前景開始,沒有排程開始的用法。
        case .pending: .unknown
        @unknown default: .unknown
        }
    }

    private static func isLive(_ activity: Activity<PurrdrActivityAttributes>) -> Bool {
        LiveActivityLiveness.isLive(phase(of: activity))
    }

    /// 還在的那張:先看手上的,再看系統留著的(冷啟動);被滑掉或結束的不算(#988)。
    private func liveActivity() -> Activity<PurrdrActivityAttributes>? {
        if let current, Self.isLive(current) { return current }
        return Activity<PurrdrActivityAttributes>.activities.first(where: Self.isLive)
    }

    func apply(_ content: LiveActivityContentState, staleDate: Date?) async -> LiveActivityApplyResult {
        let activityContent = ActivityContent(
            state: content, staleDate: staleDate, relevanceScore: content.needsYou > 0 ? 100 : 50)
        // 手上那張已被滑掉或結束:放掉(清 current、取消權杖訂閱、權杖交回 nil,後台不留失效權杖);
        // 之後有活動就接上、沒有就重新開一張,新活動的權杖由 adopt 再交出。
        if let held = current, !Self.isLive(held) {
            current = nil
            stateTask?.cancel()
            stateTask = nil
            watchedID = nil
            tokenTask?.cancel()
            tokenTask = nil
            onToken?(nil)
        }
        let existing = liveActivity()
        let action = LiveActivityOpenAction.decide(
            hasLiveActivity: existing != nil, areActivitiesEnabled: ActivityAuthorizationInfo().areActivitiesEnabled)
        switch action {
        case .update:
            guard let activity = existing else { return .notRunning }
            skipLogGate.reset()
            adopt(activity)
            // ActivityKit 的 update 是 nonisolated async;活動物件只在主執行緒持有與使用,這裡不會有並行存取。
            nonisolated(unsafe) let unsafeActivity = activity
            await unsafeActivity.update(activityContent)
            return .running
        case .skippedDisabled:
            // 使用者在系統設定關掉即時動態:不開。留診斷好分辨「系統不允許」與「app 沒要求」(沒有紀錄才是 app 沒要求);
            // 連續被擋下只在第一次記,避免每次內容變化都洗版。
            if skipLogGate.shouldRecordSkip() {
                diagnostics?.record(.liveActivity(code: .requestSkippedDisabled, reason: nil))
            }
            return .notRunning
        case .request:
            skipLogGate.reset()
            // 只能在前景開始;失敗(例如在背景)留給下一次前景。
            do {
                let activity = try Activity.request(
                    attributes: PurrdrActivityAttributes(), content: activityContent, pushType: .token)
                diagnostics?.record(.liveActivity(code: .requestOK, reason: nil))
                adopt(activity)
                return .running
            } catch {
                // 只記錯誤的 domain 與代碼(種類,不含說明文字與內容)。
                let nsError = error as NSError
                diagnostics?.record(.liveActivity(code: .requestFailed, reason: "\(nsError.domain).\(nsError.code)"))
                return .notRunning
            }
        }
    }

    func end() async {
        stateTask?.cancel()
        stateTask = nil
        watchedID = nil
        tokenTask?.cancel()
        tokenTask = nil
        current = nil
        for activity in Activity<PurrdrActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        onToken?(nil)
    }

    /// 這張活動被滑掉或結束時通知(只通知,不重開;設定列據此顯示「已關閉」)。同一張只訂閱一次。
    private func watchState(of activity: Activity<PurrdrActivityAttributes>) {
        guard watchedID != activity.id else { return }
        stateTask?.cancel()
        watchedID = activity.id
        stateTask = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard !Task.isCancelled else { return }
                let phase: LiveActivityPhase =
                    switch state {
                    case .active: .active
                    case .stale: .stale
                    case .ended: .ended
                    case .dismissed: .dismissed
                    case .pending: .unknown
                    @unknown default: .unknown
                    }
                if !LiveActivityLiveness.isLive(phase) {
                    self?.onActivityEnded?()
                    return
                }
            }
        }
    }

    /// 接上這張活動(冷啟動時系統留著上一次的),開始收它的權杖。
    private func adopt(_ activity: Activity<PurrdrActivityAttributes>) {
        current = activity
        watchState(of: activity)
        guard tokenTask == nil else { return }
        tokenTask = Task { [weak self] in
            for await data in activity.pushTokenUpdates {
                // 取消(活動被放掉或結束)後不再交出舊權杖,否則會排在 `onToken(nil)` 之後讓後台留著失效權杖。
                guard !Task.isCancelled else { return }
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
    func apply(_ content: LiveActivityContentState, staleDate: Date?) async -> LiveActivityApplyResult { .notRunning }
    func end() async {}
    /// UI 測試 `-uiTestingLiveActivityOff` 模擬使用者在系統設定關掉即時動態。
    let areActivitiesEnabled: Bool
    var hasLiveActivity: Bool { false }
    init(areActivitiesEnabled: Bool = true) { self.areActivitiesEnabled = areActivitiesEnabled }
    var onActivityEnded: (@MainActor () -> Void)?
}

@MainActor
final class NoWidgetReloader: WidgetReloading {
    func reload() {}
}
