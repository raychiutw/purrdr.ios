import Foundation
import PurrdrCore
import Synchronization
import Testing

/// 推播對帳器(#760):期望狀態進、請求出;失敗下一輪補上;離線撤銷不遺失;活動權杖同一輪。
@Suite("推播對帳器")
struct PushReconcilerTests {
    static let nameOnly = PushHostProfile(name: "書房", icon: nil)

    @Test("沒註冊過的配對:帶權杖、種類、名稱註冊")
    func registersUnregisteredPairing() {
        let desired = PushDesiredState(
            deviceToken: "aa", pairings: [PushDesiredPairing(keyHash: "k1", kinds: [.blocked], profile: Self.nameOnly)])
        let requests = PushReconciler.plan(desired: desired, observed: PushObservedState())
        #expect(requests == [.register(keyHash: "k1", deviceToken: "aa", kinds: [.blocked], profile: Self.nameOnly)])
    }

    @Test("已用同一個權杖註冊且名稱一致:不送")
    func idleWhenInSync() {
        let desired = PushDesiredState(deviceToken: "aa", pairings: [PushDesiredPairing(keyHash: "k1", profile: Self.nameOnly)])
        let observed = PushObservedState(registeredTokens: ["k1": "aa"], backendProfiles: ["k1": Self.nameOnly])
        #expect(PushReconciler.plan(desired: desired, observed: observed).isEmpty)
    }

    @Test("權杖輪替:重新註冊")
    func reregistersWhenTokenRotates() {
        let desired = PushDesiredState(deviceToken: "bb", pairings: [PushDesiredPairing(keyHash: "k1")])
        let observed = PushObservedState(registeredTokens: ["k1": "aa"])
        #expect(PushReconciler.plan(desired: desired, observed: observed) == [.register(keyHash: "k1", deviceToken: "bb", kinds: nil, profile: nil)])
    }

    @Test("拿不到裝置權杖:不註冊也不補名")
    func noTokenMeansNoRegistrationOrRename() {
        let desired = PushDesiredState(deviceToken: nil, pairings: [PushDesiredPairing(keyHash: "k1", profile: Self.nameOnly)])
        let observed = PushObservedState(registeredTokens: ["k1": "aa"])
        #expect(PushReconciler.plan(desired: desired, observed: observed).isEmpty)
    }

    @Test("已註冊但後台名稱不同或不知道:補名")
    func renamesWhenBackendDiffers() {
        let desired = PushDesiredState(deviceToken: "aa", pairings: [PushDesiredPairing(keyHash: "k1", profile: Self.nameOnly)])
        let stale = PushObservedState(registeredTokens: ["k1": "aa"], backendProfiles: ["k1": PushHostProfile(name: "舊名", icon: nil)])
        let unknown = PushObservedState(registeredTokens: ["k1": "aa"])
        let expected: [PushRequest] = [.updateProfile(keyHash: "k1", profile: Self.nameOnly)]
        #expect(PushReconciler.plan(desired: desired, observed: stale) == expected)
        #expect(PushReconciler.plan(desired: desired, observed: unknown) == expected)
    }

    @Test("沒有名稱可送:不補名")
    func noProfileNoRename() {
        let desired = PushDesiredState(deviceToken: "aa", pairings: [PushDesiredPairing(keyHash: "k1")])
        let observed = PushObservedState(registeredTokens: ["k1": "aa"])
        #expect(PushReconciler.plan(desired: desired, observed: observed).isEmpty)
    }

    @Test("撤銷排在最前、去重,且被撤銷的配對這輪不註冊")
    func revocationsFirstAndSuppressRegistration() {
        let desired = PushDesiredState(
            deviceToken: "aa", pairings: [PushDesiredPairing(keyHash: "k1"), PushDesiredPairing(keyHash: "k2")],
            revocations: ["k1", "k9", "k9"])
        let requests = PushReconciler.plan(desired: desired, observed: PushObservedState())
        #expect(requests == [
            .revoke(keyHash: "k1"), .revoke(keyHash: "k9"),
            .register(keyHash: "k2", deviceToken: "aa", kinds: nil, profile: nil),
        ])
    }

    @Test("活動權杖:新的才送,一樣或沒有就不送")
    func activityTokenGoesThroughSameRound() {
        let fresh = PushDesiredState(deviceToken: nil, activityToken: "act1")
        #expect(PushReconciler.plan(desired: fresh, observed: PushObservedState()) == [.registerActivityToken("act1")])
        let known = PushObservedState(registeredActivityToken: "act1")
        #expect(PushReconciler.plan(desired: fresh, observed: known).isEmpty)
        #expect(PushReconciler.plan(desired: PushDesiredState(deviceToken: nil), observed: PushObservedState()).isEmpty)
    }

    @Test("一個請求失敗不擋其他;失敗的下一輪補上")
    func failedRequestIsRetriedNextRound() async {
        let desired = PushDesiredState(
            deviceToken: "aa", pairings: [PushDesiredPairing(keyHash: "k1"), PushDesiredPairing(keyHash: "k2")])
        let firstRound = await PushReconciler.run(desired: desired, observed: PushObservedState()) { request in
            if case .register(let keyHash, _, _, _) = request, keyHash == "k1" { throw BackendError.unreachable }
        }
        #expect(firstRound.failed == [.register(keyHash: "k1", deviceToken: "aa", kinds: nil, profile: nil)])
        #expect(firstRound.applied == [.register(keyHash: "k2", deviceToken: "aa", kinds: nil, profile: nil)])
        #expect(!firstRound.signedOut)

        let observedAfterFirst = firstRound.applied.reduce(PushObservedState()) { $0.applying($1) }
        let retried = PushReconciler.plan(desired: desired, observed: observedAfterFirst)
        #expect(retried == [.register(keyHash: "k1", deviceToken: "aa", kinds: nil, profile: nil)])
    }

    @Test("離線撤銷不遺失:失敗的撤銷下一輪還在,成功後才算完成")
    func offlineRevocationSurvives() async {
        let desired = PushDesiredState(deviceToken: nil, revocations: ["k1"])
        let offline = await PushReconciler.run(desired: desired, observed: PushObservedState()) { _ in throw BackendError.unreachable }
        #expect(offline.failed == [.revoke(keyHash: "k1")])
        #expect(PushReconciler.plan(desired: desired, observed: PushObservedState()) == [.revoke(keyHash: "k1")])
        let online = await PushReconciler.run(desired: desired, observed: PushObservedState()) { _ in }
        #expect(online.applied == [.revoke(keyHash: "k1")])
    }

    @Test("登入失效:這一輪停下,之後的請求不送")
    func signedOutStopsTheRound() async {
        let desired = PushDesiredState(deviceToken: "aa", pairings: [PushDesiredPairing(keyHash: "k1")], revocations: ["k9"])
        let sent = Mutex<[PushRequest]>([])
        let result = await PushReconciler.run(desired: desired, observed: PushObservedState()) { request in
            sent.withLock { $0.append(request) }
            throw BackendError.signedOut
        }
        #expect(result.signedOut)
        #expect(sent.withLock { $0 } == [.revoke(keyHash: "k9")])
        #expect(result.applied.isEmpty)
    }

    @Test("成功後的已知狀態:註冊記權杖與名稱、補名記名稱、活動權杖記下、撤銷清掉")
    func applyingRecordsSuccess() {
        var observed = PushObservedState()
        observed = observed.applying(.register(keyHash: "k1", deviceToken: "aa", kinds: nil, profile: Self.nameOnly))
        #expect(observed.registeredTokens == ["k1": "aa"])
        #expect(observed.backendProfiles["k1"] == Self.nameOnly)
        observed = observed.applying(.updateProfile(keyHash: "k1", profile: PushHostProfile(name: "新", icon: nil)))
        #expect(observed.backendProfiles["k1"]?.name == "新")
        observed = observed.applying(.registerActivityToken("act1"))
        #expect(observed.registeredActivityToken == "act1")
        observed = observed.applying(.revoke(keyHash: "k1"))
        #expect(observed.registeredTokens["k1"] == nil)
        #expect(observed.backendProfiles["k1"] == nil)
    }

    @MainActor
    @Test("送出的閉包可以改 MainActor 的狀態")
    func sendClosureMayTouchMainActorState() async {
        var sent: [PushRequest] = []
        let desired = PushDesiredState(deviceToken: nil, revocations: ["k1"])
        _ = await PushReconciler.run(desired: desired, observed: PushObservedState()) { request in
            sent.append(request)
        }
        #expect(sent == [.revoke(keyHash: "k1")])
    }

    @Test("登入失效後不再送任何請求(包含後面的註冊與活動權杖)")
    func signedOutSendsNothingAfterwards() async {
        let desired = PushDesiredState(
            deviceToken: "aa", pairings: [PushDesiredPairing(keyHash: "k1")], revocations: ["k8", "k9"], activityToken: "act1")
        let sent = Mutex<[PushRequest]>([])
        let result = await PushReconciler.run(desired: desired, observed: PushObservedState()) { request in
            sent.withLock { $0.append(request) }
            throw BackendError.signedOut
        }
        #expect(sent.withLock { $0.count } == 1)
        #expect(result.failed.isEmpty)
    }
}
