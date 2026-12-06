import PurrdrFeatures
import Testing

/// `request_skipped_disabled` 只在狀態轉換時記一次(#988)。
@Suite("即時動態:被擋下的診斷只記轉換")
struct LiveActivitySkipLogGateTests {
    @Test("連續被擋下只記第一次")
    func recordsOnlyFirstConsecutiveSkip() {
        var gate = LiveActivitySkipLogGate()
        let first = gate.shouldRecordSkip()
        let second = gate.shouldRecordSkip()
        let third = gate.shouldRecordSkip()
        #expect(first)
        #expect(!second)
        #expect(!third)
    }

    @Test("中間更新或開成功過(reset)之後再被擋下,重新記一次")
    func recordsAgainAfterReset() {
        var gate = LiveActivitySkipLogGate()
        let first = gate.shouldRecordSkip()
        gate.reset()
        let afterReset = gate.shouldRecordSkip()
        let repeated = gate.shouldRecordSkip()
        #expect(first)
        #expect(afterReset)
        #expect(!repeated)
    }
}
