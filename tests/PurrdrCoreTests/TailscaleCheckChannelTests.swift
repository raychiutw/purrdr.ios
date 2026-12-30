import Foundation
import NIOCore
import NIOPosix
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// Tailscale SSH check mode 經真 SSH 通道：對本機測試用 SSH 伺服器，伺服器依文件模擬 Tailscale 的行為
/// (先送認證橫幅帶驗證網址，不回覆認證結果，等使用者驗證完才放行)。
@Suite("Tailscale SSH check mode")
struct TailscaleCheckChannelTests {
    static let banner = Fixtures.tailscaleBanner("check-mode.banner.txt")
    static let url = URL(string: "https://login.tailscale.com/a/1a2b3c4d5e6f7")!

    @Test("要求重新驗證：回報驗證網址、等待期間不受握手期限限制，驗證完指令自動繼續")
    func waitsForCheckThenRuns() async throws {
        // 期限由手動時鐘推進：機器忙(驗證網址晚到)也不會在網址送到前就逾時。
        let server = try await TestSSHServer.start(auth: { _ in
            .check(banner: Self.banner, bannerDelay: .milliseconds(1500), then: .approveOnRequest)
        }) {
            _ in .reply(stdout: "ok")
        }
        defer { server.stop() }
        let prompts = PromptLog()
        let clock = ManualSSHClock()
        let channel = SSHHostChannel(
            endpoint: server.endpoint, hostKeyPin: server.fingerprint,
            timeouts: SSHTimeouts(handshake: .seconds(1)), tailscaleCheck: prompts.observe, scheduler: clock)

        let pending = Task { try await collect(channel.execute("x")) }
        _ = try await prompts.firstPrompt()
        // 等驗證時過了握手期限：仍套用握手期限的話這裡就會逾時。
        await clock.advance(by: .seconds(2))
        server.approveChecks()
        let result = try await pending.value

        #expect(result.stdout == "ok")
        try await waitUntil { prompts.urls.count >= 2 }  // 清除提示經背景佇列(#470)
        #expect(prompts.urls == [Self.url, nil], "先顯示驗證網址，完成後收起")
        #expect(prompts.prompts.compactMap { $0 }.map(\.endpoint) == [server.endpoint], "寫出是哪一台主機要求")
        #expect(prompts.endedIDs.withLock { $0 } == prompts.prompts.compactMap { $0?.id }, "結束的就是那一個")
        #expect(server.snapshot.connections == 1)
        #expect(server.snapshot.commands == ["x"])
        await channel.disconnect()
    }

    @Test("網址不是官方的:照樣回報在等(沒有可開啟的網址),可以取消;診斷事件不帶網址")
    func unofficialAddressHasNoURL() async throws {
        let banner = "# To authenticate, visit: https://login.tailscale.com.example.com/a/s3cr3tc0de\n"
        let server = try await TestSSHServer.start(auth: { _ in .check(banner: banner, then: .hold) }) { _ in .reply() }
        defer { server.stop() }
        let prompts = PromptLog()
        let events = Mutex<[String]>([])
        let channel = SSHHostChannel(
            endpoint: server.endpoint, hostKeyPin: server.fingerprint, tailscaleCheck: prompts.observe,
            diagnostics: { event in events.withLock { $0.append(String(reflecting: event)) } })

        let pending = Task { try await channel.execute("x") }
        let prompt = try await prompts.firstPrompt()
        #expect(prompt.url == nil)
        await prompt.cancel()

        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { _ = try await pending.value }
        #expect(events.withLock { $0.allSatisfy { !$0.contains("s3cr3tc0de") } })
    }

    @Test("驗證網址的觀察者不在 event loop 上執行(#470)")
    func checkObserverNeverRunsOnEventLoop() async throws {
        let server = try await TestSSHServer.start(auth: { _ in .check(banner: Self.banner, then: .hold) }) { _ in .reply() }
        defer { server.stop() }
        let calls = Mutex<(total: Int, onLoop: Int)>((0, 0))
        let channel = SSHHostChannel(
            endpoint: server.endpoint, hostKeyPin: server.fingerprint,
            tailscaleCheck: { _ in
                let onLoop = MultiThreadedEventLoopGroup.currentEventLoop != nil
                calls.withLock { $0.total += 1; if onLoop { $0.onLoop += 1 } }
            })

        let pending = Task { try await channel.execute("x") }
        try await waitUntil { calls.withLock { $0.total } >= 1 }
        pending.cancel()
        #expect(calls.withLock { $0.onLoop } == 0)
        await channel.disconnect()
    }

    @Test("等待驗證期間可以取消：關掉連線、指令不送出，回報「已取消」")
    func cancelWhileWaiting() async throws {
        let server = try await TestSSHServer.start(auth: { _ in .check(banner: Self.banner, then: .hold) }) { _ in .reply() }
        defer { server.stop() }
        let prompts = PromptLog()
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint, tailscaleCheck: prompts.observe)

        let pending = Task { try await channel.execute("x") }
        let prompt = try await prompts.firstPrompt()
        #expect(prompt.url == Self.url)
        await prompt.cancel()

        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { _ = try await pending.value }
        try await waitUntil { prompts.urls.count >= 2 }
        #expect(prompts.urls == [Self.url, nil])
        #expect(server.snapshot.commands.isEmpty)
        try await waitUntil { server.snapshot.disconnections == 1 }
    }

    @Test("取消後同一條通道的其他指令不再撥號、不再叫出驗證提示(#831)")
    func cancelledCheckDoesNotRedial() async throws {
        let server = try await TestSSHServer.start(auth: { _ in .check(banner: Self.banner, then: .hold) }) { _ in .reply() }
        defer { server.stop() }
        let prompts = PromptLog(cancellingLaterPrompts: true)
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint, tailscaleCheck: prompts.observe)

        let pending = Task { try await channel.execute("x") }
        try await prompts.firstPrompt().cancel()
        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { _ = try await pending.value }

        // 其他功能(預覽、註記、主題…)接著送指令:不重撥、不再出現提示,直接回「已取消」。
        // 網路切換、回前景丟掉連線(`disconnect`)也不算使用者重試。又出現提示就替它按取消,測試才不會一直等。
        let requests: [@Sendable () async throws -> Void] = [
            { _ = try await channel.execute("y") },
            { _ = try await channel.execute("z") },
            { await channel.disconnect(); _ = try await channel.execute("w") },
        ]
        for request in requests {
            await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { try await request() }
        }
        try await waitUntil { prompts.urls.count >= 2 }
        #expect(prompts.urls == [Self.url, nil])
        #expect(server.snapshot.connections == 1)
        #expect(server.snapshot.commands.isEmpty)

        // 使用者按「再試一次」:下一個指令才重新撥號、再叫出驗證。
        await channel.allowTailscaleCheckRetry()
        let retried = Task { try await channel.execute("again") }
        try await waitUntil { prompts.prompts.compactMap { $0 }.count == 2 }
        await prompts.prompts.compactMap { $0 }.last?.cancel()
        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { try await retried.value }
        #expect(server.snapshot.connections == 2)
    }

    @Test("等待驗證時連線斷了(例如 app 在背景被關掉 socket):自動重新撥號，驗證過後指令只送一次")
    func redialsWhenDroppedWhileWaiting() async throws {
        let server = try await TestSSHServer.start(auth: { connection in
            connection == 1 ? .check(banner: Self.banner, then: .drop(after: .milliseconds(200))) : .accept
        }) { _ in .reply(stdout: "ok") }
        defer { server.stop() }
        let prompts = PromptLog()
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint, tailscaleCheck: prompts.observe)

        let result = try await collect(channel.execute("x"))

        #expect(result.stdout == "ok")
        #expect(server.snapshot.connections == 2)
        #expect(server.snapshot.commands == ["x"])
        try await waitUntil { prompts.urls.count >= 2 }
        #expect(prompts.urls == [Self.url, nil])
        await channel.disconnect()
    }

    @Test("驗證被拒：回報登入失敗，不重撥")
    func deniedAfterCheck() async throws {
        let server = try await TestSSHServer.start(auth: { _ in .check(banner: Self.banner, then: .deny(after: .milliseconds(100))) }) {
            _ in .reply()
        }
        defer { server.stop() }
        let prompts = PromptLog()
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint, tailscaleCheck: prompts.observe)

        await #expect(throws: SSHConnectionError.authenticationFailed) { _ = try await channel.execute("x") }
        #expect(server.snapshot.connections == 1)
        try await waitUntil { prompts.urls.count >= 2 }
        #expect(prompts.urls == [Self.url, nil])
    }

    @Test("一直沒驗證：等到 check mode 的期限就結束，不會永遠等")
    func checkTimesOut() async throws {
        let server = try await TestSSHServer.start(auth: { _ in .check(banner: Self.banner, then: .hold) }) { _ in .reply() }
        defer { server.stop() }
        let prompts = PromptLog()
        let clock = ManualSSHClock()
        let channel = SSHHostChannel(
            endpoint: server.endpoint, hostKeyPin: server.fingerprint,
            timeouts: SSHTimeouts(handshake: .seconds(1), tailscaleCheck: .seconds(5)), tailscaleCheck: prompts.observe,
            scheduler: clock)

        let pending = Task { try await channel.execute("x") }
        _ = try await prompts.firstPrompt()
        await clock.advance(by: .seconds(5))

        await #expect(throws: SSHConnectionError.tailscaleCheckTimedOut) { _ = try await pending.value }
        #expect(server.snapshot.connections == 1)
        try await waitUntil { prompts.urls.count >= 2 }
        #expect(prompts.urls == [Self.url, nil])
        try await waitUntil { server.snapshot.disconnections == 1 }
    }

    @Test("沒有 check mode 的一般登入：不回報任何提示")
    func noPromptWithoutCheck() async throws {
        let server = try await TestSSHServer.start { _ in .reply(stdout: "ok") }
        defer { server.stop() }
        let prompts = PromptLog()
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint, tailscaleCheck: prompts.observe)

        _ = try await collect(channel.execute("x"))

        #expect(prompts.urls.isEmpty)
        await channel.disconnect()
    }
}

/// 記錄主機通道回報的 check mode 提示(`nil` = 收起)。
final class PromptLog: Sendable {
    private let state = Mutex<[TailscaleCheckPrompt?]>([])
    private let cancelsLaterPrompts: Bool
    let endedIDs = Mutex<[UUID]>([])

    /// `cancellingLaterPrompts`:第一個之後的提示一出現就替使用者按取消(不該出現;出現了請求也會結束,由 `urls` 斷言抓到)。
    init(cancellingLaterPrompts: Bool = false) { cancelsLaterPrompts = cancellingLaterPrompts }

    var prompts: [TailscaleCheckPrompt?] { state.withLock { $0 } }
    var urls: [URL?] { prompts.map { $0?.url } }

    var observe: TailscaleCheckObserver {
        { event in
            let prompt: TailscaleCheckPrompt?
            switch event {
            case .waiting(let waiting): prompt = waiting
            case .ended(let id):
                prompt = nil
                self.endedIDs.withLock { $0.append(id) }
            }
            let count = self.state.withLock { $0.append(prompt); return $0.compactMap({ $0 }).count }
            if self.cancelsLaterPrompts, count > 1, let prompt { Task { await prompt.cancel() } }
        }
    }

    /// 等到出現第一個提示。
    func firstPrompt() async throws -> TailscaleCheckPrompt {
        try await waitUntil(interval: .milliseconds(20)) { prompts.compactMap({ $0 }).first != nil }
        guard let prompt = prompts.compactMap({ $0 }).first else { throw PromptLogError.noPrompt }
        return prompt
    }
}

enum PromptLogError: Error {
    case noPrompt
}
