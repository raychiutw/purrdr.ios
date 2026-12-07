import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 主機服務協定在兩種傳輸上跑同一組測試(ADR-0018、#753):HTTPS(URLSession WSS)與 SSH 橋接
/// (真的 swift-nio-ssh 連線,exec `purrdr-host-service bridge` 由測試 SSH 伺服器轉到假主機服務的 TCP 埠)。
@Suite("主機服務傳輸 seam:HTTPS 與 SSH 橋接同一組協定測試", .timeLimit(.minutes(1)))
struct HostServiceTransportContractTests {
    enum Route: String, CaseIterable, CustomTestStringConvertible {
        case https
        case sshBridge

        var testDescription: String { rawValue }
    }

    /// 一條接好的主機連線與它背後的 SSH 伺服器(SSH 橋接才有)。
    struct Connected {
        var connection: HTTPSHostConnection
        var sshServer: TestSSHServer?
        var sshChannel: SSHHostChannel?

        func finish() async {
            await connection.disconnect()
            await sshChannel?.disconnect()
            sshServer?.stop()
        }
    }

    static func connect(
        _ route: Route, to service: FakeHostService, token: @escaping @Sendable () -> String? = { "token-ok" },
        heartbeat: HostServiceHeartbeat = .standard
    ) async throws -> Connected {
        switch route {
        case .https:
            // 既有呼叫端的寫法(位址 + 同步權杖)不變。
            return Connected(connection: HTTPSHostConnection(
                address: service.address, deviceToken: token, appVersion: "9.9.9", heartbeat: heartbeat))
        case .sshBridge:
            let port = try #require(service.address.url.port)
            let server = try await TestSSHServer.start { command in
                command == HostServiceCommand.bridge ? .relay(port: port) : .reply(stderr: "unexpected", exitCode: 127)
            }
            let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint)
            let connection = HTTPSHostConnection(
                transport: SSHBridgeHostServiceTransport(execute: { try await channel.execute($0) }),
                deviceToken: { token() }, appVersion: "9.9.9", heartbeat: heartbeat)
            return Connected(connection: connection, sshServer: server, sshChannel: channel)
        }
    }

    private static func object(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }

    @Test("帶裝置權杖握手後取 Agent 列表", arguments: Route.allCases)
    func agentList(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        let snapshot = try await HerdrClient(connection: connected.connection).snapshot()
        await connected.finish()

        #expect(service.log.authorizations == ["Bearer token-ok"])
        let hello = try #require(service.log.messages.first.flatMap(Self.object))
        #expect(hello["type"] as? String == "hello")
        #expect(hello["app_version"] as? String == "9.9.9")
        #expect(snapshot.agents.map(\.paneID) == ["w1:p6", "w2:p1"])
        if route == .sshBridge { #expect(connected.sshServer?.snapshot.commands == [HostServiceCommand.bridge]) }
    }

    @Test("同一條連線處理後續請求，只握手一次", arguments: Route.allCases)
    func reusesOneConnection(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)
        let client = HerdrClient(connection: connected.connection)

        _ = try await client.snapshot()
        _ = try await client.snapshot()
        let version = try await client.ping()
        await connected.finish()

        #expect(service.log.connections == 1)
        #expect(version == "0.9.5")
    }

    @Test("按鍵送到 pane.send_keys", arguments: Route.allCases)
    func sendKeys(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        try await HerdrClient(connection: connected.connection).sendKeys(paneID: "w1:p6", keys: ["down", "enter"])
        await connected.finish()

        let sent = try #require(service.log.messages.last.flatMap(Self.object))
        #expect(sent["type"] as? String == "pane.send_keys")
        #expect(sent["keys"] as? [String] == ["down", "enter"])
    }

    /// #949:提問卡的整合入口靠這兩個訊息。SSH 橋接與 HTTPS 一樣讀得到 `welcome.features` 的 `agent_integration`,
    /// 查狀態與安裝都送到主機(只用假主機服務,不碰任何真實主機)。
    @Test("Agent 整合:查狀態與安裝送出對應訊息", arguments: Route.allCases)
    func agentIntegrationStatusAndInstall(route: Route) async throws {
        let service = try await FakeHostService.start(.init(
            deviceReplies: [
                "agent_integration.status":
                    [#"{"type":"agent_integration.status.result","integrations":[{"agent":"claude","state":"not_installed","installed_by_purrdr":false}]}"#],
                "agent_integration.install":
                    [#"{"type":"agent_integration.install.result","integration":{"agent":"claude","state":"current","version":2,"latest_version":2,"installed_by_purrdr":true},"restart_required":true}"#],
            ],
            features: ["agent_integration"]))
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)
        let integration = HostServiceAgentIntegration(connection: connected.connection)

        let entries = try await integration.status()
        let outcome = try await integration.install(.claude)
        await connected.finish()

        #expect(entries.first { $0.agent == .claude }?.needsInstall == true)
        #expect(outcome.restartRequired)
        #expect(service.messages(ofType: "agent_integration.status").count == 1)
        #expect(service.messages(ofType: "agent_integration.install").first?["agent"] as? String == "claude")
    }

    @Test("Agent 整合:主機服務沒宣告 agent_integration(太舊)時不送訊息,丟需要更新", arguments: Route.allCases)
    func agentIntegrationOutdatedHostService(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)
        let integration = HostServiceAgentIntegration(connection: connected.connection)

        var thrown: (any Error)?
        do { _ = try await integration.status() } catch { thrown = error }
        #expect(thrown is HostServiceError)
        await connected.finish()

        #expect(service.messages(ofType: "agent_integration.status").isEmpty)
    }

    /// Codex 標題設定(#1014):查狀態、開啟、還原三個訊息在 HTTPS 與 SSH 橋接都送到主機、回應照樣解開(只用假主機服務)。
    @Test("Codex 標題設定:查狀態、開啟、還原送出對應訊息", arguments: Route.allCases)
    func codexPaneTitleStatusInstallRestore(route: Route) async throws {
        let setting = { (state: String, byPurrdr: Bool) in #"{"state":"\#(state)","installed_by_purrdr":\#(byPurrdr),"path":".codex/config.toml"}"# }
        let service = try await FakeHostService.start(.init(
            usageReplies: [
                "codex_pane_title.status": [#"{"type":"codex_pane_title.status.result","setting":\#(setting("not_enabled", false))}"#],
                "codex_pane_title.install":
                    [#"{"type":"codex_pane_title.install.result","setting":\#(setting("enabled", true)),"restart_required":true}"#],
                "codex_pane_title.restore":
                    [#"{"type":"codex_pane_title.restore.result","restored":true,"setting":\#(setting("not_enabled", false))}"#],
            ],
            features: ["codex_pane_title"]))
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        let before = try await connected.connection.codexPaneTitleSetting()
        let installed = try await connected.connection.installCodexPaneTitle()
        let restored = try await connected.connection.restoreCodexPaneTitle()
        await connected.finish()

        #expect(before.state == .notEnabled)
        #expect(installed.setting.state == .enabled && installed.setting.installedByPurrdr && installed.restartRequired)
        #expect(restored.restored && restored.setting.state == .notEnabled)
        #expect(service.messages(ofType: "codex_pane_title.status").count == 1)
        #expect(service.messages(ofType: "codex_pane_title.install").count == 1)
        #expect(service.messages(ofType: "codex_pane_title.restore").count == 1)
    }

    @Test("Codex 標題設定:主機服務沒宣告 codex_pane_title 時不送訊息,丟需要更新", arguments: Route.allCases)
    func codexPaneTitleOutdatedHostService(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        var thrown: (any Error)?
        do { _ = try await connected.connection.codexPaneTitleSetting() } catch { thrown = error }
        await connected.finish()

        guard case HostServiceError.hostServiceUpdateRequired(.codexPaneTitle, _)? = thrown else { Issue.record("應丟需要更新:\(String(describing: thrown))"); return }
        #expect(service.messages(ofType: "codex_pane_title.status").isEmpty)
    }

    @Test("唯讀裝置的寫入被拒絕", arguments: Route.allCases)
    func readOnlyDevice(route: Route) async throws {
        let service = try await FakeHostService.start(.init(readOnlyTokens: ["token-ok"]))
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        await #expect(throws: HostServiceError.readOnlyDevice) {
            try await HerdrClient(connection: connected.connection).sendKeys(paneID: "w1:p6", keys: ["enter"])
        }
        await connected.finish()
    }

    @Test(
        "權杖無效或已撤銷：明確的錯誤種類，之後不再撥號",
        arguments: Route.allCases, [
            (FakeHostService.Settings(validTokens: []), HostServiceError.deviceTokenInvalid),
            (FakeHostService.Settings(validTokens: [], revokedTokens: ["token-ok"]), HostServiceError.deviceTokenRevoked),
        ])
    func rejectedTokenStopsReconnecting(route: Route, rejection: (FakeHostService.Settings, HostServiceError)) async throws {
        let service = try await FakeHostService.start(rejection.0)
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)
        let client = HerdrClient(connection: connected.connection)

        await #expect(throws: rejection.1) { try await client.snapshot() }
        await connected.connection.disconnect()
        await #expect(throws: rejection.1) { try await client.ping() }
        await connected.finish()

        #expect(service.log.connections == 1)
    }

    @Test("連線中被撤銷：下一個請求以 deviceTokenRevoked 失敗", arguments: Route.allCases)
    func revokedWhileConnected(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)
        let client = HerdrClient(connection: connected.connection)
        _ = try await client.snapshot()

        service.revoke("token-ok")

        await #expect(throws: HostServiceError.deviceTokenRevoked) { try await client.snapshot() }
        await connected.finish()
    }

    @Test("沒有權杖：不撥號，錯誤是 notPaired", arguments: Route.allCases)
    func notPaired(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service, token: { nil })

        await #expect(throws: HostServiceError.notPaired) { try await HerdrClient(connection: connected.connection).snapshot() }
        await connected.finish()

        #expect(service.log.connections == 0)
        #expect(connected.sshServer?.snapshot.commands ?? [] == [])
    }

    @Test("事件訂閱：主機推送的事件依序送到", arguments: Route.allCases)
    func eventSubscription(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)
        let client = HerdrClient(connection: connected.connection)

        let events = try await client.subscribe([.agentStatusChanged(paneID: "w1:p6")])
        service.pushEvent("pane_agent_status_changed", paneID: "w1:p6")
        var received: [HerdrEvent] = []
        for try await event in events {
            received.append(event)
            if received.count == 2 { break }
        }
        await connected.finish()

        #expect(received == [.subscriptionStarted, .event(name: "pane_agent_status_changed", paneID: "w1:p6")])
    }

    @Test("心跳 ping 經傳輸送到主機服務並收到 pong,連線維持", arguments: Route.allCases)
    func heartbeat(route: Route) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let heartbeat = HostServiceHeartbeat(interval: .milliseconds(50), timeout: .seconds(5))
        let connected = try await Self.connect(route, to: service, heartbeat: heartbeat)
        let client = HerdrClient(connection: connected.connection)

        _ = try await client.snapshot()
        try await Self.waitUntil { service.log.pings >= 3 }
        _ = try await client.snapshot()
        await connected.finish()

        #expect(service.log.connections == 1)
    }

    private static func waitUntil(_ condition: @Sendable () -> Bool) async throws {
        let deadline = ContinuousClock.now + asyncWaitLimit
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("等待逾時")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// SSH 橋接專屬的行為：主機身分確認沿用 SSH 通道、橋接失敗的結束碼。
@Suite("SSH 橋接 adapter", .timeLimit(.minutes(1)))
struct SSHBridgeHostServiceTransportTests {
    private static func connection(server: TestSSHServer, pin: HostKeyFingerprint?) -> (HTTPSHostConnection, SSHHostChannel) {
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: pin)
        let connection = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: { try await channel.execute($0) }), deviceToken: { "token-ok" })
        return (connection, channel)
    }

    @Test("主機身分確認規則不變:key 換了就以 hostKeyChanged 失敗，不執行橋接")
    func hostKeyChanged() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let port = try #require(service.address.url.port)
        let server = try await TestSSHServer.start { _ in .relay(port: port) }
        defer { server.stop() }
        let other = try await TestSSHServer.start { _ in .reply() }
        defer { other.stop() }
        let (connection, channel) = Self.connection(server: server, pin: other.fingerprint)

        await #expect(throws: SSHConnectionError.hostKeyChanged(presented: server.fingerprint, pinned: other.fingerprint)) {
            try await HerdrClient(connection: connection).snapshot()
        }
        await channel.disconnect()

        #expect(server.snapshot.commands == [])
        #expect(service.log.connections == 0)
    }

    @Test("主機身分確認規則不變：沒有記下的 key 以 hostKeyUnverified 失敗，不執行橋接")
    func hostKeyUnverified() async throws {
        let server = try await TestSSHServer.start { _ in .reply() }
        defer { server.stop() }
        let (connection, channel) = Self.connection(server: server, pin: nil)

        await #expect(throws: SSHConnectionError.hostKeyUnverified(presented: server.fingerprint)) {
            try await HerdrClient(connection: connection).snapshot()
        }
        await channel.disconnect()

        #expect(server.snapshot.commands == [])
    }

    @Test(
        "橋接在升級前就結束：依結束碼換成明確的錯誤",
        arguments: [
            (TestSSHServer.Behavior.reply(stderr: "purrdr host service is not running", exitCode: 3), HostServiceError.hostServiceNotRunning as any Error),
            (.reply(stderr: "sh: purrdr-host-service: not found", exitCode: 127), HostServiceBridgeError.notInstalled),
            (.reply(stderr: "unknown argument: bridge\nusage: …", exitCode: 2), HostServiceBridgeError.updateRequired),
            (.reply(stderr: "bridge failed: boom", exitCode: 1), HostServiceBridgeError.failed(exitCode: 1, message: "bridge failed: boom")),
        ] as [(TestSSHServer.Behavior, any Error)])
    func exitBeforeUpgrade(behavior: TestSSHServer.Behavior, expected: any Error) async throws {
        let server = try await TestSSHServer.start { _ in behavior }
        defer { server.stop() }
        let (connection, channel) = Self.connection(server: server, pin: server.fingerprint)

        let thrown = await #expect(throws: (any Error).self) { try await HerdrClient(connection: connection).snapshot() }
        await channel.disconnect()

        #expect(thrown.map { "\($0)" } == "\(expected)")
    }

    @Test("橋接卡住不回升級回應：在期限內以 unreachable 失敗")
    func upgradeTimesOut() async throws {
        let server = try await TestSSHServer.start { _ in .slowReply(after: .seconds(5), stdout: "") }
        defer { server.stop() }
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint)
        let transport = SSHBridgeHostServiceTransport(execute: { try await channel.execute($0) }, upgradeTimeout: .milliseconds(300))

        await #expect(throws: HostServiceError.unreachable) { _ = try await transport.open(bearerToken: "token-ok") }
        await channel.disconnect()
    }
}
