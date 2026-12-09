import Foundation
import PurrdrCore
import Testing

/// 即時動態清單的對帳(#1228、ADR-0032):使用者選的清單和活動權杖同一輪送給後台;沒變不重送;
/// 後台移除權杖會連清單一起清掉,所以之後要補送。
@Suite("即時動態清單的對帳")
struct LiveActivityListReconcileTests {
    static let a = PushActivityListItem(pairing: "k1", agentId: "w1:p1")
    static let b = PushActivityListItem(pairing: "k2", agentId: "w2:p1")

    @Test("還沒送過(或本次啟動後第一輪):送出清單")
    func sendsWhenNeverSent() {
        let desired = PushDesiredState(deviceToken: nil, activityList: [Self.a, Self.b])
        #expect(PushReconciler.plan(desired: desired, observed: PushObservedState()) == [.setActivityList([Self.a, Self.b])])
    }

    @Test("空清單也要送(沒選任何聊天 = 不顯示卡片,不是不管)")
    func emptyListIsStillSent() {
        let desired = PushDesiredState(deviceToken: nil, activityList: [])
        #expect(PushReconciler.plan(desired: desired, observed: PushObservedState()) == [.setActivityList([])])
    }

    @Test("後台記的和期望一樣:不重送;順序不同算不同")
    func skipsWhenSame() {
        let observed = PushObservedState(registeredActivityList: [Self.a, Self.b])
        #expect(PushReconciler.plan(desired: PushDesiredState(deviceToken: nil, activityList: [Self.a, Self.b]), observed: observed).isEmpty)
        #expect(PushReconciler.plan(desired: PushDesiredState(deviceToken: nil, activityList: [Self.b, Self.a]), observed: observed) == [.setActivityList([Self.b, Self.a])])
    }

    @Test("沒有期望清單(nil:舊後台、登出):什麼都不送")
    func nilListMeansNothing() {
        #expect(PushReconciler.plan(desired: PushDesiredState(deviceToken: nil), observed: PushObservedState()).isEmpty)
    }

    @Test("清單排在活動權杖之後")
    func listComesAfterToken() {
        let desired = PushDesiredState(deviceToken: nil, activityToken: "act", activityList: [Self.a])
        #expect(PushReconciler.plan(desired: desired, observed: PushObservedState()) == [.registerActivityToken("act"), .setActivityList([Self.a])])
    }

    @Test("後台移除活動權杖會連清單清掉:套用後視為沒送過,下一輪補送")
    func removingTokenForgetsList() {
        let observed = PushObservedState(registeredActivityToken: "act", registeredActivityList: [Self.a])
        let after = observed.applying(.removeActivityToken)
        #expect(after.registeredActivityList == nil)
        let desired = PushDesiredState(deviceToken: nil, activityToken: "act2", activityList: [Self.a])
        #expect(PushReconciler.plan(desired: desired, observed: after) == [.registerActivityToken("act2"), .setActivityList([Self.a])])
    }

    @Test("送成功才記下")
    func appliesRemembersList() {
        #expect(PushObservedState().applying(.setActivityList([Self.a])).registeredActivityList == [Self.a])
    }
}
