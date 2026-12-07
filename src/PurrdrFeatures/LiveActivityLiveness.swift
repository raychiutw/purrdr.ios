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

/// 「還在」的判斷(#988):純函式,由 app 的真實控制器使用,`LiveActivityLivenessTests` 直接驗證。
public enum LiveActivityLiveness {
    /// 只有 `.active` 與 `.stale` 算還在;使用者滑掉(`.dismissed`)、已結束(`.ended`)或不認得的都不算。
    public static func isLive(_ phase: LiveActivityPhase) -> Bool {
        switch phase {
        case .active, .stale: true
        case .ended, .dismissed, .unknown: false
        }
    }
}

/// 套用內容時控制器要做的事(#988):依「有沒有還在的活動」與「系統允不允許」決定:純函式,由 app 的真實控制器使用,`LiveActivityLivenessTests` 直接驗證。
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

/// `apply` 之後那張即時動態還在不在(#988):模型據此維持「執行中」旗標。
public enum LiveActivityApplyResult: Equatable, Sendable {
    /// 有一張還在(更新了或新開了)。
    case running
    /// 沒有活動(系統不允許、`request` 失敗)。
    case notRunning
}

/// `request_skipped_disabled` 診斷只在狀態轉換時記一次,避免每次內容變化都洗版(#988)。
public struct LiveActivitySkipLogGate: Sendable {
    private var isSkipping = false

    public init() {}

    /// 這次又被系統設定擋下:回傳要不要記診斷(連續擋下只有第一次記)。
    public mutating func shouldRecordSkip() -> Bool {
        defer { isSkipping = true }
        return !isSkipping
    }

    /// 之後更新或開成功(或失敗但不是被設定擋下):下一次被擋下重新算第一次。
    public mutating func reset() {
        isSkipping = false
    }
}
