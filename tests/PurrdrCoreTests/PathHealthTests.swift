import Foundation
import PurrdrCore
import Testing

/// 單組連線方式的撥號判斷(spec #1494、#1495):三種狀態(從沒連上、連上、接回中)× 四種事件。
@Suite("撥號判斷(PathHealth)")
struct PathHealthTests {
    enum Start: String, CaseIterable, Sendable { case neverConnected, connected, reconnecting }

    func health(_ start: Start) -> PathHealth {
        var h = PathHealth()
        switch start {
        case .neverConnected: break
        case .connected: _ = h.note(.connected)
        case .reconnecting:
            _ = h.note(.connected)
            _ = h.note(.dropped)
        }
        return h
    }

    @Test("connected:任何狀態都是 up")
    func connectedIsUp() {
        for start in Start.allCases {
            var h = health(start)
            #expect(h.note(.connected) == .up, "\(start)")
        }
    }

    @Test("dialStalled:只有從沒連上過才是 down;連上與接回中忽略")
    func stalled() {
        var never = health(.neverConnected)
        #expect(never.note(.dialStalled) == .down)
        var connected = health(.connected)
        #expect(connected.note(.dialStalled) == nil)
        var reconnecting = health(.reconnecting)
        #expect(reconnecting.note(.dialStalled) == nil)
    }

    @Test("dropped:連上過才進接回中;從沒連上過沒有結論")
    func dropped() {
        var never = health(.neverConnected)
        #expect(never.note(.dropped) == nil)
        // 沒進接回中:之後 stalled 仍是 down。
        #expect(never.note(.dialStalled) == .down)
        var connected = health(.connected)
        #expect(connected.note(.dropped) == nil)
        #expect(connected.note(.dialStalled) == nil, "已進接回中,卡住不算")
    }

    @Test("dialFailed(unreachable):連續 2 次才 down,三種狀態一致;connected 歸零")
    func unreachableTwice() {
        for start in Start.allCases {
            var h = health(start)
            #expect(h.note(.dialFailed(.unreachable)) == nil, "\(start) 第 1 次")
            #expect(h.note(.dialFailed(.unreachable)) == .down, "\(start) 第 2 次")
            // down 之後次數歸零,不會立刻又 down。
            #expect(h.note(.dialFailed(.unreachable)) == nil, "\(start) 重算")
        }
        var h = health(.neverConnected)
        _ = h.note(.dialFailed(.unreachable))
        _ = h.note(.connected)
        #expect(h.note(.dialFailed(.unreachable)) == nil, "連上後歸零")
    }

    @Test("接回中:掉線重新歸零,上一輪的失敗次數不帶過去")
    func droppedResetsCount() {
        var h = health(.connected)
        _ = h.note(.dialFailed(.unreachable))
        _ = h.note(.dropped)
        #expect(h.note(.dialFailed(.unreachable)) == nil)
        #expect(h.note(.dialFailed(.unreachable)) == .down)
    }

    @Test("其他失敗:身分不符、要配對、中繼額度是 unusable(不等次數);要使用者處理的不下結論也不計次")
    func otherFailures() {
        for start in Start.allCases {
            var h = health(start)
            #expect(h.note(.dialFailed(.identityMismatch)) == .unusable(.identityMismatch))
            #expect(h.note(.dialFailed(.needsPairing)) == .unusable(.needsPairing))
            #expect(h.note(.dialFailed(.relayLimit(retryAfter: .seconds(60)))) == .unusable(.relayLimit(retryAfter: .seconds(60))))
            _ = h.note(.dialFailed(.unreachable))
            #expect(h.note(.dialFailed(.actionRequired)) == nil, "不計次")
            #expect(h.note(.dialFailed(.unreachable)) == .down, "actionRequired 沒有打斷計次")
        }
    }
}
