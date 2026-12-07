import Testing
import PurrdrCore

/// frame `seq` 斷號偵測(#897):每條連線從 1 起算,斷號(跳號)代表漏了 frame。
@Suite("TerminalFrameSequence")
struct TerminalFrameSequenceTests {
    @Test func consecutiveFramesAreFine() {
        var tracker = TerminalFrameSequence()
        #expect(tracker.observe(1) == .ok)
        #expect(tracker.observe(2) == .ok)
        #expect(tracker.observe(3) == .ok)
    }

    @Test func skippedNumberReportsTheGap() {
        var tracker = TerminalFrameSequence()
        _ = tracker.observe(1)
        #expect(tracker.observe(3) == .gap(expected: 2, received: 3))
    }

    @Test func afterAGapTheNextConsecutiveFrameIsFine() {
        var tracker = TerminalFrameSequence()
        _ = tracker.observe(1)
        _ = tracker.observe(5)
        #expect(tracker.observe(6) == .ok)
    }

    @Test func firstFrameOfAConnectionIsTheBaseline() {
        var tracker = TerminalFrameSequence()
        #expect(tracker.observe(7) == .ok)
        #expect(tracker.observe(8) == .ok)
    }

    @Test func duplicateOrBackwardsIsNotAGap() {
        var tracker = TerminalFrameSequence()
        _ = tracker.observe(4)
        #expect(tracker.observe(4) == .ok)
        #expect(tracker.observe(2) == .ok)
    }

    @Test func resetStartsANewConnection() {
        var tracker = TerminalFrameSequence()
        _ = tracker.observe(9)
        tracker.reset()
        #expect(tracker.observe(1) == .ok)
    }
}
