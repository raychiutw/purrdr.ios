import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 新增主機的連線流程:畫面上的驗證碼只會是自己算的,停下來之後不自己重新配對。
@MainActor
@Suite("配對驗證碼綁定連線:連線流程")
struct PairingCodeBindingFlowTests {
    static let pending = HostConnectionFlowApprovalTests.pending
    static let draft = HostConnectionFlowApprovalTests.draft

    private func flow(_ http: ApprovalHTTP, dials: DialCounter = DialCounter(), sleep: @escaping Sleep = approvalPollsImmediately) async -> HostConnectionFlow {
        let connection = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]).connection()
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(), pairing: HostServicePairing.untimed(http: http), deviceName: "iPhone"
        ) { _, _ in
            dials.count += 1
            return connection
        }
        return HostConnectionFlow(
            store: MemoryHostStore(), credentials: HostCredentials(), hostService: access, makeChannel: ChannelFactory().make, sleep: sleep)
    }

    @Test("查狀態的回應帶不同的驗證碼:畫面一直是自己算的那一個")
    func swappedCodeWhilePollingIsIgnored() async throws {
        let swapped = #"{"status":"pending","verification_code":"771200","expires_at":"2026-12-06T10:10:00Z"}"#
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [swapped, swapped, #"{"status":"denied"}"#])
        let box = FlowBox()
        let flow = await flow(http, sleep: { duration in
            guard duration == HostConnectionFlow.approvalPollInterval else { return try await suspendUntilCancelled() }
            await box.recordPhase()
        })
        box.flow = flow

        await flow.test(Self.draft)

        let code = try #require(http.code)
        #expect(box.phases == Array(repeating: .awaitingApproval(code: code), count: 3))
    }

    @Test("沒有主機亂數、或主機直接說已核准:停止、不顯示驗證碼、不連線,也不自己重新配對", arguments: [
        HostConnectionFlowApprovalTests.pending, #"{"status":"approved"}"#,
    ])
    func incompleteApprovalStops(approval: String) async {
        let http = ApprovalHTTP(pairApproval: approval, statuses: [#"{"status":"approved"}"#], addsHostNonce: false)
        let dials = DialCounter()
        let flow = await flow(http, dials: dials)

        await flow.test(Self.draft)

        guard case .failed = flow.phase else { Issue.record("應該停止:\(flow.phase)"); return }
        #expect(dials.count == 0)
        #expect(http.statusPolls == 0)
        #expect(http.pairCount == 1)
        #expect(!flow.canSave(Self.draft))
    }

    @Test("主機拒絕配對:畫面的說明、詳細資訊與診斷都不含主機的原文", arguments: [
        #"{"type":"error","code":"other_482913","message":"host text 482913"}"#,
        #"{"type":"error","code":"herdr_error","herdr_code":"482913","message":"host text 482913"}"#,
        #"{"type":"error","code":"request_interrupted","message":"host text 482913"}"#,
        #"{"type":"error","code":"update_failed","message":"host text 482913"}"#,
        #"{"type":"error","code":"launch_options_unsupported","herdr_code":"482913","message":"host text 482913"}"#,
        #"{"type":"error","code":"protocol_version_unsupported","message":"host text 482913","supported_protocol_versions":[482913]}"#,
        "host text 482913",
    ])
    func hostTextInRefusalIsNotShown(body: String) async {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [Self.pending], pairRefusal: (400, body))
        let flow = await flow(http)

        await flow.test(Self.draft)

        guard case .failed = flow.phase else { Issue.record("應該停止:\(flow.phase)"); return }
        let shown = "\(flow.phase)\(flow.failureDetails ?? "")\(String(describing: flow.failureDiagnosis))"
        #expect(!shown.contains("482913"))
        #expect(!shown.contains("host text"))
    }

    @Test("揭露時主機說已核准:停止、不連線")
    func approvedAtRevealStops() async {
        let http = ApprovalHTTP(pairApproval: Self.pending, statuses: [#"{"status":"approved"}"#], reveal: #"{"status":"approved"}"#)
        let dials = DialCounter()
        let flow = await flow(http, dials: dials)

        await flow.test(Self.draft)

        guard case .failed = flow.phase else { Issue.record("應該停止:\(flow.phase)"); return }
        #expect(dials.count == 0)
        #expect(http.pairCount == 1)
    }
}

@MainActor
private final class FlowBox {
    weak var flow: HostConnectionFlow?
    private(set) var phases: [HostConnectionPhase] = []
    func recordPhase() { if let flow { phases.append(flow.phase) } }
}
