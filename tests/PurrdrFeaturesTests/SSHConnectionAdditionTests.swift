import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

@testable import PurrdrFeatures

/// 連線方式新增流程(#1432、#1439):SSH 與 Tailscale SSH 的新增由 module 持有。
@MainActor
@Suite("連線方式新增流程:SSH 與 Tailscale SSH")
struct SSHConnectionAdditionTests {
    let host = HostConfiguration(name: "公司桌機", hostService: HostServiceAddress("office.tail1234.ts.net")!)

    func makeModel(_ factory: ChannelFactory, store: MemoryHostStore = MemoryHostStore()) -> HostsModel {
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: HostServiceAccess.ungated(usesRelayFakes: true),
            makeChannel: factory.make)
        model.load()
        return model
    }

    static func fill(_ form: HostEditorModel) {
        form.address = "backup-mac"
        form.username = "demo"
    }

    @Test(
        "開始新增 SSH:流程由主機清單持有、在設定中,表單已選好那一種且不給選連線方式",
        arguments: [HostConfiguration.ConnectionMethod.tailscaleSSH, .openSSH])
    func beginningIsHeldByTheModule(method: HostConfiguration.ConnectionMethod) throws {
        let model = makeModel(ChannelFactory())

        let addition = try #require(model.connectionAdditions.begin(method, on: host))
        let form = try #require(addition.sshForm)

        #expect(addition.method == method)
        #expect(addition.phase == .settingUp)
        #expect(form.connectionMethod == method)
        #expect(!form.showsConnectionMethodChoice)
        #expect(model.connectionAdditions.inProgress(for: host.id) === addition)
    }

    @Test("畫面收起(沒有人呼叫任何東西)後流程與填好的欄位都還在,接回的是同一個")
    func closingTheScreenKeepsTheAddition() throws {
        let model = makeModel(ChannelFactory())
        let addition = try #require(model.connectionAdditions.begin(.tailscaleSSH, on: host))
        Self.fill(try #require(addition.sshForm))

        let resumed = try #require(model.connectionAdditions.inProgress(for: host.id))

        #expect(resumed === addition)
        #expect(resumed.sshForm?.address == "backup-mac")
        #expect(model.connectionAdditions.begin(.tailscaleSSH, on: host) === addition)
    }

    @Test("測試連線並存好:只加上 Tailscale SSH 那一組,目前使用與原本那組不變;流程完成、沒有等核准")
    func savingAddsOnlyThatConnection() async throws {
        let store = MemoryHostStore()
        let model = makeModel(ChannelFactory(await HostEditorModelTests.healthyHost()), store: store)
        let addition = try #require(model.connectionAdditions.begin(.tailscaleSSH, on: host))
        let form = try #require(addition.sshForm)
        Self.fill(form)
        var phases: [ConnectionAdditionPhase] = [addition.phase]

        await form.test()
        phases.append(addition.phase)
        let saved = try #require(addition.save())
        phases.append(addition.phase)

        #expect(saved.connections.count == 2)
        #expect(saved.connections[0] == host.connections[0])
        #expect(saved.connections[1].connection.method == .tailscaleSSH)
        #expect(saved.currentConnectionID == host.currentConnectionID)
        #expect(store.hosts == [saved])
        #expect(model.hosts.first { $0.id == host.id } == saved)
        #expect(addition.phase == .completed)
        #expect(model.connectionAdditions.inProgress(for: host.id) == nil)
        #expect(!phases.contains { if case .waitingForApproval = $0 { true } else { false } })
    }

    @Test("連線測試失敗:流程帶原因留著,讓使用者看原因、重試或取消")
    func failureKeepsTheAddition() async throws {
        let model = makeModel(ChannelFactory())
        let addition = try #require(model.connectionAdditions.begin(.openSSH, on: host))
        let form = try #require(addition.sshForm)
        Self.fill(form)
        form.authentication = .password
        form.password = "hunter2"

        await form.test()

        guard case .failed(.connection) = addition.phase else { Issue.record("沒有失敗:\(addition.phase)"); return }
        #expect(model.connectionAdditions.inProgress(for: host.id) === addition)
    }

    @Test(
        "測試連線期間不產生核准請求:這台主機到的請求照常可處理",
        arguments: [HostConfiguration.ConnectionMethod.tailscaleSSH, .openSSH])
    func connectingDoesNotHoldApprovalRequests(method: HostConfiguration.ConnectionMethod) async throws {
        let stuck = FakeHost()
        await stuck.expect(HerdrCommand.operatingSystem, reply: FakeReply(keepsOpen: true))
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: HostServiceAccess.ungated(usesRelayFakes: true),
            sleep: { _ in try await suspendUntilCancelled() }, makeChannel: ChannelFactory(stuck).make)
        model.load()
        let approvalHost = ConnectionAdditionClaimsTests.ApprovalHost()
        let approvals = DeviceApprovalsModel(host: approvalHost, claims: model.connectionAdditions.approvalClaims(forHost: host.id))
        let watching = Task { await approvals.observe() }
        defer { watching.cancel() }
        await pollWhile(interval: .milliseconds(10)) { approvalHost.subscriptions.withLock { $0 } == 0 }
        approvalHost.push(.snapshot([]))
        await RelayPairingModelTests.waitUntil { approvals.isLive }
        let addition = try #require(model.connectionAdditions.begin(method, on: host))
        let form = try #require(addition.sshForm)
        Self.fill(form)
        if method == .openSSH {
            form.authentication = .password
            form.password = "hunter2"
        }
        let testing = Task { await form.test() }
        await pollWhile { addition.phase != .connecting }
        #expect(addition.phase == .connecting)

        approvalHost.push(.opened(ConnectionAdditionClaimsTests.request("ipad", name: "Ray 的 iPad")))
        await pollWhile { approvals.pending.count != 1 }

        #expect(approvals.actionable.map(\.id) == ["ipad"])
        addition.cancel()
        await testing.value
    }

    @Test("明確取消:流程結束、不存任何東西;之後再開始是新的流程")
    func cancelEndsWithoutSaving() throws {
        let store = MemoryHostStore()
        let model = makeModel(ChannelFactory(), store: store)
        let addition = try #require(model.connectionAdditions.begin(.tailscaleSSH, on: host))
        Self.fill(try #require(addition.sshForm))

        addition.cancel()

        #expect(addition.phase == .cancelled)
        #expect(addition.save() == nil)
        #expect(store.hosts == [host])
        #expect(model.connectionAdditions.inProgress(for: host.id) == nil)
        #expect(model.connectionAdditions.begin(.tailscaleSSH, on: host) !== addition)
    }
}
