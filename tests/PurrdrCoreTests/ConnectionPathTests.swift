import Foundation
import PurrdrCore
import Testing

/// 多路徑撥號(#899):順序嘗試、認證失敗不換路、冷卻、切換不中斷。時間全由假時鐘給,沒有等待。
@Suite("連線多路徑")
struct ConnectionPathTests {
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
    }

    final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var failing: [HostConfiguration.ConnectionMethod: any Error] = [:]
        private var tried: [HostConfiguration.ConnectionMethod] = []
        var attempts: [HostConfiguration.ConnectionMethod] { lock.withLock { tried } }
        func fail(_ method: HostConfiguration.ConnectionMethod, with error: any Error) { lock.withLock { failing[method] = error } }
        func heal(_ method: HostConfiguration.ConnectionMethod) { lock.withLock { failing[method] = nil } }
        func attempt(_ path: HostConfiguration.Connection) async throws {
            let error: (any Error)? = lock.withLock {
                tried.append(path.method)
                return failing[path.method]
            }
            if let error { throw error }
        }
    }

    static let https = HostConfiguration.Connection.https(HostServiceAddress("studio.tail1234.ts.net")!)
    static let ssh = HostConfiguration.Connection.tailscaleSSH(
        HostConfiguration.SSHSettings(endpoint: SSHEndpoint(host: "studio-mac", username: "ray")))
    static let paths: [HostConfiguration.Connection] = [https, ssh]

    func make() -> (ConnectionPathSelector, Clock, Script) {
        let clock = Clock()
        return (ConnectionPathSelector(now: { clock.now }), clock, Script())
    }

    @Test("依順序嘗試:第一條通就不試後面")
    func firstPathWins() async throws {
        let (selector, _, script) = make()
        let chosen = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        #expect(chosen.method == .https)
        #expect(script.attempts == [.https])
    }

    @Test("第一條不通換第二條")
    func fallsBack() async throws {
        let (selector, _, script) = make()
        script.fail(.https, with: SSHConnectionError.connectionRefused)
        let chosen = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        #expect(chosen.method == .tailscaleSSH)
        #expect(script.attempts == [.https, .tailscaleSSH])
    }

    @Test("認證失敗不換路")
    func authenticationFailureDoesNotFallBack() async {
        let (selector, _, script) = make()
        script.fail(.https, with: HostServiceError.deviceTokenInvalid)
        await #expect(throws: HostServiceError.deviceTokenInvalid) {
            _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        }
        #expect(script.attempts == [.https])
    }

    @Test("主機身分變更不換路")
    func identityChangeDoesNotFallBack() async {
        let (selector, _, script) = make()
        script.fail(.https, with: HostServiceError.hostIdentityInvalid)
        await #expect(throws: HostServiceError.hostIdentityInvalid) {
            _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        }
        #expect(script.attempts == [.https])
    }

    @Test("全部不通:丟出優先順序最高那條的錯誤")
    func allFailThrowsPrimaryError() async {
        let (selector, _, script) = make()
        script.fail(.https, with: SSHConnectionError.hostNotFound)
        script.fail(.tailscaleSSH, with: SSHConnectionError.connectionRefused)
        await #expect(throws: SSHConnectionError.hostNotFound) {
            _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        }
    }

    @Test("失敗的路徑冷卻 5 分鐘:期間重撥直接跳過,過了才再試")
    func failedPathCoolsDown() async throws {
        let (selector, clock, script) = make()
        script.fail(.https, with: SSHConnectionError.connectionRefused)
        _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        script.heal(.https)
        clock.advance(299)
        let during = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        #expect(during.method == .tailscaleSSH)
        #expect(script.attempts == [.https, .tailscaleSSH, .tailscaleSSH])
        clock.advance(2)
        let after = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        #expect(after.method == .https)
    }

    @Test("全部在冷卻時仍照原順序試")
    func allCoolingStillDials() async throws {
        let (selector, _, script) = make()
        script.fail(.https, with: SSHConnectionError.connectionRefused)
        script.fail(.tailscaleSSH, with: SSHConnectionError.connectionRefused)
        _ = try? await selector.dial(paths: Self.paths, attempt: script.attempt)
        script.heal(.tailscaleSSH)
        let chosen = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        #expect(chosen.method == .tailscaleSSH)
    }

    @Test("連上後每 60 秒探測更優先的路徑,通了才回傳")
    func probesBetterPathEverySixtySeconds() async throws {
        let (selector, clock, script) = make()
        script.fail(.https, with: SSHConnectionError.connectionRefused)
        _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        script.heal(.https)
        // 冷卻中(剛失敗)不探測。
        clock.advance(61)
        let cooling = await selector.probeBetterPath(paths: Self.paths, attempt: script.attempt)
        #expect(cooling == nil)
        // 冷卻過了、也過了檢查間隔:探測通了就切換。
        clock.advance(300)
        let better = await selector.probeBetterPath(paths: Self.paths, attempt: script.attempt)
        #expect(better?.method == .https)
        #expect(await selector.active == .https)
    }

    @Test("檢查間隔內不重複探測")
    func probeRespectsInterval() async throws {
        let (selector, clock, script) = make()
        script.fail(.https, with: SSHConnectionError.connectionRefused)
        _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        clock.advance(301)
        _ = await selector.probeBetterPath(paths: Self.paths, attempt: script.attempt)
        let probes = script.attempts.count
        script.heal(.https)
        clock.advance(30)
        #expect(await selector.probeBetterPath(paths: Self.paths, attempt: script.attempt) == nil)
        #expect(script.attempts.count == probes)
    }

    @Test("探測失敗:不切換、目前路徑不變")
    func failedProbeKeepsCurrentPath() async throws {
        let (selector, clock, script) = make()
        script.fail(.https, with: SSHConnectionError.connectionRefused)
        _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        clock.advance(301)
        let result = await selector.probeBetterPath(paths: Self.paths, attempt: script.attempt)
        #expect(result == nil)
        #expect(await selector.active == .tailscaleSSH)
    }

    @Test("已在最優先路徑時不探測")
    func noProbeOnPreferredPath() async throws {
        let (selector, clock, script) = make()
        _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        clock.advance(120)
        #expect(await selector.probeBetterPath(paths: Self.paths, attempt: script.attempt) == nil)
        #expect(script.attempts == [.https])
    }

    @Test("探測遇到認證失敗:不切換")
    func probeAuthenticationFailureDoesNotSwitch() async throws {
        let (selector, clock, script) = make()
        script.fail(.https, with: SSHConnectionError.connectionRefused)
        _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        clock.advance(301)
        script.fail(.https, with: HostServiceError.deviceTokenRevoked)
        #expect(await selector.probeBetterPath(paths: Self.paths, attempt: script.attempt) == nil)
        #expect(await selector.active == .tailscaleSSH)
    }

    @Test("沿用中的路徑(adopt)也會被探測更優先的路徑")
    func adoptedPathIsProbed() async {
        let (selector, _, script) = make()
        await selector.adopt(.tailscaleSSH)
        let better = await selector.probeBetterPath(paths: Self.paths, attempt: script.attempt)
        #expect(better?.method == .https)
    }

    @Test("連線中失敗回報後進冷卻")
    func reportedFailureCoolsDown() async throws {
        let (selector, _, script) = make()
        _ = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        await selector.reportFailure(of: .https)
        let chosen = try await selector.dial(paths: Self.paths, attempt: script.attempt)
        #expect(chosen.method == .tailscaleSSH)
    }
}
