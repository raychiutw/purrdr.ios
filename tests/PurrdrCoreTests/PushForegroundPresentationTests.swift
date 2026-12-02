import Foundation
import PurrdrNotificationContent
import Testing

@Suite("前景推播顯示規則")
struct PushForegroundPresentationTests {
    @Test("測試通知在前景要顯示橫幅、聲音與通知中心")
    func testNotificationIsShown() {
        let presentation = PushForegroundPresentation(userInfo: ["pairing": "hash-studio", "event": "test"])
        #expect(presentation == .bannerSoundList)
    }

    @Test("需要你與其他種類在前景維持不顯示", arguments: [
        ["pairing": "hash-studio", "pane": "w1:p1"],
        ["pairing": "hash-studio", "event": "daily_limit_reached"],
        ["pairing": "hash-studio", "event": "usage_alert", "agent": "Claude"],
        ["pairing": "hash-studio", "event": "host_offline"],
        ["pairing": "hash-studio", "event": "Test"],
        ["pairing": "hash-studio", "event": ""],
    ])
    func otherKindsStayHidden(userInfo: [String: String]) {
        #expect(PushForegroundPresentation(userInfo: userInfo) == .hidden)
    }

    @Test("沒有 payload 或 event 不是字串:不顯示")
    func malformedPayloadStaysHidden() {
        #expect(PushForegroundPresentation(userInfo: [:]) == .hidden)
        #expect(PushForegroundPresentation(userInfo: ["event": 1]) == .hidden)
    }
}
