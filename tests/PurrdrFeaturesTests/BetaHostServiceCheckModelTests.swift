import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 依頻道給不同最新版本的來源。
private struct ChannelReleases: HostServiceReleaseSource {
    let stable: String?
    let beta: String?
    func latestVersion() async -> String? { stable }
    func latestVersion(channel: HostUpdateChannel) async -> String? { channel == .beta ? beta : stable }
}

/// 回報指定版本與頻道的主機服務連線。
private struct BetaManagedConnection: ForwardingHostConnection, HostServiceManaging {
    let base: any HostConnection
    let version: String
    let channel: HostUpdateChannel?
    func hostServiceVersion() async throws -> String? { version }
    func hostServiceUpdateStatus() async throws -> HostServiceUpdateStatus {
        HostServiceUpdateStatus(installedVersion: version, updateAvailable: false, autoUpdate: true, channel: channel)
    }
    func updateHostService() async throws -> HostServiceUpdateStart { .upToDate(version: version) }
    func setHostServiceAutoUpdate(_ enabled: Bool) async throws -> Bool { enabled }
    func reconnectForHostServiceVersion() async throws -> String? { version }
}

@MainActor
@Suite("beta app 啟動檢查主機服務(#962)")
struct BetaHostServiceCheckModelTests {
    static func model(app: AppEnvironment, installed: String, channel: HostUpdateChannel?) async -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [HostConfiguration(name: "Studio", hostService: HostServiceAddress("studio.tail1234.ts.net")!)]
        let tokens = InMemoryDeviceTokenStore(tokens: Dictionary(uniqueKeysWithValues: store.hosts.map { ($0.id, "token-saved") }))
        let connections = HostServiceConnections()
        connections.connections = [BetaManagedConnection(base: FakeHostConnection(), version: installed, channel: channel)]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: connections.access(tokens: tokens),
            hostServiceUpdates: HostServiceUpdates(
                releases: ChannelReleases(stable: "0.22.0", beta: "0.23.0-beta.2"), appEnvironment: app,
                store: InMemoryHostServiceUpdateStore()),
            push: HostServiceUpdateTests.pushService(), makeChannel: ChannelFactory().make)
        model.load()
        await model.checkHostServiceVersions()
        return model
    }

    @Test("beta app:beta 頻道的主機落後最新 beta 就提示")
    func betaAppOffersBeta() async {
        let model = await Self.model(app: .beta, installed: "0.23.0-beta.1", channel: .beta)
        #expect(model.rows.first?.hostServiceUpdate == "0.23.0-beta.2")
    }

    @Test("從 app 更新成功後,剛裝好的 beta 不再提示")
    func offerClearsAfterUpdate() async throws {
        let model = await Self.model(app: .beta, installed: "0.23.0-beta.1", channel: .beta)
        let id = try #require(model.rows.first { $0.hostServiceUpdate == "0.23.0-beta.2" }).id

        await model.hostServiceDidUpdate(id, to: "0.23.0-beta.2")

        #expect(model.rows.first { $0.id == id }?.hostServiceUpdate == nil)
    }

    @Test("beta app:stable 頻道的主機不拿 beta 比較(已是最新正式版就不提示)")
    func betaAppIgnoresStableHost() async {
        let model = await Self.model(app: .beta, installed: "0.22.0", channel: .stable)
        #expect(model.rows.first?.hostServiceUpdate == nil)
    }

    @Test("正式 app:beta 頻道的主機也不提示 beta")
    func productionAppNeverOffersBeta() async {
        let model = await Self.model(app: .production, installed: "0.23.0-beta.1", channel: .beta)
        #expect(model.rows.first?.hostServiceUpdate == nil)
    }
}
