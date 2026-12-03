import Foundation

/// 手指拖曳中的閱讀位移(#765 驗收用除錯量測,UI 測試讀 `jumps=`):正在讀的列在畫面上的移動應該等於手指的移動,
/// 差超過 `tolerance` 就是一次跳動(例如上方的列量到實際高度卻沒補位移)。
public struct DragDriftTracker: Sendable, Equatable {
    /// 螢幕座標四捨五入與次像素排版的容許差。
    public static let tolerance = 1.0

    /// 累計的跳動次數(跨拖曳)。
    public private(set) var jumpCount = 0

    private struct Baseline: Sendable, Equatable {
        var rowID: String
        var screenY: Double
        var fingerTranslation: Double
    }

    private var baseline: Baseline?

    public init() {}

    /// 是否該取樣:要有觸控且拖曳手勢已辨識;新觸控剛開始時手指位移仍是上一次的殘值。
    public static func shouldSample(isTracking: Bool, isGestureActive: Bool) -> Bool {
        isTracking && isGestureActive
    }

    /// 拖曳中的一次取樣:錨列在畫面上的 y 與手指從按下起的位移。拉過頭(回彈)時列不跟手指等速,只清基準。
    public mutating func observe(rowID: String?, screenY: Double, fingerTranslation: Double, isOverscrolled: Bool) {
        guard let rowID, !isOverscrolled else {
            baseline = nil
            return
        }
        if let baseline, baseline.rowID == rowID {
            let expected = baseline.screenY + (fingerTranslation - baseline.fingerTranslation)
            if abs(screenY - expected) > Self.tolerance { jumpCount += 1 }
        }
        baseline = Baseline(rowID: rowID, screenY: screenY, fingerTranslation: fingerTranslation)
    }

    /// 手指放開:下一次拖曳的手指位移從 0 起算,基準重取。
    public mutating func endDrag() {
        baseline = nil
    }
}
