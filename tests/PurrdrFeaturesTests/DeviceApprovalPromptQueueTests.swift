import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import SwiftUI
import Testing

/// 新裝置核准提示經打斷仲裁:「稍後」只記被關掉的那一筆,不影響下一筆;點通知叫回那台主機的。
@Suite("新裝置核准提示的排隊")
@MainActor
struct DeviceApprovalPromptQueueTests {
    static let studio = HostSelection.host(UUID(uuidString: "DE300000-0000-4000-8000-0000000000A1")!)
    static let box = HostSelection.host(UUID(uuidString: "DE300000-0000-4000-8000-0000000000A2")!)

    static func request(_ host: HostSelection, _ id: String) -> AppInterruptionID {
        .deviceApproval(DeviceApprovalPromptKey(host: host, requestID: id))
    }

    static func show(_ center: InterruptionCenter, requests: [AppInterruptionID], ended: [HostSelection] = []) {
        let desired = requests.map { ($0, content(.expiringAnswer)) } + ended.map { (AppInterruptionID.deviceApprovalEnded($0), content(.notice)) }
        center.reconcile(desired, owned: \.isDeviceApproval)
    }

    static func content(_ kind: InterruptionPriority, dismissed: @escaping @MainActor () -> Void = {}) -> InterruptionContent {
        InterruptionContent(kind: kind, summary: "", view: { AnyView(EmptyView()) }, dismissed: dismissed)
    }

    @Test("沒有稍後的請求:先到的先出現")
    func firstInLineComesFirst() {
        let center = InterruptionCenter()
        Self.show(center, requests: [Self.request(Self.studio, "a"), Self.request(Self.studio, "b")])
        #expect(center.presented == Self.request(Self.studio, "a"))
    }

    @Test("稍後 a:下一次換 b;a 不會再跳出來")
    func postponedIsSkipped() throws {
        let center = InterruptionCenter()
        let all = [Self.request(Self.studio, "a"), Self.request(Self.studio, "b")]
        Self.show(center, requests: all)
        try center.postpone(all.element(at: 0))
        Self.show(center, requests: all)
        #expect(try center.presented == all.element(at: 1))
    }

    @Test("a 被核准而離開清單後再收起畫面:只記 a,不會把接著出現的 b 當成稍後")
    func dismissingTheGoneOneDoesNotAffectTheNext() {
        let center = InterruptionCenter()
        let a = Self.request(Self.studio, "a"), b = Self.request(Self.studio, "b")
        Self.show(center, requests: [a, b])
        Self.show(center, requests: [b])
        center.dismissedByUser(a, from: nil)
        #expect(center.presented == b)
    }

    @Test("使用者下滑收起呈現中的:交給它自己的收起動作")
    func swipeDismissRunsItsOwnAction() {
        let center = InterruptionCenter()
        var dismissed: [String] = []
        let a = Self.request(Self.studio, "a")
        center.reconcile([(a, Self.content(.expiringAnswer) { dismissed.append("a"); center.postpone(a) })], owned: \.isDeviceApproval)
        center.dismissedByUser(a, from: nil)
        #expect(dismissed == ["a"])
        #expect(center.presented == nil)
    }

    @Test("收起的回報晚到、那一筆已不是呈現中的:不動作")
    func lateDismissOfNonPresentedIsIgnored() {
        let center = InterruptionCenter()
        var dismissed = 0
        let a = Self.request(Self.studio, "a"), b = Self.request(Self.studio, "b")
        center.reconcile([(a, Self.content(.expiringAnswer) { dismissed += 1 }), (b, Self.content(.expiringAnswer))], owned: \.isDeviceApproval)
        center.open(b)
        center.dismissedByUser(a, from: nil)
        #expect(dismissed == 0)
        #expect(center.presented == b)
    }

    @Test("不同主機的同名請求識別碼互不影響")
    func sameRequestIDOnAnotherHostIsDistinct() throws {
        let center = InterruptionCenter()
        let all = [Self.request(Self.studio, "a"), Self.request(Self.box, "a")]
        Self.show(center, requests: all)
        try center.postpone(all.element(at: 0))
        #expect(try center.presented == all.element(at: 1))
    }

    @Test("全部都稍後:沒有要跳出的,也不在等待")
    func allPostponed() {
        let center = InterruptionCenter()
        let a = Self.request(Self.studio, "a")
        Self.show(center, requests: [a])
        center.postpone(a)
        Self.show(center, requests: [a])
        #expect(center.presented == nil)
        #expect(center.waiting.isEmpty)
    }

    @Test("點了某台主機的核准通知(#1016):只有那台稍後過的請求重新出現,另一台的不動")
    func reopenOnlyAffectsTappedHost() {
        let center = InterruptionCenter()
        let a = Self.request(Self.studio, "a"), b = Self.request(Self.box, "b")
        Self.show(center, requests: [a, b])
        center.postpone(a)
        center.postpone(b)
        #expect(center.presented == nil)
        center.recallDeviceApprovals(host: Self.studio)
        #expect(center.presented == a)
        center.postpone(a)
        #expect(center.presented == nil)
    }

    @Test("離線而暫時從清單消失、連回後再出現:稍後過的仍不跳出")
    func postponedStaysPostponedAcrossReconnect() {
        let center = InterruptionCenter()
        let a = Self.request(Self.studio, "a")
        Self.show(center, requests: [a])
        center.postpone(a)
        Self.show(center, requests: [])
        Self.show(center, requests: [a])
        #expect(center.presented == nil)
    }

    @Test("請求結束的說明與請求同時在:會過期的請求先,說明接著")
    func endedNoticeAfterRequests() {
        let center = InterruptionCenter()
        let b = Self.request(Self.studio, "b")
        Self.show(center, requests: [b], ended: [Self.studio])
        #expect(center.presented == b)
        Self.show(center, requests: [], ended: [Self.studio])
        #expect(center.presented == .deviceApprovalEnded(Self.studio))
    }

    @Test("對帳只動自己的:別的主人送出的打斷不被撤回")
    func reconcileOnlyTouchesOwned() {
        let center = InterruptionCenter()
        let other = AppInterruptionID.deviceApprovalEnded(Self.box)
        center.submit(other, content: Self.content(.notice))
        center.reconcile([], owned: { if case .deviceApproval = $0 { true } else { false } })
        #expect(center.presented == other)
    }
}
