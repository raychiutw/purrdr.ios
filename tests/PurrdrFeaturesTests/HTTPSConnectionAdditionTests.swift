import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

@testable import PurrdrFeatures

@MainActor
@Suite("連線方式新增流程:HTTPS")
struct HTTPSConnectionAdditionTests {
    let host = HostConfiguration(name: "公司桌機", hostService: HostServiceAddress("office.tail1234.ts.net")!)
    static let approved = #"{"status":"approved"}"#

    @MainActor
    final class Rig {
        let model: HostsModel
        let store: MemoryHostStore
        let tokens: InMemoryDeviceTokenStore
        let http: ApprovalHTTP
        let gate: PollGate

        init(
            host: HostConfiguration, pairApproval: String = HostConnectionFlowApprovalTests.pending, statuses: [String],
            sleep: Sleep? = nil
        ) async throws {
            store = MemoryHostStore()
            store.hosts = [host]
            tokens = InMemoryDeviceTokenStore()
            try tokens.setDeviceToken("token-office", for: host)
            http = ApprovalHTTP(pairApproval: pairApproval, statuses: statuses)
            let connection = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]).connection()
            let access = HostServiceAccess.ungated(
                tokens: tokens, pairing: HostServicePairing.untimed(http: http), deviceName: "iPhone"
            ) { _, _ in connection }
            let gate = PollGate()
            self.gate = gate
            let gated: Sleep = { duration in
                if duration == HostConnectionFlow.approvalPollInterval { await gate.pass() } else { try await suspendUntilCancelled() }
            }
            model = HostsModel(
                store: store, demoChannel: InertHostChannel(), hostService: access,
                sleep: sleep ?? gated,
                makeChannel: ChannelFactory().make)
            model.load()
        }
    }

    static func fill(_ form: HostEditorModel) {
        form.address = "studio.tail1234.ts.net"
        form.pairingCode = "K7QM-2XPA"
    }

    func waitForApproval(_ addition: ConnectionAddition) async throws -> Task<Void, Never> {
        let form = try #require(addition.httpsForm)
        Self.fill(form)
        let testing = Task { await form.test() }
        try await pollWhile(interval: .milliseconds(5)) { !ConnectionAdditionTableTests.isWaiting(addition.phase) }
        return testing
    }

    func watchApprovals(_ rig: Rig) async throws -> (ConnectionAdditionClaimsTests.ApprovalHost, DeviceApprovalsModel, Task<Void, Never>) {
        let approvalHost = ConnectionAdditionClaimsTests.ApprovalHost()
        let approvals = DeviceApprovalsModel(host: approvalHost, claims: rig.model.connectionAdditions.approvalClaims(forHost: host.id))
        let task = Task { await approvals.observe() }
        try await pollWhile(interval: .milliseconds(10)) { approvalHost.subscriptions.withLock { $0 } == 0 }
        approvalHost.push(.snapshot([]))
        try await waitUntil { approvals.isLive }
        return (approvalHost, approvals, task)
    }

    @Test("開始新增 HTTPS:流程由主機清單持有、在設定中,表單已選好 HTTPS 且不給選連線方式")
    func beginningIsHeldByTheModule() async throws {
        let rig = try await Rig(host: host, statuses: [Self.approved])

        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let form = try #require(addition.httpsForm)

        #expect(addition.method == .https)
        #expect(addition.phase == .settingUp)
        #expect(form.connectionMethod == .https)
        #expect(!form.showsConnectionMethodChoice)
        #expect(rig.model.connectionAdditions.inProgress(for: host.id) === addition)
    }

    @Test("帶核准配對碼:等核准時顯示驗證碼,這台主機新到的請求被認領、不在可處理清單")
    func ownRequestIsClaimedWhileWaitingForApproval() async throws {
        let rig = try await Rig(host: host, statuses: [Self.approved])
        let (approvalHost, approvals, watching) = try await watchApprovals(rig)
        defer { watching.cancel() }
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)

        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("own")))
        try await pollWhile { approvals.pending.count != 1 }

        #expect(approvals.pending.map(\.id) == ["own"])
        #expect(approvals.actionable.isEmpty)
        addition.cancel()
        await rig.gate.open()
        await testing.value
    }

    static let pendingOwn = #"{"status":"pending","verification_code":"482913","expires_at":"2026-12-06T10:10:00Z","approval_id":"own"}"#

    @Test("配對回應帶 approval_id:只排除自己那一筆,別台裝置的請求立刻可處理")
    func approvalIDExcludesOnlyTheOwnRequest() async throws {
        let rig = try await Rig(host: host, pairApproval: Self.pendingOwn, statuses: [Self.pendingOwn])
        let (approvalHost, approvals, watching) = try await watchApprovals(rig)
        defer { watching.cancel() }
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)

        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("own")))
        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("ipad", name: "Ray 的 iPad")))
        try await pollWhile { approvals.pending.count != 2 }

        #expect(addition.approvalID == "own")
        #expect(approvals.actionable.map(\.id) == ["ipad"])
        addition.cancel()
        await rig.gate.open()
        await testing.value
    }

    @Test("配對回應沒帶、狀態查詢才帶 approval_id:先暫緩,拿到後只留自己那一筆")
    func approvalIDFromStatusPollReleasesOthers() async throws {
        let rig = try await Rig(host: host, statuses: [Self.pendingOwn, Self.approved])
        let (approvalHost, approvals, watching) = try await watchApprovals(rig)
        defer { watching.cancel() }
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)

        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("own")))
        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("ipad", name: "Ray 的 iPad")))
        try await pollWhile { approvals.pending.count != 2 }
        #expect(addition.approvalID == nil)
        #expect(approvals.actionable.isEmpty)

        await rig.gate.open()
        await testing.value

        #expect(addition.approvalID == "own")
        #expect(approvals.actionable.map(\.id) == ["ipad"])
    }

    @Test("舊主機(沒有 approval_id):等核准期間到的請求全部暫緩,新增結束後放行")
    func legacyHostHoldsEverythingThatArrivesWhileWaiting() async throws {
        let rig = try await Rig(host: host, statuses: [HostConnectionFlowApprovalTests.pending])
        let (approvalHost, approvals, watching) = try await watchApprovals(rig)
        defer { watching.cancel() }
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)

        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("own")))
        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("ipad", name: "Ray 的 iPad")))
        try await pollWhile { approvals.pending.count != 2 }
        #expect(addition.approvalID == nil)
        #expect(approvals.actionable.isEmpty)

        addition.cancel()
        await rig.gate.open()
        await testing.value
        #expect(approvals.actionable.map(\.id) == ["own", "ipad"])
    }

    actor StepGate {
        private var permits = 0
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func pass() async {
            if permits > 0 {
                permits -= 1
                return
            }
            await withCheckedContinuation { waiting.append($0) }
        }

        func allowOne() {
            if waiting.isEmpty { permits += 1 } else { waiting.removeFirst().resume() }
        }
    }

    final class Flag: Sendable {
        private let value = Mutex(false)
        var isSet: Bool { value.withLock { $0 } }
        func set() { value.withLock { $0 = true } }
    }

    @Test("狀態查詢才拿到 approval_id:可處理清單立刻重算,別台裝置的請求可處理")
    func approvalIDFromStatusPollUpdatesTheList() async throws {
        let steps = StepGate()
        let rig = try await Rig(host: host, statuses: [Self.pendingOwn]) { duration in
            if duration == HostConnectionFlow.approvalPollInterval { await steps.pass() } else { try await suspendUntilCancelled() }
        }
        let (approvalHost, approvals, watching) = try await watchApprovals(rig)
        defer { watching.cancel() }
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)
        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("own")))
        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("ipad", name: "Ray 的 iPad")))
        try await pollWhile { approvals.pending.count != 2 }
        #expect(approvals.actionable.isEmpty)
        let changed = Flag()
        withObservationTracking { _ = approvals.actionable } onChange: { changed.set() }

        await steps.allowOne()
        try await pollWhile { addition.approvalID != "own" }

        #expect(changed.isSet)
        #expect(approvals.actionable.map(\.id) == ["ipad"])
        addition.cancel()
        await steps.allowOne()
        await testing.value
    }

    @Test("畫面收起後核准:配對沒被丟掉,存好只加上 HTTPS 那一組,目前使用與其他組的權杖不變")
    func closingTheScreenWhileWaitingKeepsThePairing() async throws {
        let rig = try await Rig(host: host, statuses: [Self.approved])
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)
        let form = try #require(addition.httpsForm)

        form.screenClosed()
        await rig.gate.open()
        await testing.value
        let saved = try #require(addition.save())

        #expect(saved.connections.count == 2)
        #expect(try saved.connections.element(at: 0) == host.connections.element(at: 0))
        #expect(try saved.connections.element(at: 1).connection.hostService == HostServiceAddress("studio.tail1234.ts.net"))
        #expect(saved.currentConnectionID == host.currentConnectionID)
        #expect(rig.store.hosts == [saved])
        #expect(try rig.tokens.deviceToken(for: host.id, connection: saved.connections.element(at: 1).id) == "token-new")
        #expect(try rig.tokens.deviceToken(for: host.id, connection: host.currentConnectionID) == "token-office")
        #expect(rig.http.revokeCount == 0)
        #expect(addition.phase == .completed)
        #expect(rig.model.connectionAdditions.inProgress(for: host.id) == nil)
    }

    @Test("被拒絕:流程帶原因留著,讓使用者看原因、重試或取消")
    func deniedKeepsTheAdditionWithTheReason() async throws {
        let rig = try await Rig(host: host, statuses: [#"{"status":"denied"}"#])
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)

        await rig.gate.open()
        await testing.value

        guard case .failed(.connection) = addition.phase else { Issue.record("沒有失敗:\(addition.phase)"); return }
        #expect(rig.model.connectionAdditions.inProgress(for: host.id) === addition)
        #expect(rig.store.hosts == [host])
    }

    @Test("等核准時明確取消:流程結束、請主機作廢待核准的權杖(先前只是收起畫面不送)、不存任何東西、其他組的權杖不變")
    func cancelWhileWaitingEndsWithoutSaving() async throws {
        let rig = try await Rig(host: host, statuses: [Self.approved])
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)

        try #require(addition.httpsForm).screenClosed()
        #expect(rig.http.revokeCount == 0)
        addition.cancel()
        try await pollWhile { rig.http.revokeCount < 1 }
        await rig.gate.open()
        await testing.value

        #expect(rig.http.revokedTokens == ["token-new"])
        #expect(addition.phase == .cancelled)
        #expect(addition.save() == nil)
        #expect(rig.store.hosts == [host])
        #expect(try rig.tokens.deviceToken(for: host) == "token-office")
        #expect(rig.model.connectionAdditions.inProgress(for: host.id) == nil)
    }

    @Test("刪除主機:進行中的 HTTPS 新增一併結束")
    func removingTheHostEndsTheAddition() async throws {
        let rig = try await Rig(host: host, statuses: [Self.approved])
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let testing = try await waitForApproval(addition)

        rig.model.connectionAdditions.hostRemoved(host.id)
        await rig.gate.open()
        await testing.value

        #expect(addition.phase == .cancelled)
        #expect(rig.model.connectionAdditions.inProgress(for: host.id) == nil)
    }
}

/// 編輯既有的 HTTPS 連線時離開畫面:進行中的配對中止。
@MainActor
@Suite("編輯既有 HTTPS 連線:離開畫面")
struct HostEditorLeavingWhilePairingTests {
    @Test("配對請求還沒回來就離開:回應到了不揭露、不輪詢,拿到的權杖請主機作廢")
    func leavingStopsPairing() async throws {
        let gate = PollGate()
        let http = ApprovalHTTP(
            pairApproval: HostConnectionFlowApprovalTests.pending, statuses: [HostConnectionFlowApprovalTests.pending], gates: ["/v1/pair": gate])
        let host = HostConfiguration(name: "Studio", hostService: HostServiceAddress("studio.tail1234.ts.net")!)
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostEditorModel(
            store: store, editing: host,
            hostService: .ungated(
                tokens: InMemoryDeviceTokenStore(tokens: [host.id: "token-saved"]), pairing: HostServicePairing.untimed(http: http)
            ) { _, _ in FailingHostConnection(error: HostServiceError.unreachable) },
            makeChannel: ChannelFactory().make)
        model.pairingCode = "K7QM-2XPA"
        let testing = Task { await model.test() }
        try await pollWhile { !http.hasReceived("/v1/pair") }

        model.screenClosed()
        await gate.open()
        await testing.value

        #expect(http.arrivals == ["/v1/pair"])
        try await pollWhile { http.revokeCount < 1 }
        #expect(http.revokedTokens == ["token-new"])
        #expect(store.hosts == [host])
    }
}
