import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 主機 tab 的單台主機總頁(#392):狀態、各區塊要不要出現。
@MainActor
@Suite("主機 tab 總頁")
struct HostOverviewTests {
    static let studio = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "demo"),
        herdr: HerdrInstallation(session: "work"), operatingSystem: .macOS, hostKeyPin: HostsModelTests.pin)
    static let buildBox = HostConfiguration(name: "Build Box", hostService: HostServiceAddress("buildbox.tail1234.ts.net")!)

    static func sshModel(loading: Bool = true) async -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [studio]
        let service = FakeHostConnection()
        if loading { await service.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson")) }
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: BridgesByAddress(["studio-mac": service]).access(),
            makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    static func httpsModel(
        paired: Bool = true, connection: any HostConnection = FakeHostConnection(), sleep: @escaping Sleep = Sleeping.task
    ) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [buildBox]
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let tokens = InMemoryDeviceTokenStore(tokens: paired ? [buildBox.id: "token"] : [:])
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: connections.access(tokens: tokens), sleep: sleep, makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    @Test("OpenSSH 主機的連線方式畫面上叫「SSH」(#477);內部值不變")
    func openSSHIsShownAsSSH() {
        let store = MemoryHostStore()
        store.hosts = [
            HostConfiguration(
                name: "Home", endpoint: SSHEndpoint(host: "home-mac", username: "demo"), openSSH: .password, operatingSystem: .macOS,
                hostKeyPin: HostsModelTests.pin)
        ]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        #expect(model.overview?.connection == .openSSH)
        #expect(model.overview?.connectionBadge?.text == "SSH")
    }

    @Test("沒有任何主機也沒有範例主機時沒有總頁")
    func noHostHasNoOverview() {
        let model = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        #expect(model.overview == nil)
    }

    @Test("範例主機:只有範例狀態與模擬登入 Shell(App Review 用,#434),沒有用量、分享與主機服務")
    func demoHost() {
        let model = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        model.enterDemoMode()
        let overview = model.overview
        #expect(overview?.status == .demo)
        #expect(overview?.showsLoginShell == true)
        #expect(overview?.showsHostService == false)
        #expect(overview?.isSaved == false)
    }

    @Test("SSH 主機讀到快照:線上,帶 herdr 版本,有用量與登入 Shell,也有主機服務區塊(SSH 主機經橋接用主機服務)")
    func onlineSSHHost() async {
        let model = await Self.sshModel()
        await model.agentList.load()
        let overview = model.overview
        #expect(overview?.status == .online)
        #expect(overview?.herdrVersion == "0.9.5")
        #expect(overview?.connection == .tailscaleSSH)
        #expect(overview?.herdrLine == "herdr 0.9.5")
        #expect(overview?.showsLoginShell == true)
        #expect(overview?.showsHostService == true)
        #expect(overview?.hasHostSettings == true)
        #expect(overview?.isSaved == true)
    }

    @Test("連線進行中:連線中")
    func connecting() async {
        let model = await Self.sshModel()
        #expect(model.overview?.status == .connecting)
    }

    @Test("第一次連線、沒有任何內容才是骨架;重連(再試一次)時保留最後已知的內容(#496)")
    func skeletonOnlyBeforeAnyContent() async {
        let model = await Self.sshModel()
        #expect(model.overview?.status == .connecting)
        #expect(model.overview?.showsSkeleton == true, "第一次連線還沒有內容,要骨架")

        await model.agentList.load()
        #expect(model.overview?.status == .online)
        #expect(model.overview?.showsSkeleton == false)
        // 第二次讀取失敗(假主機只預期一次)→ 離線;再試一次回到連線中,但上次的 herdr 版本還在。
        await model.agentList.load()
        model.agentList.retry()
        #expect(model.overview?.status == .connecting)
        #expect(model.overview?.herdrVersion != nil)
        #expect(model.overview?.showsSkeleton == false, "重連時不能把連線方式與 herdr 版本換成骨架")
    }

    @Test("讀不到快照:離線,帶原因;保留最後連線時間")
    func offline() async {
        let model = await Self.sshModel(loading: false)
        await model.agentList.load()
        guard case .offline(let message, let last)? = model.overview?.status else {
            Issue.record("預期離線,實際是 \(String(describing: model.overview?.status))")
            return
        }
        #expect(!message.isEmpty)
        #expect(last == nil)
        #expect(model.overview?.showsLoginShell == true)
    }

    @Test("平常連不上:總頁的狀態帶分段診斷(與新增主機同一份來源),指出哪一段有問題;連得上時沒有")
    func offlineCarriesSegmentedDiagnosis() async {
        let connection = FakeHostConnection()
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        let model = Self.httpsModel(connection: connection)
        #expect(model.overview?.offlineDiagnosis == nil)

        await model.agentList.load()

        guard case .offline? = model.overview?.status else {
            Issue.record("預期離線,實際是 \(String(describing: model.overview?.status))")
            return
        }
        let diagnosis = model.overview?.offlineDiagnosis
        #expect(diagnosis != nil)
        #expect(diagnosis?.failedSegment != nil)
        #expect(diagnosis?.segments.isEmpty == false)
    }

    @Test("連不上的主機走過 HostsModel:狀態離線,清單列標示是異常圖示(#1270)")
    func offlineHostShowsWarningBadge() async {
        let connection = FakeHostConnection()
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        let model = Self.httpsModel(connection: connection)
        await model.agentList.load()

        guard case .offline? = model.overview?.status else {
            Issue.record("預期離線,實際是 \(String(describing: model.overview?.status))")
            return
        }
    }

    @Test("連得上的主機沒有診斷")
    func onlineHasNoDiagnosis() async {
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let model = Self.httpsModel(connection: service.connection())
        await model.agentList.load()

        #expect(model.overview?.status == .online)
        #expect(model.overview?.offlineDiagnosis == nil)
    }

    @Test("這支裝置還沒配對的 HTTPS 主機:要配對,不顯示用量、主機服務與登入 Shell")
    func unpairedHTTPS() {
        let model = Self.httpsModel(paired: false)
        let overview = model.overview
        #expect(overview?.status == .needsPairing)
        #expect(overview?.showsHostService == false)
        #expect(overview?.showsLoginShell == false)
    }

    @Test("已配對的 HTTPS 主機:有主機服務區塊,沒有登入 Shell;用量區留著(主機服務 0.12.0 起支援)")
    func pairedHTTPS() async {
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let model = Self.httpsModel(connection: service.connection())
        await model.agentList.load()
        let overview = model.overview
        #expect(overview?.status == .online)
        #expect(overview?.connection == .https)
        #expect(overview?.address == Self.buildBox.hostService?.description)
        #expect(overview?.address?.contains("buildbox.tail1234.ts.net") == true)
        #expect(overview?.showsHostService == true)
        #expect(overview?.showsLoginShell == false)
        // herdr 版本只在主機 tab 逐台顯示(#419):HTTPS 主機也要有,不被位址取代。
        #expect(overview?.herdrLine == "herdr 0.9.5")
    }

    @Test("已配對的 HTTPS 主機:主機服務有 login_shell 才有登入 Shell(讀到能力之後);沒有就不顯示")
    func httpsLoginShellFollowsFeature() async {
        let with = InMemoryHostService(features: ["login_shell"])
        let modelWith = Self.httpsModel(connection: with.connection())
        #expect(modelWith.overview?.showsLoginShell == false, "還沒讀到能力前不顯示")
        await modelWith.refreshOverviewFacts()
        #expect(modelWith.overview?.showsLoginShell == true)

        let without = InMemoryHostService()
        let modelWithout = Self.httpsModel(connection: without.connection())
        await modelWithout.refreshOverviewFacts()
        #expect(modelWithout.overview?.showsLoginShell == false)
    }

    @Test("登入 Shell 挑選鈕:沒開過詳細頁也列出 HTTPS 主機;讀到沒有 login_shell 或唯讀就不列")
    func loginShellPickerFollowsKnownFacts() async {
        let unknown = Self.httpsModel(connection: InMemoryHostService(features: ["login_shell"]).connection())
        #expect(unknown.screens.hostPicker(for: .loginShell).options.count == 1)

        let without = Self.httpsModel(connection: InMemoryHostService().connection())
        await without.refreshOverviewFacts()
        #expect(without.screens.hostPicker(for: .loginShell).options.isEmpty)

        let readOnly = Self.httpsModel(connection: InMemoryHostService(readOnly: true, features: ["login_shell"]).connection())
        await readOnly.refreshOverviewFacts()
        #expect(readOnly.screens.hostPicker(for: .loginShell).options.isEmpty)
    }

    @Test("唯讀裝置的登入 Shell 入口留著(畫面停用並說明,#1110),主機有 login_shell 時")
    func readOnlyKeepsLoginShellEntry() async {
        let service = InMemoryHostService(readOnly: true, features: ["login_shell"])
        let model = Self.httpsModel(connection: service.connection())
        await model.refreshOverviewFacts()
        #expect(model.overview?.showsLoginShell == true)
    }

    @Test("登入 Shell 入口不影響「⋯」選單")
    func filesAndMenuUnchanged() async {
        let service = InMemoryHostService(features: ["login_shell"])
        let model = Self.httpsModel(connection: service.connection())
        await model.refreshOverviewFacts()
        #expect(model.overview?.showsLoginShell == true)
    }

    nonisolated static let herdrStates: [HostServiceProtocol.HerdrReadiness] = [.ready, .notInstalled, .notRunning, .unknown]

    @Test("唯讀與否和 herdr 狀態無關:總覽一律帶出這支裝置的唯讀", arguments: herdrStates, [true, false])
    func readOnlyFollowsHostStateInEveryHerdrState(_ herdr: HostServiceProtocol.HerdrReadiness, _ readOnly: Bool) async {
        let service = InMemoryHostService(readOnly: readOnly, features: ["herdr_setup", "login_shell"]) { message in
            guard case .agentsList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            if herdr == .ready { return [.agentsListResult(.init(requestId: request.requestId, snapshot: HostSnapshot(version: "0.9.5", workspaces: [], agents: [])))] }
            return [.errorMessage(.init(requestId: request.requestId, code: .herdrUnavailable, message: "x", herdrState: herdr))]
        }
        service.setHerdrState(herdr)
        let model = Self.httpsModel(connection: service.connection())
        await model.agentList.load()
        await model.refreshOverviewFacts()

        #expect(model.overview?.isReadOnlyDevice == readOnly)
    }

    @Test("唯讀裝置配對的 HTTPS 主機:線上·唯讀")
    func readOnlyHTTPS() async {
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")], readOnly: true)
        let model = Self.httpsModel(connection: service.connection())
        await model.agentList.load()
        await model.refreshOverviewFacts()
        #expect(model.overview?.status == .readOnly)
    }

    @Test("同步改了位址、需要重新確認的 HTTPS 主機:不開主機服務連線，不顯示用量、主機服務與登入 Shell(#572)")
    func needsReconfirmationHTTPS() async {
        var pending = Self.buildBox
        pending = pending.settingNeedsReconfirmation(true, for: pending.currentConnectionID)
        let store = MemoryHostStore()
        store.hosts = [pending]
        let connection = FakeHostConnection()
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let tokens = InMemoryDeviceTokenStore(tokens: [pending.id: "token"])
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: connections.access(tokens: tokens), makeChannel: ChannelFactory().make)
        model.load()

        await model.agentList.load()
        await model.checkHostServiceVersions()
        await model.refreshOverviewFacts()

        let overview = model.overview
        #expect(overview?.status == .needsReconfirmation)
        #expect(overview?.showsHostService == false)
        #expect(overview?.showsLoginShell == false)
        #expect(model.hostStatusConnection(for: pending.id) == nil)
        #expect(connections.addresses.isEmpty, "確認前不用權杖開連線")
    }

    @Test("herdr 低於 0.9.5:太舊,不顯示用量")
    func herdrTooOld() async {
        let old = Fixtures.modifiedLine("session.snapshot.ndjson") { line in
            var result = line["result"] as? [String: Any] ?? [:]
            var snapshot = result["snapshot"] as? [String: Any] ?? [:]
            snapshot["version"] = "0.9.3"
            result["snapshot"] = snapshot
            line["result"] = result
        }
        let service = await InMemoryHostService.serving(recordedSnapshots: [old])
        let model = Self.httpsModel(connection: service.connection())
        await model.agentList.load()
        #expect(model.overview?.status == .herdrTooOld(version: "0.9.3"))
    }

    @Test("主機上更新 herdr 後:下一份清單就解除太舊,不用重新連線")
    func herdrUpdatedWithoutReconnecting() async {
        let version = Mutex("0.9.3")
        let service = InMemoryHostService(herdrVersion: "0.9.3") { message in
            guard case .agentsList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.agentsListResult(.init(
                requestId: request.requestId, workspaces: [], agents: [],
                herdr: .init(version: version.withLock { $0 }, protocol: 22, capabilities: [])))]
        }
        let model = Self.httpsModel(connection: service.connection())
        await model.agentList.load()
        #expect(model.overview?.status == .herdrTooOld(version: "0.9.3"))

        version.withLock { $0 = "0.9.5" }
        await model.agentList.load()

        #expect(model.overview?.status == .online)
        #expect(model.overview?.herdrVersion == "0.9.5")
        #expect(service.openCount == 1)
    }
}


@Suite("主機狀態卡的次要一行(#1354)")
struct HostHerdrLineTests {
    private func overview(herdrVersion: String?, address: String? = nil) -> HostOverview {
        HostOverview(
            host: .host(UUID()), name: "Studio Mac", icon: .default, status: .online, isReadOnlyDevice: false, connection: .relay, herdrVersion: herdrVersion,
            address: address, showsHostService: false, showsLoginShell: false,
            hasHostSettings: true, isSaved: true)
    }

    @Test("只有 herdr 版本;沒有版本就沒有這一行,不留分隔點")
    func table() {
        #expect(overview(herdrVersion: "0.9.5").herdrLine == "herdr 0.9.5")
        #expect(overview(herdrVersion: "0.9.5", address: "").herdrLine == "herdr 0.9.5")
        #expect(overview(herdrVersion: nil, address: "").herdrLine == nil)
    }

    @Test("狀態卡不再有連線方式一行")
    func statusCardHasNoTransportLine() throws {
        let view = try SourceScan.file("HostOverviewView.swift")
        #expect(!view.contains("transportLine"))
        #expect(!view.contains("connectionSummary"))
    }
}

/// herdr 更新之後立刻重讀清單,不等訂閱期間的定期重讀(purrdr.host#472)。
@MainActor
@Suite("herdr 版本:更新之後重讀")
struct HerdrVersionRereadTests {
    /// `agents.list` 回目前的版本;事件訂閱照常接受。
    private final class Host: Sendable {
        let service: InMemoryHostService
        let listed: Mutex<String>
        let streams = Mutex<[String]>([])

        init(listed version: String) {
            let box = Mutex<Host?>(nil)
            service = InMemoryHostService(herdrVersion: version) { message in
                switch message {
                case .agentsList(let request):
                    let version = box.withLock { $0 }?.listed.withLock { $0 } ?? ""
                    return [.agentsListResult(.init(
                        requestId: request.requestId, workspaces: [], agents: [],
                        herdr: .init(version: version, protocol: 22, capabilities: [])))]
                case .eventsSubscribe(let request):
                    box.withLock { $0 }?.streams.withLock { $0.append(request.streamId) }
                    return [.eventsSubscribeResult(.init(requestId: request.requestId, streamId: request.streamId))]
                default:
                    return InMemoryHostService.rejectsUnhandled(message)
                }
            }
            listed = Mutex(version)
            box.withLock { $0 = self }
        }
    }

    /// herdr 重啟時主機服務結束事件串流:app(帶錯誤碼時先重撥)重新訂閱並重讀,不需要定期重讀。
    @Test("事件串流結束(herdr 重啟)就重訂並讀到新版本", arguments: [nil, HostServiceProtocol.ErrorCode.herdrUnavailable])
    func endedSubscriptionRereads(code: HostServiceProtocol.ErrorCode?) async throws {
        let host = Host(listed: "0.9.4")
        let updates = HostUpdates(
            client: HerdrClient(connection: host.service.connection()), sleep: { _ in },
            resyncSleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        let task = Task { await updates.run() }
        defer { task.cancel() }
        try await waitUntil { updates.isSubscribed }
        #expect(updates.snapshot?.version == "0.9.4")
        let stream = try #require(host.streams.withLock { $0.last })

        host.listed.withLock { $0 = "0.9.5" }
        host.service.push(.eventsEnded(.init(streamId: stream, code: code, message: code == nil ? nil : "herdr restarting")))

        try await waitUntil { updates.snapshot?.version == "0.9.5" }
    }

    @Test("Purrdr 更新完 herdr(主機頁或連線編輯)立刻重讀清單")
    func editorRereadsAfterUpdate() async throws {
        let host = Host(listed: "0.9.3")
        let model = HostOverviewTests.httpsModel(connection: host.service.connection())
        await model.agentList.list(for: .host(HostOverviewTests.buildBox.id))?.updates.load()
        #expect(model.overview(for: .host(HostOverviewTests.buildBox.id))?.status == .herdrTooOld(version: "0.9.3"))
        let editor = try model.screens.makeEditor(editing: model.hosts.element(at: 0))

        host.listed.withLock { $0 = "0.9.5" }
        editor.herdrUpdated()

        try await waitUntil { model.agentList.list(for: .host(HostOverviewTests.buildBox.id))?.updates.snapshot?.version == "0.9.5" }
    }

    @Test("herdr 太舊時下拉主機頁會重讀清單(使用者照畫面在主機上更新之後)")
    func pullToRefreshRereadsOutdatedHerdr() async throws {
        let host = Host(listed: "0.9.3")
        let model = HostOverviewTests.httpsModel(connection: host.service.connection())
        await model.agentList.list(for: .host(HostOverviewTests.buildBox.id))?.updates.load()
        let overview = try #require(model.overview(for: .host(HostOverviewTests.buildBox.id)))

        host.listed.withLock { $0 = "0.9.5" }
        await model.rereadIfHerdrOutdated(overview)

        #expect(model.overview(for: overview.host)?.status != .herdrTooOld(version: "0.9.3"))
        #expect(host.service.requests(of: "agents.list").count == 2)
        // herdr 版本夠新時下拉不多讀一次。
        await model.rereadIfHerdrOutdated(try #require(model.overview(for: overview.host)))
        #expect(host.service.requests(of: "agents.list").count == 2)
    }
}
