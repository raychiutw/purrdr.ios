import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

@testable import PurrdrFeatures

@MainActor
@Suite("連線方式新增流程:認領自己的核准請求")
struct ConnectionAdditionClaimsTests {
    let host = HostConfiguration(name: "公司桌機", hostService: HostServiceAddress("office.tail1234.ts.net")!)
    let other = HostConfiguration(name: "書房主機", hostService: HostServiceAddress("study.tail1234.ts.net")!)

    final class ApprovalHost: DeviceApprovalHosting {
        let subscriptions = Mutex<Int>(0)
        private let continuation = Mutex<AsyncThrowingStream<DeviceApprovalUpdate, any Error>.Continuation?>(nil)

        func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { feature.isAdvertised(in: ["device_approval"]) }
        func isReadOnlyDevice() async throws -> Bool { false }
        func subscribeToDeviceApprovals() async throws -> AsyncThrowingStream<DeviceApprovalUpdate, any Error> {
            let (stream, continuation) = AsyncThrowingStream<DeviceApprovalUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            subscriptions.withLock { $0 += 1 }
            return stream
        }
        func answerDeviceApproval(id: String, approve: Bool, verificationCode: String?) async throws -> HostServiceProtocol.DeviceApprovalStatus {
            approve ? .approved : .denied
        }
        func push(_ update: DeviceApprovalUpdate) { continuation.withLock { $0 }?.yield(update) }
    }

    final class Built {
        var parts: [UUID: RelaySetupModelTests.Parts] = [:]
    }

    @MainActor
    struct Watched {
        let host: ApprovalHost
        let model: DeviceApprovalsModel
        let task: Task<Void, Never>

        func push(_ update: DeviceApprovalUpdate) async {
            let before = model.pending.count
            host.push(update)
            await RelayPairingModelTests.waitUntil { model.pending.count != before }
        }
    }

    static func request(_ id: String, name: String = "iPhone") -> DeviceApprovalRequest {
        DeviceApprovalRequest(id: id, deviceName: name, isReadOnly: false, requestedAt: "2099-01-01T00:00:00Z", expiresAt: "2099-01-01T00:05:00Z")
    }

    func makeAdditions(built: Built) -> ConnectionAdditions {
        ConnectionAdditions { method, _, host in
            guard method == .relay else { return nil }
            let parts = RelaySetupModelTests.makeParts()
            parts.pairing.keepsOpen = true
            built.parts[host.id] = parts
            return RelayConnectionAddition(setup: parts.setup)
        }
    }

    func watch(_ additions: ConnectionAdditions, host: HostConfiguration, pending: [DeviceApprovalRequest] = []) async -> Watched {
        let approvalHost = ApprovalHost()
        let model = DeviceApprovalsModel(host: approvalHost, claims: additions.approvalClaims(forHost: host.id))
        let task = Task { await model.observe() }
        await pollWhile(interval: .milliseconds(10)) { approvalHost.subscriptions.withLock { $0 } == 0 }
        approvalHost.push(.snapshot(pending))
        await RelayPairingModelTests.waitUntil { model.isLive }
        return Watched(host: approvalHost, model: model, task: task)
    }

    func scanQR(_ addition: ConnectionAddition) throws {
        let setup = try #require(addition.relaySetup)
        setup.select(accountID: RelaySetupModelTests.accountID)
        setup.finishInstall()
        let roomID = try #require(setup.setupCode?.roomID)
        setup.beginScanning()
        #expect(setup.pairing.scan(RelaySetupModelTests.invitationLink(roomID: roomID)))
    }

    func waitForApproval(_ addition: ConnectionAddition, built: Built, approvalID: String? = nil) async throws {
        try scanQR(addition)
        let parts = try #require(built.parts[addition.hostID])
        await RelayPairingModelTests.waitUntil { parts.pairing.invitations.count == 1 }
        try sendPending(addition, built: built, approvalID: approvalID)
        await RelayPairingModelTests.waitUntil { addition.phase != .connecting }
    }

    func sendPending(_ addition: ConnectionAddition, built: Built, approvalID: String?) throws {
        let parts = try #require(built.parts[addition.hostID])
        parts.pairing.send(.pending(verificationCode: "482913", expiresAt: "2099-01-01T00:00:00Z", approvalID: approvalID))
    }

    @Test("等核准期間這台主機新到的請求不在可處理清單;別台主機的照常")
    func heldWhileWaitingForApproval() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        let theirs = await watch(additions, host: other)
        defer { mine.task.cancel(); theirs.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try await waitForApproval(addition, built: built)

        await mine.push(.opened(Self.request("own")))
        await theirs.push(.opened(Self.request("elsewhere")))

        #expect(mine.model.pending.map(\.id) == ["own"])
        #expect(mine.model.actionable.isEmpty)
        #expect(theirs.model.actionable.map(\.id) == ["elsewhere"])
    }

    @Test("新增結束後,沒拿到 approval_id 時暫緩的請求放行;成員重建後重新訂閱也照常")
    func heldRequestsWithoutIDAreReleasedAfterTheAdditionEnds() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try await waitForApproval(addition, built: built)
        await mine.push(.opened(Self.request("own")))
        #expect(mine.model.actionable.isEmpty)

        addition.cancel()

        #expect(mine.model.actionable.map(\.id) == ["own"])
        let rebuilt = await watch(additions, host: host, pending: [Self.request("own")])
        defer { rebuilt.task.cancel() }
        #expect(rebuilt.model.actionable.map(\.id) == ["own"])
    }

    @Test("配對失敗結束這一次嘗試:沒拿到 approval_id 時暫緩的請求放行")
    func heldRequestsAreReleasedWhenThePairingFails() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try await waitForApproval(addition, built: built)
        await mine.push(.opened(Self.request("own")))
        #expect(mine.model.actionable.isEmpty)

        try #require(built.parts[host.id]).pairing.send(.denied)
        await RelayPairingModelTests.waitUntil { addition.phase == .failed(.relay(.denied)) }

        #expect(mine.model.actionable.map(\.id) == ["own"])
    }

    @Test("同一次新增重試(再掃一次):每一次拿到的 approval_id 那一筆都不出現,別人的照常")
    func retryKeepsEveryOwnRequestHidden() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        let setup = try #require(addition.relaySetup)
        setup.select(accountID: RelaySetupModelTests.accountID)
        setup.finishInstall()
        let roomID = try #require(setup.setupCode?.roomID)
        setup.beginScanning()
        #expect(setup.pairing.scan(RelaySetupModelTests.invitationLink(roomID: roomID)))
        let parts = try #require(built.parts[host.id])
        await RelayPairingModelTests.waitUntil { parts.pairing.invitations.count == 1 }
        try sendPending(addition, built: built, approvalID: "first")
        await RelayPairingModelTests.waitUntil { addition.approvalID == "first" }
        await mine.push(.opened(Self.request("first")))

        setup.pairing.reset()
        #expect(setup.pairing.scan(RelaySetupModelTests.invitationLink(roomID: roomID)))
        await RelayPairingModelTests.waitUntil { parts.pairing.invitations.count == 2 }
        try sendPending(addition, built: built, approvalID: "second")
        await RelayPairingModelTests.waitUntil { addition.approvalID == "second" }
        await mine.push(.opened(Self.request("second")))
        await mine.push(.opened(Self.request("ipad", name: "Ray 的 iPad")))

        #expect(mine.model.actionable.map(\.id) == ["ipad"])
    }

    @Test("新增結束後才到的請求照常出現")
    func requestsAfterTheAdditionEndsShow() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try await waitForApproval(addition, built: built)
        await mine.push(.opened(Self.request("own")))
        addition.cancel()

        await mine.push(.opened(Self.request("later", name: "Ray 的 iPad")))

        #expect(mine.model.actionable.map(\.id) == ["own", "later"])
    }

    @Test("連線中(配對已送出、還沒有驗證碼)到的請求也暫緩")
    func heldWhileConnecting() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try scanQR(addition)
        #expect(addition.phase == .connecting)

        await mine.push(.opened(Self.request("own")))

        #expect(mine.model.actionable.isEmpty)
    }

    @Test("還在設定中(沒送出配對)到的請求照常;開始新增前就在等的請求,新增期間仍照常")
    func notHeldBeforeThePairingIsSent() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host, pending: [Self.request("before", name: "Ray 的 iPad")])
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        #expect(addition.phase == .settingUp)

        await mine.push(.opened(Self.request("settingUp", name: "書房 Mac")))
        try await waitForApproval(addition, built: built)

        #expect(mine.model.actionable.map(\.id) == ["before", "settingUp"])
    }

    @Test("主機帶 approval_id:只排除自己那一筆,別台裝置的請求立刻可處理")
    func approvalIDExcludesOnlyTheOwnRequest() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try await waitForApproval(addition, built: built, approvalID: "own")

        await mine.push(.opened(Self.request("own")))
        await mine.push(.opened(Self.request("ipad", name: "Ray 的 iPad")))

        #expect(addition.approvalID == "own")
        #expect(mine.model.actionable.map(\.id) == ["ipad"])
    }

    @Test("請求比 pending 先到:先暫緩,拿到 approval_id 後只留自己那一筆,放行別人的")
    func requestsBeforePendingAreReleasedOnceTheIDArrives() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try scanQR(addition)
        let parts = try #require(built.parts[host.id])
        await RelayPairingModelTests.waitUntil { parts.pairing.invitations.count == 1 }

        await mine.push(.opened(Self.request("own")))
        await mine.push(.opened(Self.request("ipad", name: "Ray 的 iPad")))
        #expect(mine.model.actionable.isEmpty)

        try sendPending(addition, built: built, approvalID: "own")
        await RelayPairingModelTests.waitUntil { addition.phase != .connecting }

        #expect(mine.model.actionable.map(\.id) == ["ipad"])
    }

    @Test("舊主機(pending 沒帶 approval_id):期間到的請求全部暫緩,新增結束後放行")
    func legacyHostHoldsEverythingThatArrivesWhileWaiting() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try await waitForApproval(addition, built: built)

        await mine.push(.opened(Self.request("own")))
        await mine.push(.opened(Self.request("ipad", name: "Ray 的 iPad")))
        #expect(addition.approvalID == nil)
        #expect(mine.model.actionable.isEmpty)

        addition.cancel()
        #expect(mine.model.actionable.map(\.id) == ["own", "ipad"])
    }

    @Test("帶 approval_id 的新增結束後:自己那一筆仍不出現(含成員重建、之前沒見過),別人的照常")
    func ownRequestStaysHiddenAfterTheAdditionEnds() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try await waitForApproval(addition, built: built, approvalID: "own")

        addition.cancel()

        let rebuilt = await watch(additions, host: host, pending: [Self.request("own"), Self.request("ipad", name: "Ray 的 iPad")])
        defer { rebuilt.task.cancel() }
        #expect(rebuilt.model.actionable.map(\.id) == ["ipad"])
    }

    @Test("刪除主機:這台主機的認領一併清掉")
    func removingTheHostForgetsItsClaims() async throws {
        let built = Built()
        let additions = makeAdditions(built: built)
        let mine = await watch(additions, host: host)
        defer { mine.task.cancel() }
        let addition = try #require(additions.begin(.relay, on: host))
        try await waitForApproval(addition, built: built)
        await mine.push(.opened(Self.request("own")))

        additions.hostRemoved(host.id)

        #expect(additions.claims(Self.request("own"), onHost: host.id) == false)
    }
}
