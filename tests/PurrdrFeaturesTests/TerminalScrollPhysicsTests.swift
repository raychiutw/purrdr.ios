import Foundation
import PurrdrAgentFeatures
import Testing

/// 終端機捲動的步距、加速與慣性(#842):位移／速度／經過時間換算成列數的純邏輯。
@Suite("終端機捲動步距與慣性")
struct TerminalScrollPhysicsTests {
    /// 格子高取自 iOS 實測的終端機字型(`TerminalTypography.cellHeight`):8pt 10、16pt 20、28pt 34。
    @Test("捲動一指距離的列數 = 位移 ÷ 實際格子高(8pt、16pt、28pt),沒有最小步距", arguments: [10.0, 20.0, 34.0])
    func rowsEqualDistanceOverCellHeight(cellHeight: Double) {
        var stepper = TerminalScrollStepper(rowHeight: cellHeight)
        #expect(stepper.consume(distance: cellHeight * 7 + 0.5, speed: 50) == 7)
        var exact = TerminalScrollStepper(rowHeight: cellHeight)
        #expect(exact.consume(distance: cellHeight * 3 - 0.5, speed: 50) == 2)
    }

    @Test("16pt 格子高 20:位移 100pt 捲 5 列(舊算法 18.4pt 一列會捲 5 列多、累積多出 8%)")
    func sixteenPointCellHeight() {
        var stepper = TerminalScrollStepper(rowHeight: 20)
        #expect(stepper.consume(distance: 100, speed: 50) == 5)
        #expect(stepper.consume(distance: 19, speed: 50) == 0)
    }

    @Test("慢速滑動逐行捲:累積滿一列才送出,餘數保留")
    func slowDragScrollsRowByRow() {
        var stepper = TerminalScrollStepper(rowHeight: 18)
        #expect(stepper.consume(distance: 10, speed: 50) == 0)
        #expect(stepper.consume(distance: 10, speed: 50) == 1)
        #expect(stepper.consume(distance: 16, speed: 50) == 1)
    }

    @Test("手指往下為正:往上捲;往上為負:往下捲")
    func signFollowsFingerDirection() {
        var stepper = TerminalScrollStepper(rowHeight: 18)
        #expect(stepper.consume(distance: -36, speed: 50) == -2)
    }

    @Test("快速滑動一次捲多行,比慢速多")
    func fastDragAcceleratesRows() {
        var slow = TerminalScrollStepper(rowHeight: 18)
        var fast = TerminalScrollStepper(rowHeight: 18)
        let slowRows = slow.consume(distance: 36, speed: 100)
        let fastRows = fast.consume(distance: 36, speed: 2000)
        #expect(slowRows == 2)
        #expect(fastRows > slowRows)
    }

    @Test("加速倍率有上限")
    func accelerationIsCapped() {
        #expect(TerminalScrollStepper.multiplier(forSpeed: 100_000) == TerminalScrollStepper.maxMultiplier)
        #expect(TerminalScrollStepper.multiplier(forSpeed: 0) == 1)
    }

    @Test("換方向時累加器歸零,立刻往新方向捲")
    func reversingClearsAccumulator() {
        var stepper = TerminalScrollStepper(rowHeight: 18)
        #expect(stepper.consume(distance: 17, speed: 50) == 0)
        #expect(stepper.consume(distance: -18, speed: 50) == -1)
    }

    @Test("放開速度低於 80 pt/s 不啟動慣性")
    func belowStartThresholdDoesNotStart() {
        #expect(TerminalScrollMomentum(releaseVelocity: 79, millisecondsSinceLastMove: 0) == nil)
        #expect(TerminalScrollMomentum(releaseVelocity: -79, millisecondsSinceLastMove: 0) == nil)
        #expect(TerminalScrollMomentum(releaseVelocity: 80, millisecondsSinceLastMove: 0) != nil)
    }

    @Test("手指停住再放開:不啟動慣性(停住前的速度不算);一路滑到放開才有", arguments: [
        (0.0, true), (99.0, true), (100.0, false), (300.0, false),
    ])
    func holdingStillBeforeReleaseDoesNotStart(millisecondsSinceLastMove: Double, starts: Bool) {
        let momentum = TerminalScrollMomentum(releaseVelocity: 1000, millisecondsSinceLastMove: millisecondsSinceLastMove)
        #expect((momentum != nil) == starts)
    }

    @Test("起始速度上限 4000 pt/s")
    func velocityIsClamped() {
        #expect(TerminalScrollMomentum(releaseVelocity: 9000, millisecondsSinceLastMove: 0)?.velocity == 4000)
        #expect(TerminalScrollMomentum(releaseVelocity: -9000, millisecondsSinceLastMove: 0)?.velocity == -4000)
    }

    @Test("每毫秒乘 0.998 衰減,位移與方向一致")
    func decaysPerMillisecond() throws {
        var momentum = try #require(TerminalScrollMomentum(releaseVelocity: 1000, millisecondsSinceLastMove: 0))
        let distance = momentum.advance(elapsedMilliseconds: 100)
        let expectedVelocity = 1000 * pow(0.998, 100.0)
        #expect(abs(momentum.velocity - expectedVelocity) < 0.001)
        #expect(distance > 0)
        #expect(distance < 100)
    }

    @Test("衰減到 20 pt/s 以下停止")
    func stopsBelowThreshold() throws {
        var momentum = try #require(TerminalScrollMomentum(releaseVelocity: 1000, millisecondsSinceLastMove: 0))
        _ = momentum.advance(elapsedMilliseconds: 100)
        #expect(momentum.isActive)
        _ = momentum.advance(elapsedMilliseconds: 3000)
        #expect(!momentum.isActive)
    }

    @Test("負速度的位移為負")
    func negativeVelocityMovesNegative() throws {
        var momentum = try #require(TerminalScrollMomentum(releaseVelocity: -1000, millisecondsSinceLastMove: 0))
        #expect(momentum.advance(elapsedMilliseconds: 16) < 0)
    }

    @Test("停止後不再產生位移")
    func stoppedProducesNoDistance() throws {
        var momentum = try #require(TerminalScrollMomentum(releaseVelocity: 100, millisecondsSinceLastMove: 0))
        momentum.stop()
        #expect(!momentum.isActive)
        #expect(momentum.advance(elapsedMilliseconds: 16) == 0)
    }
}
