import Foundation

/// 即時動態活動的狀態(對應 ActivityKit 的 `ActivityState`;package 不 import ActivityKit,由 app 的控制器轉換)。
public enum LiveActivityPhase: Equatable, Sendable {
    case active
    case stale
    case ended
    case dismissed
    /// 系統日後新增、這版不認得的狀態。
    case unknown
}

/// 「還在」的判斷,真實控制器與測試替身共用(#988)。
public enum LiveActivityLiveness {
    /// 只有 `.active` 與 `.stale` 算還在;使用者滑掉(`.dismissed`)、已結束(`.ended`)或不認得的都不算。
    public static func isLive(_ phase: LiveActivityPhase) -> Bool {
        switch phase {
        case .active, .stale: true
        case .ended, .dismissed, .unknown: false
        }
    }
}

/// 套用內容時控制器要做的事(#988):依「有沒有還在的活動」與「系統允不允許」決定,真實控制器與測試替身共用。
public enum LiveActivityOpenAction: Equatable, Sendable {
    /// 更新還在的那張。
    case update
    /// 沒有活動,開新的一張。
    case request
    /// 沒有活動而且系統設定不允許:不開,要記診斷。
    case skippedDisabled

    public static func decide(hasLiveActivity: Bool, areActivitiesEnabled: Bool) -> LiveActivityOpenAction {
        if hasLiveActivity { return .update }
        return areActivitiesEnabled ? .request : .skippedDisabled
    }
}
