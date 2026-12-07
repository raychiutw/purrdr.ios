import Foundation
import PurrdrCore
import Testing
@testable import PurrdrFeatures

/// 多種連線方式時目前走哪一條(#899):換成連線用的設定、讀不到時依順序換路、連得上時探測更優先的路徑。
/// 時鐘與探測都是假的,沒有等待。
@MainActor
@Suite("主機連線路徑")
struct HostConnectionPathsTests {
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 2_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
    }

    final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var failing: [HostConfiguration.ConnectionMethod: any Error] = [:]
        private var tried: [HostConfiguration.ConnectionMethod] = []
        var attempts: [HostConfiguration.ConnectionMethod] { lock.withLock { tried } }
        func fail(_ method: HostConfiguration.ConnectionMethod, with error: any Error) { lock.withLock { failing[method] = error } }
        func heal(_ method: HostConfiguration.ConnectionMethod) { lock.withLock { failing[method] = nil } }
        func run(_ path: HostConfiguration.Connection) async throws {
            let error: (any Error)? = lock.withLock {
                tried.append(path.method)
                return failing[path.method]
            }
            if let error { throw error }
        }
    }

    static func host() -> HostConfiguration {
        let https = HostConfiguration.Connection.https(HostServiceAddress("studio.tail1234.ts.net")!)
        let ssh = HostConfiguration.Connection.tailscaleSSH(
            HostConfiguration.SSHSettings(endpoint: SSHEndpoint(host: "studio-mac", username: "ray")))
        return HostConfiguration(name: "Studio", connection: https, alternateConnections: [ssh])
    }

    @Test("沒記過目前路徑:用主要連線方式,設定原樣")
    func defaultsToPrimary() {
        let paths = HostConnectionPaths()
        let host = Self.host()
        #expect(paths.activeMethod(of: host) == .https)
        #expect(paths.effective(host) == host)
    }

    @Test("讀不到時依順序換路:換成備用的,連線用的設定把它排第一")
    func failingSwitchesToAlternate() async {
        let clock = Clock()
        let probe = Probe()
        let paths = HostConnectionPaths(now: { clock.now })
        let host = Self.host()
        probe.fail(.https, with: SSHConnectionError.connectionRefused)
        let method = await paths.evaluate(host: host, isFailing: true, probe: probe.run)
        #expect(method == .tailscaleSSH)
        #expect(paths.activeMethod(of: host) == .tailscaleSSH)
        #expect(paths.effective(host).connectionMethod == .tailscaleSSH)
        #expect(paths.effective(host).alternateConnections.map(\.method) == [.https])
    }

    @Test("認證失敗不換路")
    func authenticationFailureKeepsPath() async {
        let clock = Clock()
        let probe = Probe()
        let paths = HostConnectionPaths(now: { clock.now })
        let host = Self.host()
        probe.fail(.https, with: HostServiceError.deviceTokenInvalid)
        let method = await paths.evaluate(host: host, isFailing: true, probe: probe.run)
        #expect(method == nil)
        #expect(paths.activeMethod(of: host) == .https)
    }

    @Test("連得上時每 60 秒探測更優先的路徑,通了才換;探測不動現有的連線")
    func probesPreferredPathWhenOnline() async {
        let clock = Clock()
        let probe = Probe()
        let paths = HostConnectionPaths(now: { clock.now })
        let host = Self.host()
        probe.fail(.https, with: SSHConnectionError.connectionRefused)
        _ = await paths.evaluate(host: host, isFailing: true, probe: probe.run)
        // 冷卻中(5 分鐘):不探測。
        clock.advance(61)
        #expect(await paths.evaluate(host: host, isFailing: false, probe: probe.run) == nil)
        probe.heal(.https)
        clock.advance(300)
        #expect(await paths.evaluate(host: host, isFailing: false, probe: probe.run) == .https)
        #expect(paths.activeMethod(of: host) == .https)
    }

    @Test("只有一種連線方式:什麼都不做、不探測")
    func singlePathDoesNothing() async {
        let probe = Probe()
        let paths = HostConnectionPaths()
        let single = HostConfiguration(name: "Studio", hostService: HostServiceAddress("studio.tail1234.ts.net")!)
        #expect(await paths.evaluate(host: single, isFailing: true, probe: probe.run) == nil)
        #expect(probe.attempts.isEmpty)
        #expect(!paths.hasAlternatives(single))
    }

    @Test("設定改了(忘掉):目前路徑回到主要連線方式")
    func forgetResetsToPrimary() async {
        let clock = Clock()
        let probe = Probe()
        let paths = HostConnectionPaths(now: { clock.now })
        let host = Self.host()
        probe.fail(.https, with: SSHConnectionError.connectionRefused)
        _ = await paths.evaluate(host: host, isFailing: true, probe: probe.run)
        paths.forget(host.id)
        #expect(paths.activeMethod(of: host) == .https)
    }

    @Test("目前路徑已不在設定裡(被移除):回到主要連線方式")
    func removedActivePathFallsBackToPrimary() async {
        let clock = Clock()
        let probe = Probe()
        let paths = HostConnectionPaths(now: { clock.now })
        let host = Self.host()
        probe.fail(.https, with: SSHConnectionError.connectionRefused)
        _ = await paths.evaluate(host: host, isFailing: true, probe: probe.run)
        let removed = host.removingAlternate(.tailscaleSSH)
        #expect(paths.activeMethod(of: removed) == .https)
    }

    @Test("中繼額度用完:換成備用連線,留下失敗原因給畫面說明;原因取走後清掉(#980)")
    func relayQuotaSwitchesAndKeepsReason() async throws {
        let clock = Clock()
        let probe = Probe()
        let paths = HostConnectionPaths(now: { clock.now })
        let relay = HostConfiguration.Connection.relay(
            try #require(RelayAddress(keyHash: String(repeating: "ab", count: 32), hostPublicKey: String(repeating: "cd", count: 32))))
        let https = HostConfiguration.Connection.https(HostServiceAddress("studio.tail1234.ts.net")!)
        let host = HostConfiguration(name: "Studio", connection: relay, alternateConnections: [https])
        probe.fail(.relay, with: RelayConnectionError.quotaExhausted)

        let method = await paths.evaluate(host: host, isFailing: true, probe: probe.run)

        #expect(method == .https)
        #expect(paths.takeSwitchReason(of: host.id) as? RelayConnectionError == .quotaExhausted)
        #expect(paths.takeSwitchReason(of: host.id) == nil)
    }

    @Test("主機總覽:有備用連線方式時顯示目前經哪一條")
    func summaryShowsActiveRoute() {
        var overview = HostOverview(
            host: .host(UUID()), name: "Studio", icon: .default, status: .online, connection: .tailscaleSSH,
            herdrVersion: nil, address: nil, showsUsage: false, showsHostService: false, showsLoginShell: false,
            canShare: false, hasHostSettings: false, isSaved: true)
        #expect(!overview.connectionSummary.contains("Currently via"))
        overview.activeRoute = .tailscaleSSH
        #expect(overview.connectionSummary.contains("Tailscale SSH"))
    }
}
