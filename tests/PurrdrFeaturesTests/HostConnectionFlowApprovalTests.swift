import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 腳本化的配對與核准狀態查詢。待核准的回應照新規則補上主機亂數(`addsHostNonce` 為 false 時照原文回);`reveal` 是揭露的回應。
final class ApprovalHTTP: HostServiceHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [String]
    private(set) var statusPolls = 0
    private(set) var pairCount = 0
    private(set) var revokeCount = 0
    var failsToConnect = false
    private(set) var revokedTokens: [String] = []
    var presentation = TLSPresentation.trusted
    var hostKey: TLSKeyFingerprint?
    private(set) var pairPins: [TLSKeyFingerprint?] = []

    func presentedTLS(of url: URL) async -> TLSPresentation { lock.withLock { presentation } }

    func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try lock.withLock {
            if url.path() == "/v1/pair" { pairPins.append(tlsPin) }
            if let hostKey, let tlsPin, hostKey != tlsPin { throw HostServiceError.tlsKeyChanged }
        }
        return try await post(url, bearerToken: bearerToken, body: body)
    }

    func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try await get(url, bearerToken: bearerToken)
    }
    private let pairApproval: String?
    private let addsHostNonce: Bool
    private let reveal: String
    private let revokeStatus: Int
    /// 有值時配對請求被拒:HTTP 狀態與錯誤本文。
    private let pairRefusal: (status: Int, body: String)?
    /// 收到請求(主機已處理)之後擋住回應,直到測試放行;鍵是路徑。
    private let gates: [String: PollGate]
    private(set) var arrivals: [String] = []
    let host = PairingHostSide()

    /// 主機算出的驗證碼(在主機終端機要輸入的那一個);畫面要顯示同一個。
    var code: String? { host.verificationCode }

    init(
        pairApproval: String?, statuses: [String], addsHostNonce: Bool = true, reveal: String = HostConnectionFlowApprovalTests.pending,
        revokeStatus: Int = 204, gates: [String: PollGate] = [:], pairRefusal: (status: Int, body: String)? = nil
    ) {
        self.pairRefusal = pairRefusal
        self.revokeStatus = revokeStatus
        self.gates = gates
        self.statuses = statuses
        self.pairApproval = pairApproval
        self.addsHostNonce = addsHostNonce
        self.reveal = reveal
    }

    private func pairResponse(url: URL, body: Data?) -> HostServiceHTTPResponse {
        let count = lock.withLock { pairCount += 1; return pairCount }
        if let pairRefusal { return HostServiceHTTPResponse(status: pairRefusal.status, body: Data(pairRefusal.body.utf8)) }
        let nonce = host.begin(url: url, body: body)
        var paired: [String: Any] = ["device_id": "d1", "device_token": count == 1 ? "token-new" : "token-new-\(count)", "read_only": false]
        if let pairApproval, var approval = try? JSONSerialization.jsonObject(with: Data(pairApproval.utf8)) as? [String: Any] {
            if addsHostNonce { approval["host_nonce"] = nonce }
            paired["approval"] = approval
        }
        return PairingHostSide.json(paired)
    }

    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        if url.path() == "/v1/revoke" {
            lock.withLock {
                revokeCount += 1
                if let bearerToken { revokedTokens.append(bearerToken) }
            }
            guard revokeStatus != 204 else { return HostServiceHTTPResponse(status: 204, body: Data()) }
            return HostServiceHTTPResponse(
                status: revokeStatus, body: Data(#"{"type":"error","code":"device_pending_approval","message":"x"}"#.utf8))
        }
        if url.path() == "/v1/pair", lock.withLock({ failsToConnect }) {
            lock.withLock { pairCount += 1 }
            throw HostServiceError.unreachable
        }
        if url.path() == "/v1/pair/reveal" {
            host.reveal(body: body)
            await arrive(url)
            return HostServiceHTTPResponse(status: 200, body: Data(reveal.utf8))
        }
        let response = pairResponse(url: url, body: body)
        await arrive(url)
        return response
    }

    private func arrive(_ url: URL) async {
        lock.withLock { arrivals.append(url.path()) }
        await gates[url.path()]?.pass()
    }

    func hasReceived(_ path: String) -> Bool { lock.withLock { arrivals.contains(path) } }

    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        let next: String = lock.withLock {
            statusPolls += 1
            return statuses.count > 1 ? statuses.removeFirst() : statuses[0]  // index:exempt 狀態腳本至少一筆,removeFirst 只在多於一筆時
        }
        await arrive(url)
        if next == "throw" { throw HostServiceError.unreachable }
        if next == "401" {
            return HostServiceHTTPResponse(status: 401, body: Data(#"{"type":"error","code":"device_token_revoked","message":"x"}"#.utf8))
        }
        return HostServiceHTTPResponse(status: 200, body: Data(next.utf8))
    }
}

/// 新裝置核准(#904):配對後待核准的等待畫面、核准後自動進入、拒絕與過期的明確結果。
@MainActor
@Suite("新裝置核准:等待端")
struct HostConnectionFlowApprovalTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!
    static let draft = HostConnectionDraft(name: "Studio", connection: .https(address, pairingCode: "K7QM-2XPA"))
    nonisolated static let pending = #"{"status":"pending","verification_code":"482913","expires_at":"2026-12-06T10:10:00Z"}"#

    private func flow(_ http: ApprovalHTTP, sleep: @escaping Sleep) async -> HostConnectionFlow {
        let connection = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]).connection()
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(), pairing: HostServicePairing.untimed(http: http), deviceName: "iPhone"
        ) { _, _ in connection }
        return HostConnectionFlow(
            store: MemoryHostStore(), credentials: HostCredentials(), hostService: access, makeChannel: ChannelFactory().make, sleep: sleep)
    }

    nonisolated private static let poll = HostConnectionFlow.approvalPollInterval

    private func failedText(_ flow: HostConnectionFlow) -> String? {
        if case .failed(let message) = flow.phase { return message.text }
        return nil
    }

    @Test("配對後待核准:顯示驗證碼並等待;被核准就自動連上,不用再按任何東西")
    func waitsThenConnectsAfterApproval() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending, Self.pending, #"{"status":"approved"}"#])
        let gate = PollGate()
        let flow = await flow(http, sleep: { duration in
            if duration == Self.poll { await gate.pass() } else { try await suspendUntilCancelled() }
        })

        let testing = Task { await flow.test(Self.draft) }
        // 第一次查詢之前(輪詢的等待被擋住時)畫面是等待核准,並顯示驗證碼。
        try await pollWhile(interval: .milliseconds(5)) { http.code == nil || flow.phase != .awaitingApproval(code: http.code) }
        #expect(flow.phase == .awaitingApproval(code: http.code))
        let shown = flow.phase
        await gate.open()
        await testing.value

        #expect(shown == .awaitingApproval(code: http.code))
        #expect(http.statusPolls == 3)
        guard case .connected = flow.phase else {
            Issue.record("核准後沒有連上:\(flow.phase)")
            return
        }
    }

    @Test("沒有 approval(舊版主機服務):停止、不查狀態,請使用者更新主機服務")
    func missingApprovalStops() async {
        let http = ApprovalHTTP(pairApproval: nil, statuses: [#"{"status":"approved"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)

        await flow.test(Self.draft)

        #expect(http.statusPolls == 0)
        #expect(failedText(flow) == HostErrorText.message(for: HostPairingError.hostServiceOutdated))
        #expect(flow.failureDiagnosis?.steps.compactMap(\.command) == ["purrdr-host-service update", "purrdr pair --wait"])
    }

    @Test("被拒絕或過期後以同一個配對碼再試:不再顯示舊的驗證碼,重新配對", arguments: ["denied", "expired"])
    func retryAfterClosingDoesNotShowTheOldCode(status: String) async throws {
        let gate = PollGate()
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [#"{"status":"\#(status)"}"#])
        let polls = Mutex(0)
        let flow = await flow(http, sleep: { duration in
            guard duration == Self.poll else { return try await suspendUntilCancelled() }
            if polls.withLock({ $0 += 1; return $0 }) > 1 { await gate.pass() }
        })
        await flow.test(Self.draft)
        let old = try #require(http.code)

        let retry = Task { await flow.test(Self.draft) }
        try await pollWhile { if case .awaitingApproval = flow.phase { false } else { true } }

        #expect(http.pairCount == 2)
        #expect(flow.phase == .awaitingApproval(code: http.code))
        #expect(flow.phase != .awaitingApproval(code: old))
        await gate.open()
        await retry.value
    }

    @Test("被拒絕:說明沒有加入、要重新拿配對碼;不會連線")
    func denied() async {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending, #"{"status":"denied"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)

        await flow.test(Self.draft)

        #expect(failedText(flow) == DeviceApprovalFlowError.denied.message)
    }

    @Test("過期:說明沒有人在時間內核准")
    func expired() async {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [#"{"status":"expired"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)

        await flow.test(Self.draft)

        #expect(failedText(flow) == DeviceApprovalFlowError.expired.message)
    }

    @Test("查詢暫時失敗(連不上)不算結果,繼續等到有結果")
    func transientPollFailureKeepsWaiting() async {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: ["throw", "throw", #"{"status":"approved"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)

        await flow.test(Self.draft)

        #expect(http.statusPolls == 3)
        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
    }

    @Test("等待時權杖被主機撤銷(401):說明裝置被移除")
    func revokedWhileWaiting() async {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: ["401"])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)

        await flow.test(Self.draft)

        #expect(failedText(flow) == DeviceApprovalFlowError.revoked.message)
    }

    @Test("等待中取消:停止查詢、回到編輯,不出現失敗")
    func cancelStopsWaiting() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending])
        // 輪詢的等待永遠不結束,直到取消。
        let flow = await flow(http, sleep: RecordingSleeper().sleep)

        let testing = Task { await flow.test(Self.draft) }
        try await pollWhile(interval: .milliseconds(5)) { http.code == nil || flow.phase != .awaitingApproval(code: http.code) }
        #expect(flow.phase == .awaitingApproval(code: http.code))
        flow.cancelTest()
        testing.cancel()
        await testing.value

        #expect(flow.phase == .editing)
        #expect(http.statusPolls == 0)
    }
}

extension HostConnectionFlowApprovalTests {
    private static let sentinelToken = "sentinel"

    /// 撤銷是不等待結果的背景請求,「沒有(多的)撤銷」不能靠固定等待證明(慢於等待就恆真)。
    /// 改在離開之後再排一個哨兵撤銷、等它到達:同一個背景池先排先跑,哨兵到了之前排的撤銷(若有)也已經送出,再斷言。
    private func expectRevoked(_ tokens: [String], _ http: ApprovalHTTP) async throws {
        try await pollWhile { http.revokeCount < tokens.count }
        let sentinel = Task {
            _ = try? await http.post(URL(string: "https://host.test/v1/revoke")!, bearerToken: Self.sentinelToken, body: nil)
        }
        await sentinel.value
        #expect(http.revokedTokens == tokens + [Self.sentinelToken])
    }

    private func expectOnlySentinelRevoke(_ http: ApprovalHTTP) async throws { try await expectRevoked([], http) }

    private func startWaiting(_ flow: HostConnectionFlow, _ http: ApprovalHTTP) async throws -> Task<Void, Never> {
        let testing = Task { await flow.test(Self.draft) }
        try await pollWhile(interval: .milliseconds(5)) { http.code == nil || flow.phase != .awaitingApproval(code: http.code) }
        #expect(flow.phase == .awaitingApproval(code: http.code))
        return testing
    }

    @Test("還在等核准時取消:請主機作廢這把待核准的權杖;主機拒絕就算了,主機忙才再試一次;不提示、不重新配對", arguments: [(204, 1), (401, 1), (500, 2)])
    func cancelWhilePendingRevokesOnce(revokeStatus: Int, sends: Int) async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending], revokeStatus: revokeStatus)
        let flow = await flow(http, sleep: RecordingSleeper().sleep)
        let testing = try await startWaiting(flow, http)

        flow.cancelTest()
        testing.cancel()
        await testing.value
        flow.discardUnsavedPairing()

        try await expectRevoked(Array(repeating: "token-new", count: sends), http)
        #expect(flow.phase == .editing)
        #expect(http.pairCount == 1)
    }

    @Test("還在配對或等揭露時取消:回應到了也不顯示驗證碼,權杖請主機作廢一次", arguments: ["/v1/pair", "/v1/pair/reveal"])
    func cancelBeforeTheCodeIsShown(path: String) async throws {
        let gate = PollGate()
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending], gates: [path: gate])
        let flow = await flow(http, sleep: RecordingSleeper().sleep)
        let testing = Task { await flow.test(Self.draft) }
        try await pollWhile(interval: .milliseconds(5)) { !http.hasReceived(path) }

        flow.cancelTest()
        flow.discardUnsavedPairing()
        await gate.open()
        await testing.value

        try await expectRevoked(["token-new"], http)
        #expect(flow.phase == .editing)
        #expect(http.statusPolls == 0)
        #expect(http.pairCount == 1)
    }

    @Test("取消時核准剛好完成:不連線、不存,權杖只撤銷一次")
    func approvalArrivingAfterCancelIsRevoked() async throws {
        let gate = PollGate()
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [#"{"status":"approved"}"#], gates: ["/v1/pair/status": gate])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)
        let testing = Task { await flow.test(Self.draft) }
        try await pollWhile(interval: .milliseconds(5)) { !http.hasReceived("/v1/pair/status") }

        flow.cancelTest()
        flow.discardUnsavedPairing()
        await gate.open()
        await testing.value

        try await expectRevoked(["token-new"], http)
        #expect(flow.phase == .editing)
        #expect(!flow.canSave(Self.draft))
    }

    @Test("等核准時換了位址重新配對:先前那把待核准的權杖請主機作廢")
    func pairingAnotherAddressRevokesThePendingToken() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending])
        let flow = await flow(http, sleep: RecordingSleeper().sleep)
        let first = try await startWaiting(flow, http)
        let other = HostConnectionDraft(
            name: "Box", connection: .https(HostServiceAddress("box.tail1234.ts.net")!, pairingCode: "K7QM-2XPB"))

        let second = Task { await flow.test(other) }
        try await pollWhile { http.pairCount < 2 }

        try await expectRevoked(["token-new"], http)
        flow.cancelTest()
        first.cancel()
        second.cancel()
        await first.value
        await second.value
        try await pollWhile { http.revokeCount < 3 }
        #expect(http.revokedTokens.filter { $0 != Self.sentinelToken } == ["token-new", "token-new-2"])
    }

    @Test("揭露時主機不照規則回:停止並請主機作廢權杖,不重新配對")
    func stoppedAtRevealRevokes() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending], reveal: #"{"status":"approved"}"#)
        let flow = await flow(http, sleep: RecordingSleeper().sleep)

        await flow.test(Self.draft)
        flow.discardUnsavedPairing()

        try await expectRevoked(["token-new"], http)
        #expect(failedText(flow) == HostErrorText.message(for: HostPairingError.stopped))
        #expect(flow.failureNeedsNewCode, "主機收過的碼不能給「再試一次」")
        #expect(http.pairCount == 1)
    }

    @Test("位址算不出標準形式:配對碼沒有送出,不要求換新碼")
    func unbindableAddressKeepsTheCode() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending])
        let flow = await flow(http, sleep: RecordingSleeper().sleep)
        let local = try #require(HostServiceAddress("http://127.0.0.1:47820"))

        await flow.test(HostConnectionDraft(name: "Box", connection: .https(local, pairingCode: "K7QM-2XPA")))

        #expect(failedText(flow) == HostErrorText.message(for: HostPairingError.addressNotSupported, connection: .https))
        #expect(!flow.failureNeedsNewCode)
        #expect(http.pairCount == 0)
    }

    @Test("配對回應驗證失敗(沒有主機亂數、已核准、沒有核准資訊)而停止:請主機作廢拿到的權杖,不重新配對", arguments: [
        HostConnectionFlowApprovalTests.pending, #"{"status":"approved"}"#, nil,
    ])
    func stoppedAtPairRevokes(approval: String?) async throws {
        let http = ApprovalHTTP(pairApproval: approval, statuses: [Self.pending], addsHostNonce: false)
        let flow = await flow(http, sleep: RecordingSleeper().sleep)

        await flow.test(Self.draft)
        flow.discardUnsavedPairing()

        try await expectRevoked(["token-new"], http)
        #expect(failedText(flow) == HostErrorText.message(for: HostPairingError.hostServiceOutdated))
        #expect(http.pairCount == 1)
    }

    @Test("配對請求還沒回來就中斷(工作被取消或期限到):回應晚到時請主機作廢權杖")
    func responseAfterInterruptionIsRevoked() async throws {
        let gate = PollGate()
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending], gates: ["/v1/pair": gate])
        let flow = await flow(http, sleep: RecordingSleeper().sleep)
        let testing = Task { await flow.test(Self.draft) }
        try await pollWhile(interval: .milliseconds(5)) { !http.hasReceived("/v1/pair") }

        testing.cancel()
        await testing.value
        await gate.open()

        try await expectRevoked(["token-new"], http)
        #expect(http.pairCount == 1)
    }

    @Test("等核准等到期限:當作過期,同時請主機作廢權杖")
    func waitingUntilTheLimitRevokes() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)

        await flow.test(Self.draft)

        try await expectRevoked(["token-new"], http)
        #expect(failedText(flow) == DeviceApprovalFlowError.expired.message)
    }

    @Test("拒絕或過期後離開:權杖主機已作廢,不再送撤銷")
    func leavingAfterDenialDoesNotRevoke() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [#"{"status":"denied"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)
        await flow.test(Self.draft)

        flow.discardUnsavedPairing()
        try await expectOnlySentinelRevoke(http)
    }

    @Test("已核准但沒儲存就離開:照舊請主機撤銷這把權杖")
    func leavingAfterApprovalStillRevokes() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [#"{"status":"approved"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)
        await flow.test(Self.draft)

        flow.discardUnsavedPairing()
        try await pollWhile { http.revokeCount < 1 }

        #expect(http.revokeCount == 1)
        #expect(http.revokedTokens == ["token-new"])
    }
}

/// 擋住輪詢的等待,直到測試放行(之後不再擋)。
actor PollGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func pass() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
