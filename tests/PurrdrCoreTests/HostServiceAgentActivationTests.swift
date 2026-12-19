import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 啟用 Agent 經主機服務(purrdr.host#378、ADR-0033):查狀態、啟用、停用。SSH 橋接與 HTTPS 共用。
@Suite("啟用 Agent:主機服務")
struct HostServiceAgentActivationTests {
    private static func connect(
        _ replies: [String: String] = [:], features: [String]? = ["agent_activation"], readOnly: Bool = false
    ) -> (connection: HTTPSHostConnection, socket: AgentActivationSocket) {
        let socket = AgentActivationSocket(replies: replies, features: features, readOnly: readOnly)
        return (HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" }), socket)
    }

    private static let reply = #"""
    {"type":"agent_activation.status.result","agents":[
      {"agent":"claude","enabled":true,"device_count":2,"items":[
        {"item":"agent_integration","state":"installed"},
        {"item":"claude_hook","state":"locked","reason":"settings_locked","message":"settings.json sets disableAllHooks"},
        {"item":"future_thing","state":"installed"}],"restart_required":true},
      {"agent":"codex","enabled":false,"device_count":0,"items":[
        {"item":"agent_integration","state":"failed","reason":"agent_integration_agent_not_found","message":"codex directory not found"}],"restart_required":false}
    ]}
    """#

    @Test("查狀態:送 agent_activation.status,轉成型別化的狀態,不認得的項目忽略")
    func statusMapsStates() async throws {
        let (connection, socket) = Self.connect(["agent_activation.status": Self.reply])

        let agents = try await connection.agentActivations()

        #expect(socket.messages(ofType: "agent_activation.status").count == 1)
        let claude = try #require(agents.first { $0.agent == .claude })
        #expect(claude.isEnabled && claude.deviceCount == 2 && claude.otherDeviceCount == 1 && claude.restartRequired)
        #expect(claude.items.map(\.kind) == [.agentIntegration, .claudeHook])
        #expect(claude.items.last?.state == .locked)
        #expect(claude.items.last?.reason == "settings_locked")
        let codex = try #require(agents.first { $0.agent == .codex })
        #expect(!codex.isEnabled && codex.otherDeviceCount == 0)
        #expect(codex.items.first?.state == .failed)
        #expect(codex.items.first?.reason == "agent_integration_agent_not_found")
    }

    @Test("啟用與停用:帶 agent 名稱,回覆是所有 Agent 的最新狀態")
    func enableAndDisableSendAgent() async throws {
        let (connection, socket) = Self.connect([
            "agent_activation.enable": Self.reply.replacingOccurrences(of: "status.result", with: "enable.result"),
            "agent_activation.disable": Self.reply.replacingOccurrences(of: "status.result", with: "disable.result"),
        ])

        let enabled = try await connection.enableAgent(.claude)
        let disabled = try await connection.disableAgent(.codex)

        #expect(socket.messages(ofType: "agent_activation.enable").first?["agent"] as? String == "claude")
        #expect(socket.messages(ofType: "agent_activation.disable").first?["agent"] as? String == "codex")
        #expect(enabled.count == 2 && disabled.count == 2)
    }

    @Test("主機服務沒宣告 agent_activation(太舊):照實回報,不送訊息")
    func outdatedHostService() async throws {
        let (connection, socket) = Self.connect(features: nil)
        let expected = HostServiceError.hostServiceUpdateRequired(.agentActivation, installedVersion: "0.19.0")

        await #expect(throws: expected) { try await connection.agentActivations() }
        await #expect(throws: expected) { try await connection.enableAgent(.claude) }
        #expect(socket.messages(ofType: "agent_activation.status").isEmpty)
        #expect(socket.messages(ofType: "agent_activation.enable").isEmpty)
    }

    @Test("唯讀裝置只能查狀態:啟用與停用回 readOnlyDevice")
    func readOnlyDeviceCanOnlyInspect() async throws {
        let (connection, _) = Self.connect(["agent_activation.status": Self.reply], readOnly: true)

        _ = try await connection.agentActivations()
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.enableAgent(.claude) }
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.disableAgent(.claude) }
    }
}

private final class AgentActivationSocket: HostServiceTransport, WebSocketSession {
    private let replies: [String: String]
    private let features: [String]?
    private let readOnly: Bool
    private let recorded = Mutex<[String]>([])
    private let mailbox = AgentActivationMailbox()

    init(replies: [String: String], features: [String]?, readOnly: Bool) {
        self.replies = replies
        self.features = features
        self.readOnly = readOnly
    }

    func messages(ofType type: String) -> [[String: Any]] {
        recorded.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .filter { $0["type"] as? String == type }
    }

    func open(bearerToken: String) async throws -> any WebSocketSession { self }

    func send(_ text: String) async throws {
        recorded.withLock { $0.append(text) }
        let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        guard let type = message["type"] as? String, let requestID = message["request_id"] as? String else { return }
        var reply: [String: Any]
        if type == "hello" {
            reply = [
                "type": "welcome", "protocol_version": HostServiceProtocol.version, "host_service_version": "0.19.0",
                "herdr": ["version": "0.9.5", "protocol": 22, "capabilities": [String]()] as [String: Any], "read_only": readOnly,
            ]
            if let features { reply["features"] = features }
        } else if readOnly, type == "agent_activation.enable" || type == "agent_activation.disable" {
            reply = ["type": "error", "code": "read_only_device", "message": "read only"]
        } else {
            guard let scripted = replies[type],
                  let object = try JSONSerialization.jsonObject(with: Data(scripted.utf8)) as? [String: Any] else { return }
            reply = object
        }
        reply["request_id"] = requestID
        await mailbox.put(String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self))
    }

    func receive() async throws -> WebSocketMessage { .text(await mailbox.take()) }
    func sendPing() async throws {}
    func close() async {}
}

private actor AgentActivationMailbox {
    private var queued: [String] = []
    private var waiting: [CheckedContinuation<String, Never>] = []

    func put(_ text: String) {
        if waiting.isEmpty { queued.append(text) } else { waiting.removeFirst().resume(returning: text) }
    }

    func take() async -> String {
        if !queued.isEmpty { return queued.removeFirst() }
        return await withCheckedContinuation { waiting.append($0) }
    }
}
