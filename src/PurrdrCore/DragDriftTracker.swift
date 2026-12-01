import Foundation

/// 手指拖曳中的閱讀位移(驗收用除錯量測)。
public struct DragDriftTracker: Sendable, Equatable {
    public private(set) var jumpCount = 0

    public init() {}

    public mutating func observe(rowID: String?, screenY: Double, fingerTranslation: Double, isOverscrolled: Bool) {}

    public mutating func endDrag() {}
}
