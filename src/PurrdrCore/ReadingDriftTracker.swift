import Foundation

/// 閱讀位置位移追蹤(驗收 #489 的除錯量測):記下一個基準列在螢幕上的位置,之後累計最大位移。純邏輯。
public struct ReadingDriftTracker: Sendable, Equatable {
    public private(set) var baselineRowID: String?
    public private(set) var maxDrift = 0.0
    private var baselineY = 0.0

    public init() {}

    /// 設定基準並清掉先前的最大位移。
    public mutating func setBaseline(rowID: String, screenY: Double) {
        baselineRowID = rowID
        baselineY = screenY
        maxDrift = 0
    }

    /// 基準列目前在螢幕上的位置;沒有基準時忽略。
    public mutating func observe(screenY: Double) {
        guard baselineRowID != nil else { return }
        maxDrift = max(maxDrift, abs(screenY - baselineY))
    }

    /// 清除基準(使用者開始捲動、跟隨最新時)。
    public mutating func clear() {
        baselineRowID = nil
        maxDrift = 0
    }
}
