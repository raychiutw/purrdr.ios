import Foundation

/// 捏合縮放的協調者:過程中只回報畫面該縮放多少，字級不變;結束才一次設定字級(寫入偏好)。
@MainActor
public final class TerminalPinchZoom {
    private let model: any TerminalSessionModel
    private var startSize: Double?

    public init(model: any TerminalSessionModel) {
        self.model = model
    }

    /// 手勢開始，記下起始字級。
    public func begin() {
        startSize = model.fontSize
    }

    /// 手勢更新;回傳畫面該套用的視覺倍率(不會超出字級範圍)。沒有 `begin` 時回傳 1。
    public func update(scale: Double) -> Double {
        guard let startSize else { return 1 }
        return Self.target(startSize: startSize, scale: scale) / startSize
    }

    /// 手勢結束:字級設為「起始字級 × 倍率」取整並夾範圍，只設定一次。
    public func end(scale: Double) {
        guard let startSize else { return }
        self.startSize = nil
        let targetSize = Self.target(startSize: startSize, scale: scale)
        guard targetSize != startSize else { return }
        model.setFontSize(targetSize)
    }

    /// 手勢取消:不改字級。
    public func cancel() {
        startSize = nil
    }

    private static func target(startSize: Double, scale: Double) -> Double {
        TerminalFontSize.clamped((startSize * scale).rounded())
    }
}
