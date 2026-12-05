import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// SSH 主機的 Pane 終端機走主機服務(#756、#783):終端機經 SSH 橋接;SSH 通道只剩登入 Shell 與橋接本身。
@Suite("SSH 主機的 Pane 終端機走主機服務", .timeLimit(.minutes(1)))
struct HostServiceRoutedPaneTerminalTests {
    private struct Rig {
        var connection: ChannelBoundHostConnection
        var server: TestSSHServer
        var bridgeChannel: SSHHostChannel

        func finish() async {
            await connection.disconnect()
            await bridgeChannel.disconnect()
            server.stop()
        }
    }

    private static func rig(_ service: FakeHostService, token: String = "token-ok") async throws -> Rig {
        let port = try #require(service.address.url.port)
        let server = try await TestSSHServer.start { command in
            command == HostServiceCommand.bridge ? .relay(port: port) : .reply(stderr: "unexpected", exitCode: 127)
        }
        let bridgeChannel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint)
        let service = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: { try await bridgeChannel.execute($0) }), deviceToken: { token })
        let connection = Self.bound(service, bridgeChannel)
        return Rig(connection: connection, server: server, bridgeChannel: bridgeChannel)
    }

    private static func bound(_ service: HTTPSHostConnection, _ channel: SSHHostChannel) -> ChannelBoundHostConnection {
        ChannelBoundHostConnection(
            hostService: service,
            lifecycle: .init(
                beginQuickDisconnectDetection: { await channel.beginQuickDisconnectDetection() },
                endQuickDisconnectDetection: { await channel.endQuickDisconnectDetection() },
                disconnect: { await channel.disconnect() },
                allowTailscaleCheckRetry: { await channel.allowTailscaleCheckRetry() }))
    }

    private static func collect(_ connection: PaneTerminalConnection) async -> [PaneTerminalEvent] {
        var events: [PaneTerminalEvent] = []
        for await event in connection.events { events.append(event) }
        return events
    }

    @Test("開終端機、輸入、縮放與離開都經主機服務")
    func terminalGoesThroughHostService() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.rig(service)

        let terminal = try await PaneTerminalClient(connection: rig.connection).control(target: "w1:p1", columns: 40, rows: 12)
        try await terminal.send(bytes: Data([0x15]))
        try await terminal.send(.resize(columns: 60, rows: 15))
        await terminal.release()
        let events = await Self.collect(terminal)
        await rig.finish()

        let open = try #require(service.messages(ofType: "pane.terminal.open").first)
        #expect(open["target"] as? String == "w1:p1")
        #expect(open["columns"] as? Int == 40)
        #expect(service.messages(ofType: "pane.terminal.input").count == 1)
        #expect(service.messages(ofType: "pane.terminal.resize").count == 1)
        #expect(service.messages(ofType: "pane.terminal.close").count == 1)
        #expect(events.contains { if case .frame = $0 { true } else { false } })
    }

    @Test("唯讀裝置：標示只能看，仍收得到畫面")
    func readOnlyDeviceWatchesOnly() async throws {
        let service = try await FakeHostService.start(.init(readOnlyTokens: ["token-ok"]))
        defer { Task { await service.stop() } }
        let rig = try await Self.rig(service)

        let terminal = try await PaneTerminalClient(connection: rig.connection).control(target: "w1:p1", columns: 40, rows: 12)
        await terminal.release()
        let events = await Self.collect(terminal)
        await rig.finish()

        #expect(terminal.isViewOnly)
        #expect(events.contains { if case .frame = $0 { true } else { false } })
    }

    @Test("斷線：兩條連線都關閉")
    func disconnectClosesBoth() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let rig = try await Self.rig(service)
        let terminal = try await PaneTerminalClient(connection: rig.connection).control(target: "w1:p1", columns: 40, rows: 12)

        await rig.connection.disconnect()
        let events = await Self.collect(terminal)
        await rig.bridgeChannel.disconnect()
        rig.server.stop()

        #expect(events.last == .disconnected)
    }

    @Test("主機服務沒裝、太舊或連不上：丟出錯誤，不退回 SSH 的終端機指令")
    func missingHostServiceDoesNotFallBackToSSH() async throws {
        let server = try await TestSSHServer.start { _ in .reply(stderr: "sh: purrdr-host-service: not found", exitCode: 127) }
        defer { server.stop() }
        let bridgeChannel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint)
        let service = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: { try await bridgeChannel.execute($0) }), deviceToken: { "token-ok" })
        let connection = Self.bound(service, bridgeChannel)

        await #expect(throws: HostServiceBridgeError.notInstalled) {
            _ = try await PaneTerminalClient(connection: connection).control(target: "w1:p1", columns: 40, rows: 12)
        }
        await connection.disconnect()
        await bridgeChannel.disconnect()
    }
}
