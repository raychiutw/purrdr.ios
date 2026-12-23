import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 腳本化的配對與核准狀態查詢。
final class ApprovalHTTP: HostServiceHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [String]
    private(set) var statusPolls = 0
    private(set) var revokeCount = 0
    private(set) var pairCount = 0
    var failsToConnect = false
    private(set) var revokedTokens: [String] = []
    let pairBody: String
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

    init(pairApproval: String?, statuses: [String]) {
        self.statuses = statuses
        let approval = pairApproval.map { #","approval":\#($0)"# } ?? ""
        pairBody = #"{"device_id":"d1","device_token":"token-new","read_only":false\#(approval)}"#
    }

    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        if url.path() == "/v1/revoke" {
            lock.withLock {
                revokeCount += 1
                if let bearerToken { revokedTokens.append(bearerToken) }
            }
            return HostServiceHTTPResponse(status: 204, body: Data())
        }
        if lock.withLock({ pairCount += 1; return failsToConnect }) { throw HostServiceError.unreachable }
        return HostServiceHTTPResponse(status: 200, body: Data(pairBody.utf8))
    }

    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        let next: String = lock.withLock {
            statusPolls += 1
            return statuses.count > 1 ? statuses.removeFirst() : statuses[0]
        }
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
    static let pending = #"{"status":"pending","verification_code":"482913","expires_at":"2026-12-06T10:10:00Z"}"#

    private func flow(_ http: ApprovalHTTP, sleep: @escaping Sleep) async -> HostConnectionFlow {
        let connection = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]).connection()
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(), pairing: HostServicePairing(http: http), deviceName: "iPhone"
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
        await pollWhile(interval: .milliseconds(5)) { flow.phase != .awaitingApproval(code: "482913") }
        #expect(flow.phase == .awaitingApproval(code: "482913"))
        let shown = flow.phase
        await gate.open()
        await testing.value

        #expect(shown == .awaitingApproval(code: "482913"))
        #expect(http.statusPolls == 3)
        guard case .connected = flow.phase else {
            Issue.record("核准後沒有連上:\(flow.phase)")
            return
        }
    }

    @Test("沒有 approval(第一台裝置或舊版主機服務):不等待、不查狀態")
    func approvedImmediatelyDoesNotWait() async {
        let http = ApprovalHTTP(pairApproval: nil, statuses: [#"{"status":"approved"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)

        await flow.test(Self.draft)

        #expect(http.statusPolls == 0)
        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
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
        await pollWhile(interval: .milliseconds(5)) { flow.phase != .awaitingApproval(code: "482913") }
        #expect(flow.phase == .awaitingApproval(code: "482913"))
        flow.cancelTest()
        testing.cancel()
        await testing.value

        #expect(flow.phase == .editing)
        #expect(http.statusPolls == 0)
    }
}

extension HostConnectionFlowApprovalTests {
    private static let sentinelToken = "sentinel"

    /// 撤銷是不等待結果的背景請求,「沒有撤銷」不能靠固定等待證明(慢於等待就恆真)。
    /// 改在離開之後再排一個哨兵撤銷、等它到達:同一個背景池先排先跑,哨兵到了之前排的撤銷(若有)也已經送出,再斷言只有哨兵。
    private func expectOnlySentinelRevoke(_ http: ApprovalHTTP) async {
        let sentinel = Task {
            _ = try? await http.post(URL(string: "https://host.test/v1/revoke")!, bearerToken: Self.sentinelToken, body: nil)
        }
        await sentinel.value
        await pollWhile { http.revokeCount < 1 }
        #expect(http.revokedTokens == [Self.sentinelToken])
    }

    @Test("還在等核准時取消:不對主機送撤銷(待核准的權杖主機一律拒絕撤銷);請求留到 10 分鐘作廢")
    func cancelWhilePendingDoesNotRevoke() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending])
        let flow = await flow(http, sleep: RecordingSleeper().sleep)
        let testing = Task { await flow.test(Self.draft) }
        await pollWhile(interval: .milliseconds(5)) { flow.phase != .awaitingApproval(code: "482913") }
        #expect(flow.phase == .awaitingApproval(code: "482913"))

        flow.cancelTest()
        testing.cancel()
        await testing.value
        flow.discardUnsavedPairing()
        await expectOnlySentinelRevoke(http)
    }

    @Test("拒絕或過期後離開:權杖主機已作廢,不再送撤銷")
    func leavingAfterDenialDoesNotRevoke() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [#"{"status":"denied"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)
        await flow.test(Self.draft)

        flow.discardUnsavedPairing()
        await expectOnlySentinelRevoke(http)
    }

    @Test("已核准但沒儲存就離開:照舊請主機撤銷這把權杖")
    func leavingAfterApprovalStillRevokes() async throws {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [#"{"status":"approved"}"#])
        let flow = await flow(http, sleep: RecordingSleeper(fires: { $0 == Self.poll }).sleep)
        await flow.test(Self.draft)

        flow.discardUnsavedPairing()
        await pollWhile { http.revokeCount < 1 }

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
