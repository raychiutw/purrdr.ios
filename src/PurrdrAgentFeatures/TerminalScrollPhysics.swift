import Foundation

/// 手指位移換算成捲動列數:一列的位移 = 終端機實際的格子高(#879,由畫面以 `TerminalTypography.cellHeight` 帶入),
/// 依手指速度放大,換方向時累加器歸零。
package struct TerminalScrollStepper: Sendable {
    package static let accelerationStartSpeed = 500.0
    package static let accelerationSpan = 500.0
    package static let maxMultiplier = 4.0

    private let rowHeight: Double
    private var accumulatedRows = 0.0

    /// `rowHeight`:終端機一列的實際高度(pt);小於 1 時當 1,避免除以零。
    package init(rowHeight: Double) {
        self.rowHeight = max(rowHeight, 1)
    }

    /// 速度(pt/s,取絕對值)對應的列數倍率:低速 1 倍,之後線性放大,上限 `maxMultiplier`。
    package static func multiplier(forSpeed speed: Double) -> Double {
        let excess = abs(speed) - accelerationStartSpeed
        guard excess > 0 else { return 1 }
        return min(1 + excess / accelerationSpan, maxMultiplier)
    }

    /// 餵入位移(往下為正)與當下速度,回傳這次要捲的列數(正為往上捲);不足一列的餘數保留到下次。
    package mutating func consume(distance: Double, speed: Double) -> Int {
        if distance != 0, accumulatedRows != 0, (distance > 0) != (accumulatedRows > 0) {
            accumulatedRows = 0
        }
        accumulatedRows += distance / rowHeight * Self.multiplier(forSpeed: speed)
        let rows = Int(accumulatedRows)
        accumulatedRows -= Double(rows)
        return rows
    }
}

/// 放開手指後的慣性:速度每毫秒乘 0.998 衰減,低於 20 pt/s 停止。
package struct TerminalScrollMomentum: Sendable {
    package static let startThreshold = 80.0
    package static let stopThreshold = 20.0
    package static let maxVelocity = 4000.0
    /// 最後一次移動到放開隔這麼久就算停住。
    package static let holdThresholdMilliseconds = 100.0
    package static let decayPerMillisecond = 0.998

    package private(set) var velocity: Double

    package var isActive: Bool { abs(velocity) >= Self.stopThreshold }

    /// 放開速度(pt/s,往下為正)低於 80 不啟動;上限 ±4000。
    /// 手指停住再放開也不啟動:手勢回報的仍是停住前的速度,照它捲會在看似靜止時吃掉下一次點擊(#1683)。
    package init?(releaseVelocity: Double, millisecondsSinceLastMove: Double) {
        guard abs(releaseVelocity) >= Self.startThreshold, millisecondsSinceLastMove < Self.holdThresholdMilliseconds else { return nil }
        velocity = min(max(releaseVelocity, -Self.maxVelocity), Self.maxVelocity)
    }

    /// 前進一段時間,回傳這段的位移(pt,與速度同號)。
    package mutating func advance(elapsedMilliseconds: Double) -> Double {
        guard isActive, elapsedMilliseconds > 0 else { return 0 }
        let decay = Self.decayPerMillisecond
        let remaining = pow(decay, elapsedMilliseconds)
        let distance = velocity / 1000 * (1 - remaining) / -log(decay)
        velocity *= remaining
        return distance
    }

    package mutating func stop() {
        velocity = 0
    }
}
