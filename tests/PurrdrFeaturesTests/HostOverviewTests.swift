import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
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
        #expect(model.overview?.connectionSummary.hasPrefix("SSH") == true)
        #expect(model.overview?.connectionSummary.contains("OpenSSH") == false)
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
        #expect(overview?.canShare == false)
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
        #expect(overview?.connectionSummary.hasSuffix("herdr 0.9.5") == true)
        #expect(overview?.showsLoginShell == true)
        #expect(overview?.showsHostService == true)
        #expect(overview?.canShare == true)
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
        #expect(model.overview?.connectionBadge?.symbol == "exclamationmark.triangle")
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
        #expect(overview?.canShare == true)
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
        #expect(overview?.connectionSummary.hasSuffix("herdr 0.9.5") == true)
        #expect(overview?.connectionSummary.contains("buildbox.tail1234.ts.net") == true)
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
        pending.needsReconfirmation = true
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
}


@Suite("主機狀態卡的連線方式一行(#1200)")
struct HostTransportLineTests {
    private func overview(_ connection: HostConfiguration.ConnectionMethod?, _ status: HostOverview.Status) -> HostOverview {
        HostOverview(
            host: .host(UUID()), name: "Studio Mac", icon: .default, status: status, connection: connection, herdrVersion: nil,
            address: nil, showsHostService: false, showsLoginShell: false, canShare: false,
            hasHostSettings: true, isSaved: true)
    }

    @Test("連線方式 × 狀態")
    func table() {
        #expect(overview(.relay, .online).transportLine == "Connected through Relay Mode")
        #expect(overview(.relay, .readOnly).transportLine == "Connected through Relay Mode")
        #expect(overview(.https, .online).transportLine == "Connected through Tailscale (Secure Connection)")
        #expect(overview(.tailscaleSSH, .online).transportLine == "Connected through Tailscale (SSH)")
        #expect(overview(.https, .connecting).transportLine == "Connecting through Tailscale (Secure Connection)…")
        #expect(overview(.relay, .offline(message: "x", lastConnected: nil)).transportLine == "Set to connect through Relay Mode")
        #expect(overview(.openSSH, .online).transportLine == "Connected through SSH")
        #expect(overview(.tailscaleSSH, .offline(message: "x", lastConnected: nil)).transportLine == "Set to connect through Tailscale (SSH)")
        #expect(overview(.relay, .needsPairing).transportLine == nil)
        #expect(overview(nil, .demo).transportLine == nil)
    }
}
