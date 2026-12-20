#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 主機能力 adapter(#563):每種連線方式交出哪些能力、沒有的原因,以及成員只依能力組建立。
@MainActor
@Suite("主機能力 adapter")
struct HostAdaptersTests {
    static let sshHost = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "demo"), operatingSystem: .macOS)
    static let httpsHost = HostConfiguration(
        name: "Box", hostService: HostServiceAddress(host: "box.tail1234.ts.net", port: 443)!)

    func environment(connection: (any HostConnection)? = nil) -> HostAdapterEnvironment {
        let access = connection.map { fake in HostServiceAccess.ungated(tokens: InMemoryDeviceTokenStore()) { _, _ in fake } }
            ?? HostServiceAccess.ungated(tokens: InMemoryDeviceTokenStore())
        return HostAdapterEnvironment(
            makeChannel: { _, _, _ in InertHostChannel() }, credentials: HostCredentials(), hostService: access, pushService: nil,
            traffic: HostTrafficWiring(meter: { nil }), diagnostics: .system(category: "test"),
            recordOperatingSystem: { _, _ in }, consent: InMemoryHostWriteConsentStore(),
            leftoverClearers: HostLeftoverClearers.production)
    }

    @Test("SSH 主機:推播外掛、測試通知、資料夾、slash、session 狀態都經橋接的主機服務(#754、#783);做完再送看橋接連線有沒有")
    func sshOffersChannelCapabilities() {
        let caps = SSHHostAdapter(environment: environment()).capabilities(for: Self.sshHost)
        #expect(caps.pushInstaller.value != nil)
        #expect(caps.pushTestSender.value != nil)
        #expect(caps.sendWhenDone.value != nil, "SSH 橋接的主機服務連線有做完再送(B3)")
        #expect(caps.hostServiceConnection.value != nil)
    }

    @Test("SSH 橋接的主機服務連線握手帶 app 版本:否則主機只回舊版認得的錯誤碼,you_should_know_conflict 會變成 internal_error(#783)")
    func sshBridgeCarriesAppVersion() async {
        let access = HostServiceAccess.ungated(tokens: InMemoryDeviceTokenStore(), appVersion: "7.7.7")
        let adapter = SSHHostAdapter(environment: HostAdapterEnvironment(
            makeChannel: { _, _, _ in InertHostChannel() }, credentials: HostCredentials(), hostService: access, pushService: nil,
            traffic: HostTrafficWiring(meter: { nil }), diagnostics: .system(category: "test"),
            recordOperatingSystem: { _, _ in }, consent: InMemoryHostWriteConsentStore(),
            leftoverClearers: HostLeftoverClearers.production))
        let connection = adapter.capabilities(for: Self.sshHost).hostServiceConnection.value
        #expect(await connection?.handshakeAppVersion == "7.7.7")
    }

    @Test("SSH 主機的資料夾、slash 與 session 狀態不再跑 SSH 腳本,都是橋接的主機服務連線(#783);Antigravity 與 Claude 共用同一個讀法")
    func sshCapabilitiesUseHostService() {
        let caps = SSHHostAdapter(environment: environment()).capabilities(for: Self.sshHost)
        #expect(caps.folders is HostServiceNewChatFolders)
        #expect(caps.slashDiscovery.value is HTTPSHostConnection)
        #expect(caps.sessionStatus is HTTPSHostConnection)
    }

    @Test("SSH 主機的替身橋接連線(沒實作這些能力):每項都說明原因,不退回 SSH 腳本(#783)")
    func sshWithPlainBridgeExplainsGaps() {
        let environment = HostAdapterEnvironment(
            makeChannel: { _, _, _ in InertHostChannel() }, credentials: HostCredentials(),
            hostService: HostServiceAccess.ungated(
                tokens: InMemoryDeviceTokenStore(), makeConnection: { _, _ in FakeHostConnection() },
                makeBridgeConnection: { _, _ in FakeHostConnection() }),
            pushService: nil, traffic: HostTrafficWiring(meter: { nil }), diagnostics: .system(category: "test"),
            recordOperatingSystem: { _, _ in }, consent: InMemoryHostWriteConsentStore(),
            leftoverClearers: HostLeftoverClearers.production)
        let caps = SSHHostAdapter(environment: environment).capabilities(for: Self.sshHost)
        #expect(caps.folders is AbsolutePathNewChatFolders)
        #expect(caps.slashDiscovery.gap == .connectionLacksSupport)
        #expect(caps.pushInstaller.gap == .connectionLacksSupport)
        #expect(caps.pushTestSender.gap == .connectionLacksSupport)
        #expect(caps.sessionStatus is UnavailableSessionStatus)
    }

    @Test("HTTPS 主機:有 Send When Done、主機服務連線、推播外掛與測試通知")
    func httpsOffersHostServiceCapabilities() {
        let caps = HTTPSHostAdapter(environment: environment()).capabilities(for: Self.httpsHost)
        #expect(caps.sendWhenDone.value != nil)
        #expect(caps.hostServiceConnection.value != nil)
        #expect(caps.pushTestSender.value != nil)
        #expect(caps.pushInstaller.value != nil)
    }

    @Test("HTTPS 主機的替身連線(沒實作這些能力):每項都說明原因,不是安靜地少一個功能")
    func httpsWithPlainConnectionExplainsGaps() {
        let caps = HTTPSHostAdapter(environment: environment(connection: FakeHostConnection()))
            .capabilities(for: Self.httpsHost)
        #expect(caps.sendWhenDone.gap == .connectionLacksSupport)
        #expect(caps.pushTestSender.gap == .connectionLacksSupport)
        #expect(caps.hostServiceConnection.gap == .connectionLacksSupport)
    }

    @Test("主機設定的能力(You should know、Codex 啟動器):SSH 與 Demo 提供,HTTPS 不提供(#730)")
    func machineSettingsOfferedOnlyWithChannel() {
        let ssh = SSHHostAdapter(environment: environment()).capabilities(for: Self.sshHost)
        let https = HTTPSHostAdapter(environment: environment()).capabilities(for: Self.httpsHost)
        let httpsPlain = HTTPSHostAdapter(environment: environment(connection: FakeHostConnection())).capabilities(for: Self.httpsHost)
        let demo = DemoHostAdapter(channel: FakeHost(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore())
        #expect(ssh.machineSettings.value != nil)
        #expect(demo.demoHostCapabilities().machineSettings.value != nil)
        #expect(demo.companionCapabilities(channel: FakeHost()).machineSettings.value != nil)
        #expect(https.machineSettings.gap == .notOfferedByConnectionMethod)
        #expect(httpsPlain.machineSettings.gap == .notOfferedByConnectionMethod)
        #expect(https.leftoverClearers.count == 2)
        #expect(httpsPlain.leftoverClearers.isEmpty)
        #expect(ssh.leftoverClearers.contains { $0 is HostServiceThemeReference })
        #expect(ssh.leftoverClearers.contains { $0 is HostServiceCodexLauncherCleaner })
    }

    @Test("註記、Agent 偵測、模型目錄經主機服務(#783):SSH 與 HTTPS 都有;替身連線說明原因;Demo 照常有")
    func hostServiceBackedCapabilities() {
        let ssh = SSHHostAdapter(environment: environment()).capabilities(for: Self.sshHost)
        let https = HTTPSHostAdapter(environment: environment()).capabilities(for: Self.httpsHost)
        let httpsPlain = HTTPSHostAdapter(environment: environment(connection: FakeHostConnection())).capabilities(for: Self.httpsHost)
        for caps in [ssh, https] {
            #expect(caps.youShouldKnow.value is HostServiceYouShouldKnow)
            #expect(caps.agentDetector.value is HTTPSHostConnection)
            #expect(caps.modelCatalog.value is HostServiceModelCatalogReader)
        }
        #expect(httpsPlain.youShouldKnow.gap == .connectionLacksSupport)
        #expect(httpsPlain.agentDetector.gap == .connectionLacksSupport)
        #expect(httpsPlain.modelCatalog.gap == .connectionLacksSupport)
    }

    @Test("成員:設定頁的 You should know 經主機服務(#783),SSH 與 HTTPS 一樣;聊天也有註記")
    func memberOffersHostServiceSettings() {
        func member(_ host: HostConfiguration, _ caps: HostCapabilities) -> HostMember {
            var environment = HostMemberEnvironment.inert
            let roster = HostRoster(store: EphemeralHostStore(hosts: [host]), hostIcons: InMemoryHostIconStore(), companions: [])
            try? roster.reload()
            environment.roster = roster
            return HostMember(
                host: .host(host.id), hostID: host.id.uuidString, capabilities: caps, preferences: InMemoryChatPreferencesStore(),
                push: nil, environment: environment)
        }
        let https = member(Self.httpsHost, HTTPSHostAdapter(environment: environment()).capabilities(for: Self.httpsHost))
        let httpsSettings = https.settings()
        #expect(httpsSettings != nil, "用量擷取仍在設定頁")
        #expect(httpsSettings?.youShouldKnow != nil, "註記經主機服務,HTTPS 也有")
        #expect(!https.offersMachineSettings)
        #expect(https.conversation(ChatRoute(host: .host(Self.httpsHost.id), paneID: "w1:p1"), sessionID: nil).youShouldKnow != nil)

        let ssh = member(Self.sshHost, SSHHostAdapter(environment: environment()).capabilities(for: Self.sshHost))
        let sshSettings = ssh.settings()
        #expect(sshSettings?.youShouldKnow != nil)
        #expect(ssh.offersMachineSettings)
        #expect(ssh.conversation(ChatRoute(host: .host(Self.sshHost.id), paneID: "w1:p1"), sessionID: nil).youShouldKnow != nil)
    }

    @Test("Claude 的 slash 清單:SSH、Demo 與 HTTPS 都經主機服務連線;替身連線與沒有傳輸的 Demo 說明原因,不跑 SSH 腳本(#733、#783)")
    func slashDiscoveryCapability() {
        #expect(SSHHostAdapter(environment: environment()).capabilities(for: Self.sshHost).slashDiscovery.value != nil)
        #expect(HTTPSHostAdapter(environment: environment()).capabilities(for: Self.httpsHost).slashDiscovery.value != nil)
        #expect(
            HTTPSHostAdapter(environment: environment(connection: FakeHostConnection())).capabilities(for: Self.httpsHost)
                .slashDiscovery.gap == .connectionLacksSupport)
        let demo = DemoHostAdapter(channel: FakeHost(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore())
        #expect(demo.demoHostCapabilities().slashDiscovery.gap == .demoHost)
        let demoWithService = DemoHostAdapter(
            channel: FakeHost(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore(),
            hostServiceTransport: InMemoryHostService())
        #expect(demoWithService.demoHostCapabilities().slashDiscovery.value is HTTPSHostConnection)
        #expect(demoWithService.companionCapabilities(channel: FakeHost(), hostService: InMemoryHostService()).slashDiscovery.value is HTTPSHostConnection)
    }

    /// #783 刪了 SSH 的資料夾腳本後,Demo 的新增聊天也要經主機服務的 `directory.list` 瀏覽資料夾(App Review 靠 Demo 試用)。
    @Test("Demo 主機的新增聊天可以在主機上選資料夾(經主機服務的 directory.list)")
    func demoNewChatBrowsesFolders() async {
        let demo = DemoHostAdapter(
            channel: FakeHost(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore(),
            hostServiceTransport: InMemoryHostService())
        let folders = demo.demoHostCapabilities().folders
        #expect(folders is HostServiceNewChatFolders)
    }

    @Test("Demo 主機的推播外掛經主機服務的 push.*(#783);沒有傳輸時說明原因,不在通道上跑 herdr plugin")
    func demoPushInstallerUsesHostService() {
        let demo = DemoHostAdapter(
            channel: FakeHost(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore(),
            hostServiceTransport: InMemoryHostService())
        let caps = demo.demoHostCapabilities()
        #expect(caps.pushInstaller.value != nil)
        #expect(caps.pushTestSender.gap == .demoHost)
        #expect(caps.sessionStatus is HTTPSHostConnection)
        let plain = DemoHostAdapter(channel: FakeHost(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore())
        #expect(plain.demoHostCapabilities().pushInstaller.gap == .demoHost)
        #expect(plain.demoHostCapabilities().sessionStatus is UnavailableSessionStatus)
    }

    @Test("HTTPS 連線以主機 id 重用;丟掉後重新建立")
    func httpsReusesConnectionPerHost() async throws {
        let adapter = HTTPSHostAdapter(environment: environment())
        let first = try #require(adapter.connection(for: Self.httpsHost))
        #expect(try #require(adapter.connection(for: Self.httpsHost)) as AnyObject === first as AnyObject)
        await adapter.drop(Self.httpsHost.id)?.value
        #expect(try #require(adapter.connection(for: Self.httpsHost)) as AnyObject !== first as AnyObject)
    }

    @Test("SSH 通道以主機 id 重用,並能列出給喚醒探測")
    func sshReusesChannelPerHost() {
        let adapter = SSHHostAdapter(environment: environment())
        _ = adapter.capabilities(for: Self.sshHost)
        _ = adapter.capabilities(for: Self.sshHost)
        #expect(adapter.liveChannels.keys.contains(Self.sshHost.id))
        #expect(adapter.liveChannels.count == 1)
    }

    @Test("Demo 主機:沒有真的後端,沒有的能力原因是 demoHost")
    func demoExplainsGaps() {
        let adapter = DemoHostAdapter(channel: FakeHost(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore())
        for caps in [adapter.demoHostCapabilities(), adapter.companionCapabilities(channel: FakeHost())] {
            #expect(caps.pushTestSender.gap == .demoHost)
            #expect(caps.sendWhenDone.gap == .demoHost)
            #expect(caps.hostServiceConnection.gap == .demoHost)
            #expect(caps.pushInstaller.gap == .demoHost)
            #expect(caps.slashDiscovery.gap == .demoHost)
        }
    }

    @Test("成員以假能力組建立:沒有的能力在成員上就是沒有,不經連線方式判斷")
    func memberBuildsFromCapabilitiesOnly() {
        var caps = SSHHostAdapter(environment: environment()).capabilities(for: Self.sshHost)
        caps.sendWhenDone = .unavailable(.connectionLacksSupport)
        let member = HostMember(
            host: .host(Self.sshHost.id), hostID: Self.sshHost.id.uuidString, capabilities: caps,
            preferences: InMemoryChatPreferencesStore(), push: nil)
        #expect(member.sendWhenDoneHost == nil)
        #expect(member.capabilities.sendWhenDone.gap == .connectionLacksSupport)
    }

    @Test("連線方式固定的性質由 adapter 回答:是否經主機服務")
    func adaptersAnswerConnectionTraits() {
        let ssh = SSHHostAdapter(environment: environment())
        let https = HTTPSHostAdapter(environment: environment())
        #expect(ssh.traits.usesHostService == false)
        #expect(https.traits.usesHostService)
    }

    @Test("清單列的位址:SSH 是 帳號@主機:埠,HTTPS 是主機服務位址")
    func adaptersDescribeAddress() {
        #expect(SSHHostAdapter(environment: environment()).addressDescription(of: Self.sshHost) == "demo@studio-mac:22")
        #expect(
            HTTPSHostAdapter(environment: environment()).addressDescription(of: Self.httpsHost)
                == Self.httpsHost.hostService?.description)
    }

    @Test("成員的新增聊天資料夾來自能力組:HTTPS 與 SSH 都經主機服務,只收完整路徑要先確認版本")
    func memberFoldersComeFromCapabilities() {
        let https = HTTPSHostAdapter(environment: environment()).capabilities(for: Self.httpsHost)
        let member = HostMember(
            host: .host(Self.httpsHost.id), hostID: Self.httpsHost.id.uuidString, capabilities: https,
            preferences: InMemoryChatPreferencesStore(), push: nil)
        #expect(member.capabilities.folders.canBrowse == false)
        // SSH 主機的資料夾也經主機服務(#783):版本確認後才能瀏覽,與 HTTPS 同一套。
        let ssh = SSHHostAdapter(environment: environment()).capabilities(for: Self.sshHost)
        #expect(ssh.folders.canBrowse == false)
        #expect(ssh.folders is HostServiceNewChatFolders)
    }
}
#endif
