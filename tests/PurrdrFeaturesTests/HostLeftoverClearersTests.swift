#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 連線建立後的舊物清除只有一個機制(能力組的 `leftoverClearers`):每一種清除各跑一次,新增一種只改一處。
@MainActor
@Suite("連線後清除:能力組單一清單")
struct HostLeftoverClearersTests {
    static let host = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio", username: "demo"), operatingSystem: .macOS,
        hostKeyPin: HostKeyFingerprint(stored: "COBpO4JIzmE5SXJiDiFEv8QW0IgLEE4H3vB2W6wHLww")!)

    @Test("能力組的兩種清除在連線建立後各跑一次")
    func eachClearerRunsOnceAfterConnecting() async {
        let theme = CountingClearer()
        let launcher = CountingClearer()
        var caps = ChannelCapabilities.make(
            channel: UnsupportedHostChannel(), connection: FakeHostConnection(), hostName: "Studio",
            consent: InMemoryHostWriteConsentStore())
        caps.leftoverClearers = [theme, launcher]
        let member = HostMember(
            host: .host(Self.host.id), hostID: Self.host.id.uuidString, capabilities: caps,
            preferences: InMemoryChatPreferencesStore(), push: nil)

        member.connectionEstablished()
        await member.connectionCleanups?.value

        #expect(theme.removeCount == 1)
        #expect(launcher.removeCount == 1)
    }

    @Test("正式組合下 SSH 主機(橋接是主機服務連線):連線建立後主題參考檔與 Codex 啟動器兩種清除都跑")
    func sshPathRunsBothClearersWithProductionFactory() async {
        let service = InMemoryHostService(features: ["herdr_theme", "codex_launcher"]) { message in
            switch message {
            case .themeReferenceStatus(let r): [.themeReferenceStatusResult(.init(requestId: r.requestId, installed: true))]
            case .themeReferenceRemove(let r): [.themeReferenceRemoveResult(.init(requestId: r.requestId, installed: false))]
            case .codexLauncherStatus(let r): [.codexLauncherStatusResult(.init(requestId: r.requestId, installed: true, supported: true))]
            case .codexLauncherRemove(let r): [.codexLauncherRemoveResult(.init(requestId: r.requestId, installed: false, supported: true))]
            default: []
            }
        }
        let bridges = BridgesByAddress(["studio": HTTPSHostConnection(transport: service, deviceToken: { "token" })])
        let store = MemoryHostStore()
        store.hosts = [Self.host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: bridges.access(),
            leftoverClearers: HostLeftoverClearers.production, makeChannel: bridges.make)
        model.load()
        let member = model.member(for: .host(Self.host.id))

        member.connectionEstablished()
        await member.connectionCleanups?.value

        #expect(service.requests(of: "theme_reference.remove").count == 1)
        #expect(service.requests(of: "codex_launcher.remove").count == 1)
    }

    @Test("標準的主機服務連線帶出主題參考檔與 Codex 啟動器兩種清除")
    func standardClearersCoverBothKinds() {
        let https = HTTPSHostConnection(transport: InMemoryHostService(), deviceToken: { "token" })
        let clearers = HostLeftoverClearers.standard(connection: https)
        #expect(clearers.count == 2)
        #expect(clearers.contains { $0 is HostServiceThemeReference })
        #expect(clearers.contains { $0 is HostServiceCodexLauncherCleaner })
    }
}

private final class CountingClearer: HostLeftoverClearing {
    private let removes = Mutex(0)
    var removeCount: Int { removes.withLock { $0 } }
    func isInstalled() async throws -> Bool { true }
    func remove() async throws { removes.withLock { $0 += 1 } }
}
#endif
