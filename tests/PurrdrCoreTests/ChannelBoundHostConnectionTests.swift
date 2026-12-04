import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// SSH 主機的連線(ADR-0018、#783):所有操作都是經橋接的主機服務,`ChannelBoundHostConnection` 只多接通道的生命週期。
@Suite("SSH 主機的連線經主機服務", .timeLimit(.minutes(1)))
struct ChannelBoundHostConnectionTests {

    struct Fixture {
        var routed: ChannelBoundHostConnection
        var sshServer: TestSSHServer
        var sshChannel: SSHHostChannel

        func finish() async {
            await routed.disconnect()
            await sshChannel.disconnect()
            sshServer.stop()
        }
    }

    private static func makeFixture(service: FakeHostService) async throws -> Fixture {
        let port = try #require(service.address.url.port)
        let server = try await TestSSHServer.start { command in
            command == HostServiceCommand.bridge ? .relay(port: port) : .reply(stderr: "unexpected", exitCode: 127)
        }
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint)
        let hostService = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: { try await channel.execute($0) }), deviceToken: { "token-ok" })
        let routed = ChannelBoundHostConnection(
            hostService: hostService,
            lifecycle: .init(
                beginQuickDisconnectDetection: { await channel.beginQuickDisconnectDetection() },
                endQuickDisconnectDetection: { await channel.endQuickDisconnectDetection() },
                disconnect: { await channel.disconnect() },
                allowTailscaleCheckRetry: { await channel.allowTailscaleCheckRetry() }))
        return Fixture(routed: routed, sshServer: server, sshChannel: channel)
    }

    @Test("主機 ID 經橋接從主機服務的 welcome 取得(#780)")
    func hostServiceIDViaHostService() async throws {
        let service = try await FakeHostService.start(.init(hostID: "3f9a1c7e5b2d4a8f9c0e1b2a3d4c5e6f"))
        defer { Task { await service.stop() } }
        let fixture = try await Self.makeFixture(service: service)

        let hostID = try await fixture.routed.hostServiceID()
        await fixture.finish()

        #expect(hostID == "3f9a1c7e5b2d4a8f9c0e1b2a3d4c5e6f")
    }

    @Test("其餘操作(唯讀判斷、整合清單、列表預覽、subagent、workflow、委派)也都送到主機服務(#783)")
    func everyOperationReachesHostService() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let fixture = try await Self.makeFixture(service: service)
        let routed = fixture.routed

        func outcome(_ operation: () async throws -> Void) async -> Error? {
            do { try await operation(); return nil } catch { return error }
        }
        let errors: [(String, Error?)] = [
            ("isReadOnlyDevice", await outcome { _ = try await routed.isReadOnlyDevice() }),
            ("listIntegrations", await outcome { _ = try await routed.listIntegrations() }),
            ("previews", await outcome { _ = try await routed.readTranscriptPreviews([]) }),
            ("subagent", await outcome { _ = try await routed.locateSubagent(sessionFolder: "/s/abc", callID: "toolu_01") }),
            ("workflow", await outcome { _ = try await routed.readWorkflow(sessionFolder: "/s/abc", runID: "wf_1", knownChecksum: nil) }),
            ("delegation", await outcome { _ = try await routed.readDelegationLines(path: "/s/abc.jsonl", callID: "toolu_01", agentID: "a1", knownChecksum: nil) }),
        ]
        await fixture.finish()

        // 沒有舊路徑可退:成功,或主機服務自己的錯誤(假主機服務沒有這些資料),都不是連線層的失敗。
        for (name, error) in errors { #expect(error == nil || error is HostServiceError || error is TranscriptReadError || error is HerdrError, "\(name):\(String(describing: error))") }
    }

    @Test("Agent 列表經橋接取得")
    func snapshotViaHostService() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let fixture = try await Self.makeFixture(service: service)

        let snapshot = try await HerdrClient(connection: fixture.routed).snapshot()
        let version = try await fixture.routed.herdrVersion()
        await fixture.finish()

        #expect(snapshot.agents.map(\.paneID) == ["w1:p6", "w2:p1"])
        #expect(version == "0.9.5")
    }

    @Test("事件訂閱經橋接，推送的事件依序送到")
    func eventsViaHostService() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let fixture = try await Self.makeFixture(service: service)

        let events = try await HerdrClient(connection: fixture.routed).subscribe([.agentStatusChanged(paneID: "w1:p6")])
        service.pushEvent("pane_agent_status_changed", paneID: "w1:p6")
        var received: [HerdrEvent] = []
        for try await event in events {
            received.append(event)
            if received.count == 2 { break }
        }
        await fixture.finish()

        #expect(received == [.subscriptionStarted, .event(name: "pane_agent_status_changed", paneID: "w1:p6")])
    }

    @Test("斷線後下一次讀取重新經橋接連線")
    func reconnectsAfterDisconnect() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let fixture = try await Self.makeFixture(service: service)
        let client = HerdrClient(connection: fixture.routed)

        _ = try await client.snapshot()
        await fixture.routed.disconnect()
        let second = try await client.snapshot()
        let bridgeCommands = fixture.sshServer.snapshot.commands
        await fixture.finish()

        #expect(second.agents.count == 2)
        #expect(bridgeCommands == [HostServiceCommand.bridge, HostServiceCommand.bridge])
    }

    @Test("通道的生命週期:快速偵測、關閉與 Tailscale 重試放行都接到 SSH 通道")
    func lifecycleReachesChannel() async throws {
        let counter = Counter()
        let routed = ChannelBoundHostConnection(
            hostService: FakeHostConnection(),
            lifecycle: .init(
                beginQuickDisconnectDetection: { await counter.add("begin") }, endQuickDisconnectDetection: { await counter.add("end") },
                disconnect: { await counter.add("disconnect") }, allowTailscaleCheckRetry: { await counter.add("allowRetry") }))

        await routed.beginQuickDisconnectDetection()
        await routed.endQuickDisconnectDetection()
        await routed.disconnect()
        await routed.allowTailscaleCheckRetry()

        #expect(await counter.events == ["begin", "end", "disconnect", "allowRetry"], "使用者重試要放行到 SSH 通道(#831)")
    }

    actor Counter {
        private(set) var events: [String] = []
        func add(_ event: String) { events.append(event) }
    }

    @Test("橋接失敗時丟錯誤，不退回舊路徑")
    func noFallbackToLegacy() async throws {
        let server = try await TestSSHServer.start { _ in .reply(stderr: "purrdr-host-service: command not found", exitCode: 127) }
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint)
        let hostService = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: { try await channel.execute($0) }), deviceToken: { "token-ok" })
        let routed = ChannelBoundHostConnection(
            hostService: hostService,
            lifecycle: .init(beginQuickDisconnectDetection: {}, endQuickDisconnectDetection: {}, disconnect: {}, allowTailscaleCheckRetry: {}))

        do {
            _ = try await routed.readSnapshot()
            Issue.record("應該失敗")
        } catch {
            #expect(error as? HostServiceBridgeError == .notInstalled, "主機上沒有主機服務:說明要安裝,不改走別的路")
        }
        await routed.disconnect()
        await channel.disconnect()
        server.stop()
    }
}
