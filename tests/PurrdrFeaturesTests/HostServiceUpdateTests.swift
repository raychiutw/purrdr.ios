import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

@MainActor
@Suite("主機服務的更新提示(#198)")
struct HostServiceUpdateTests {
    /// 三台已配對的 HTTPS 主機(名稱決定排序，也就是連線建立的順序)與一台 SSH 主機。
    static func hosts() -> (store: MemoryHostStore, tokens: InMemoryDeviceTokenStore) {
        let store = MemoryHostStore()
        store.hosts = [
            HostConfiguration(name: "A Older", hostService: HostServiceAddress("a.tail1234.ts.net")!),
            HostConfiguration(name: "B Same", hostService: HostServiceAddress("b.tail1234.ts.net")!),
            HostConfiguration(name: "C Newer", hostService: HostServiceAddress("c.tail1234.ts.net")!),
            HostConfiguration(name: "D SSH", endpoint: SSHEndpoint(host: "studio-mac", username: "ray")),
        ]
        let tokens = InMemoryDeviceTokenStore(
            tokens: Dictionary(uniqueKeysWithValues: store.hosts.filter(\.connectionMethod.usesHostService).map { ($0.id, "token-saved") }))
        return (store, tokens)
    }

    static func connections(reporting versions: [String]) async -> HostServiceConnections {
        let connections = HostServiceConnections()
        for version in versions {
            let connection = FakeHostConnection(pushPlugins: FakePushPluginHost())
            await connection.setHostServiceVersion(version)
            connections.connections.append(connection)
        }
        return connections
    }

    /// `latest` 是 GitHub Release 回報的最新主機服務版本;`nil` 是取不到。
    static func model(
        latest: String?, store: MemoryHostStore, tokens: InMemoryDeviceTokenStore, connections: HostServiceConnections,
        dismissals: any HostServiceUpdateStore
    ) -> HostsModel {
        model(releases: FixedHostServiceReleases(latest), store: store, tokens: tokens, connections: connections, dismissals: dismissals)
    }

    static func model(
        releases: any HostServiceReleaseSource, store: MemoryHostStore, tokens: InMemoryDeviceTokenStore,
        connections: HostServiceConnections, dismissals: any HostServiceUpdateStore
    ) -> HostsModel {
        HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: connections.access(tokens: tokens),
            hostServiceUpdates: HostServiceUpdates(releases: releases, store: dismissals), push: pushService(),
            makeChannel: ChannelFactory().make)
    }

    /// 通知區塊要有推播服務才判斷各主機能不能開;這些測試不會真的送後台請求。
    static func pushService() -> PushService {
        PushService(
            session: MemberSession(
                transport: URLSessionBackendTransport(baseURL: URL(string: "https://backend.test")!), tokenStore: InMemoryTokenStore()),
            platform: SilentPushPlatform(), store: InMemoryPushPairingStore(),
            device: PushDeviceIdentity(id: PushDeviceID(rawValue: "0123456789abcdef")!, name: "iPhone", model: .iPhone),
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production,
                pluginSource: "raychiutw/purrdr.host/host-plugin"),
            isSignedIn: { true })
    }

    static func updates(_ model: HostsModel) -> [String: String] {
        Dictionary(uniqueKeysWithValues: model.rows.compactMap { row in row.hostServiceUpdate.map { (row.title, $0) } })
    }

    static func versions(_ model: HostsModel) -> [String: String] {
        Dictionary(uniqueKeysWithValues: model.rows.compactMap { row in row.hostServiceVersion.map { (row.title, $0) } })
    }

    @Test("主機服務比最新 Release 舊才標示可更新(依版本數字比較);同版、較新與 SSH 主機不標示")
    func rowsShowOutdatedHostService() async {
        let (store, tokens) = Self.hosts()
        let connections = await Self.connections(reporting: ["0.9.0", "0.10.0", "0.11.0"])
        let model = Self.model(
            latest: "0.10.0", store: store, tokens: tokens, connections: connections, dismissals: InMemoryHostServiceUpdateStore())
        model.load()
        #expect(Self.updates(model).isEmpty)

        await model.checkHostServiceVersions()

        #expect(Self.updates(model) == ["A Older": "0.10.0"])
    }

    @Test("通知區塊：主機服務比 0.19.0 舊的 HTTPS 主機要更新(附依版本的更新指令),0.19.0 起與 SSH 主機可開")
    func pushNeedsHostServiceWithPushMessages() async {
        let (store, tokens) = Self.hosts()
        let connections = await Self.connections(reporting: ["0.18.0", "0.19.0", "0.20.0"])
        let model = Self.model(
            latest: "0.20.0", store: store, tokens: tokens, connections: connections, dismissals: InMemoryHostServiceUpdateStore())
        model.load()

        await model.checkHostServiceVersions()

        let supportByName = Dictionary(uniqueKeysWithValues: model.hostPushes.map { ($0.name, $0.support) })
        #expect(supportByName["A Older"] == .needsHostService(version: "0.19.0", update: HostServiceUpdates.commands(installed: "0.18.0")))
        #expect(supportByName["B Same"] == .supported)
        #expect(supportByName["C Newer"] == .supported)
        #expect(supportByName["D SSH"] == .supported)
    }

    @Test("SSH 主機的通知也經主機服務(ADR-0018、#932):與 HTTPS 主機同一套種類可用性,不再要求「HTTPS 連線」")
    func sshHostPushGoesThroughHostService() async throws {
        let (store, tokens) = Self.hosts()
        let connections = await Self.connections(reporting: ["0.20.0", "0.20.0", "0.20.0"])
        let model = Self.model(
            latest: "0.20.0", store: store, tokens: tokens, connections: connections, dismissals: InMemoryHostServiceUpdateStore())
        model.load()
        await model.checkHostServiceVersions()

        let ssh = try #require(model.hostPushes.first { $0.name == "D SSH" })
        let https = try #require(model.hostPushes.first { $0.name == "B Same" })
        #expect(ssh.installsViaHostService)
        #expect(ssh.installsViaHostService == https.installsViaHostService)
        let choices = ssh.model.kindChoices(context: PushKindContext(
            installsViaHostService: ssh.installsViaHostService, hostServiceVersion: ssh.hostServiceVersion))
        #expect(!choices.contains { $0.availability == .needsHostService })
    }

    @Test("開啟通知時連不上主機服務:說白話下一步,不露出函式庫的錯誤字串(#932)")
    func pushFailureOverHostServiceIsPlain() {
        let unreachable = PushModel.describe(HostServiceError.unreachable)
        #expect(unreachable.contains("Couldn’t turn on notifications."))
        #expect(unreachable.contains("Make sure it’s awake"))
        let notInstalled = PushModel.describe(HostServiceBridgeError.notInstalled)
        #expect(notInstalled.contains("Install or Update the Host Service"))
    }

    @Test("通知區塊：這支裝置還沒配對的 HTTPS 主機要先配對(#295);配對後可開，主機服務太舊仍要更新")
    func pushNeedsPairingUntilPaired() async throws {
        let (store, _) = Self.hosts()
        let tokens = InMemoryDeviceTokenStore()
        let connections = await Self.connections(reporting: ["0.18.0", "0.19.0", "0.20.0"])
        let model = Self.model(
            latest: "0.20.0", store: store, tokens: tokens, connections: connections, dismissals: InMemoryHostServiceUpdateStore())
        model.load()
        await model.checkHostServiceVersions()

        let before = Dictionary(uniqueKeysWithValues: model.hostPushes.map { ($0.name, $0.support) })
        #expect(before["A Older"] == .needsPairing)
        #expect(before["B Same"] == .needsPairing)
        #expect(before["D SSH"] == .supported)

        // 在這支裝置配對(與主機頁的編輯器相同：先存權杖再存主機);存檔後主機連線重建，依序是 A、B。
        connections.connections = await Self.connections(reporting: ["0.18.0", "0.19.0"]).connections
        for name in ["A Older", "B Same"] {
            let host = try #require(store.hosts.first { $0.name == name })
            try tokens.setDeviceToken("token-\(name)", for: host.id)
            model.didSave(host)
        }
        await model.checkHostServiceVersions()

        let after = Dictionary(uniqueKeysWithValues: model.hostPushes.map { ($0.name, $0.support) })
        #expect(after["A Older"] == .needsHostService(version: "0.19.0", update: HostServiceUpdates.commands(installed: "0.18.0")))
        #expect(after["B Same"] == .supported)
    }

    @Test("關閉提示後同一個新版本不再出現(存在這支裝置);有更新的 Release 時再提示")
    func dismissedUpdateStaysHiddenUntilNewerRelease() async throws {
        let (store, tokens) = Self.hosts()
        let dismissals = InMemoryHostServiceUpdateStore()
        let model = Self.model(
            latest: "0.10.0", store: store, tokens: tokens,
            connections: await Self.connections(reporting: ["0.9.0", "0.10.0", "0.11.0"]), dismissals: dismissals)
        model.load()
        await model.checkHostServiceVersions()
        let older = try #require(model.rows.first { $0.title == "A Older" })

        model.dismissHostServiceUpdate(for: older.id)

        #expect(Self.updates(model).isEmpty)
        let reopened = Self.model(
            latest: "0.10.0", store: store, tokens: tokens,
            connections: await Self.connections(reporting: ["0.9.0", "0.10.0", "0.11.0"]), dismissals: dismissals)
        reopened.load()
        await reopened.checkHostServiceVersions()
        #expect(Self.updates(reopened).isEmpty)
        let newerRelease = Self.model(
            latest: "0.12.0", store: store, tokens: tokens,
            connections: await Self.connections(reporting: ["0.9.0", "0.10.0", "0.11.0"]), dismissals: dismissals)
        newerRelease.load()
        await newerRelease.checkHostServiceVersions()
        #expect(Self.updates(newerRelease) == ["A Older": "0.12.0", "B Same": "0.12.0", "C Newer": "0.12.0"])
    }

    @Test("取不到最新版本時不標示可更新(不誤報),主機服務版本照樣讀")
    func unknownLatestVersionOffersNothing() async {
        let (store, tokens) = Self.hosts()
        let model = Self.model(
            latest: nil, store: store, tokens: tokens,
            connections: await Self.connections(reporting: ["0.9.0", "0.10.0", "0.11.0"]), dismissals: InMemoryHostServiceUpdateStore())
        model.load()

        await model.checkHostServiceVersions()

        #expect(Self.updates(model).isEmpty)
        #expect(Self.versions(model)["A Older"] == "0.9.0")
    }

    @Test("主機列顯示 HTTPS 主機目前的主機服務版本;SSH 主機與還沒讀到的不顯示")
    func rowsShowCurrentHostServiceVersion() async {
        let (store, tokens) = Self.hosts()
        let model = Self.model(
            latest: "0.10.1", store: store, tokens: tokens,
            connections: await Self.connections(reporting: ["0.9.0", "0.10.1", "0.11.0"]), dismissals: InMemoryHostServiceUpdateStore())
        model.load()
        #expect(Self.versions(model).isEmpty)

        await model.checkHostServiceVersions()

        #expect(Self.versions(model) == ["A Older": "0.9.0", "B Same": "0.10.1", "C Newer": "0.11.0"])
    }

    @Test("查最新 Release 卡住時，主機服務版本照樣先讀到(不被 GitHub 拖住);查到後才標示可更新")
    func slowReleaseCheckDoesNotHoldBackHostVersions() async {
        let (store, tokens) = Self.hosts()
        let releases = GatedHostServiceReleases(latest: "0.10.1")
        let model = Self.model(
            releases: releases, store: store, tokens: tokens,
            connections: await Self.connections(reporting: ["0.9.0", "0.10.1", "0.11.0"]), dismissals: InMemoryHostServiceUpdateStore())
        model.load()

        let check = Task { await model.checkHostServiceVersions() }
        var waited = 0
        while Self.versions(model).count < 3, waited < 2_000 {
            try? await Task.sleep(for: .milliseconds(1))
            waited += 1
        }

        #expect(Self.versions(model) == ["A Older": "0.9.0", "B Same": "0.10.1", "C Newer": "0.11.0"])
        #expect(Self.updates(model).isEmpty)
        await releases.open()
        await check.value
        #expect(Self.updates(model) == ["A Older": "0.10.1"])
    }

    @Test("沒有可連線的主機時不查最新 Release(SSH 主機經橋接也算,#886)")
    func noConnectableHostsSkipsReleaseCheck() async {
        let store = MemoryHostStore()
        store.hosts = []
        let releases = CountingHostServiceReleases(latest: "0.10.1")
        let model = Self.model(
            releases: releases, store: store, tokens: InMemoryDeviceTokenStore(), connections: HostServiceConnections(),
            dismissals: InMemoryHostServiceUpdateStore())
        model.load()

        await model.checkHostServiceVersions()

        #expect(await releases.calls == 0)
    }

    @Test("0.5.0 起的主機服務提示執行 update 指令;0.4.x 以前沒有 update,提示重跑一行安裝指令")
    func updateCommandsDependOnInstalledVersion() {
        let reinstall = HostServiceUpdates.commands(installed: "0.4.1")
        #expect(reinstall == HostServiceUpdateCommands(
            installedVersion: "0.4.1", canUpdateItself: false,
            posix: HostServiceUpdates.posixInstallCommand, windows: HostServiceUpdates.windowsInstallCommand))
        for installed in ["0.5.0", "0.5", "0.6.2", "1.0.0-beta"] {
            #expect(HostServiceUpdates.commands(installed: installed) == HostServiceUpdateCommands(
                installedVersion: installed, canUpdateItself: true,
                posix: HostServiceUpdates.posixUpdateCommand, windows: HostServiceUpdates.windowsUpdateCommand))
        }
    }

    @Test("主機列帶著依該主機已安裝版本決定的更新指令")
    func rowsCarryUpdateCommandsForInstalledVersion() async {
        let (store, tokens) = Self.hosts()
        let model = Self.model(
            latest: "0.6.0", store: store, tokens: tokens,
            connections: await Self.connections(reporting: ["0.4.1", "0.5.0", "0.6.0"]), dismissals: InMemoryHostServiceUpdateStore())
        model.load()

        await model.checkHostServiceVersions()

        let commands = Dictionary(uniqueKeysWithValues: model.rows.compactMap { row in row.hostServiceUpdateCommands.map { (row.title, $0) } })
        #expect(commands == [
            "A Older": HostServiceUpdates.commands(installed: "0.4.1"),
            "B Same": HostServiceUpdates.commands(installed: "0.5.0"),
        ])
    }

    @Test("update 指令用安裝位置的完整路徑(安裝程式不改 PATH)")
    func updateCommandsUseInstalledProgramPath() {
        #expect(HostServiceUpdates.posixUpdateCommand == "~/.purrdr/host-service/bin/purrdr-host-service update")
        #expect(HostServiceUpdates.windowsUpdateCommand == #"& "$HOME\.purrdr\host-service\bin\purrdr-host-service.exe" update"#)
    }

    @Test("一行安裝指令從主機端 repo raychiutw/purrdr.host 的最新 Release 下載")
    func installCommandsDownloadFromPurrdrHostReleases() {
        let base = "https://github.com/raychiutw/purrdr.host/releases/latest/download/"
        #expect(HostServiceUpdates.posixInstallCommand == "curl -fsSL \(base)install.sh | sh")
        #expect(HostServiceUpdates.windowsInstallCommand == "irm \(base)install.ps1 | iex")
    }
}

/// 記下查了幾次最新版本。
private actor CountingHostServiceReleases: HostServiceReleaseSource {
    let latest: String?
    private(set) var calls = 0

    init(latest: String?) { self.latest = latest }

    func latestVersion() async -> String? {
        calls += 1
        return latest
    }
}

/// `open()` 之前查最新版本會一直等(模擬 GitHub 很慢或被擋)。
private actor GatedHostServiceReleases: HostServiceReleaseSource {
    let latest: String?
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(latest: String?) { self.latest = latest }

    func latestVersion() async -> String? {
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        return latest
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// 不跳權限、沒有 device token 的推播平台(只為了讓 `HostsModel` 有推播服務)。
@MainActor
private final class SilentPushPlatform: PushPlatform {
    func authorization() async -> PushAuthorization { .notDetermined }
    func requestAuthorization() async -> Bool { false }
    func deviceToken() async throws -> Data { throw CancellationError() }
    func openSettings() {}
}
