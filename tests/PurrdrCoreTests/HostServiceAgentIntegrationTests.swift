import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// Agent 整合經主機服務(#828、raychiutw/purrdr.host#169):查狀態、安裝、還原。SSH 橋接與 HTTPS 共用。
@Suite("Agent 整合:主機服務", .timeLimit(.minutes(1)))
struct HostServiceAgentIntegrationTests {
    private static func integration(
        _ replies: [String: String] = [:], features: [String]? = ["agent_integration"], readOnly: Bool = false
    ) -> (integration: HostServiceAgentIntegration, socket: AgentIntegrationSocket) {
        let socket = AgentIntegrationSocket(replies: replies, features: features, readOnly: readOnly)
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        return (HostServiceAgentIntegration(connection: connection), socket)
    }

    private static let statusReply = #"""
    {"type":"agent_integration.status.result","integrations":[
      {"agent":"claude","state":"not_installed","installed_by_purrdr":false},
      {"agent":"codex","state":"current","version":2,"latest_version":2,"installed_by_purrdr":true},
      {"agent":"agy","state":"outdated","version":1,"latest_version":2,"installed_by_purrdr":false},
      {"agent":"gemini","state":"unsupported","installed_by_purrdr":false},
      {"agent":"copilot","state":"current","installed_by_purrdr":false}
    ]}
    """#

    @Test("查狀態:送 agent_integration.status,轉成型別化的狀態")
    func statusMapsStates() async throws {
        let (integration, socket) = Self.integration(["agent_integration.status": Self.statusReply])

        let entries = try await integration.status()

        #expect(socket.messages(ofType: "agent_integration.status").count == 1)
        #expect(entries.first { $0.agent == .claude }?.state == .notInstalled)
        #expect(entries.first { $0.agent == .codex }?.state == .current)
        #expect(entries.first { $0.agent == .codex }?.installedByPurrdr == true)
        #expect(entries.first { $0.agent == .agy }?.state == .outdated)
        #expect(entries.first { $0.agent == .gemini }?.state == .unsupported)
        #expect(entries.first { $0.agent == .claude }?.needsInstall == true)
        #expect(entries.first { $0.agent == .agy }?.needsInstall == true)
        #expect(entries.first { $0.agent == .codex }?.needsInstall == false)
        #expect(entries.first { $0.agent == .gemini }?.needsInstall == false)
    }

    @Test("安裝:送 agent_integration.install 帶 agent 名稱,成功回新狀態與需要重開")
    func installSendsAgentAndReportsRestart() async throws {
        let (integration, socket) = Self.integration([
            "agent_integration.install":
                #"{"type":"agent_integration.install.result","integration":{"agent":"claude","state":"current","version":2,"latest_version":2,"installed_by_purrdr":true},"restart_required":true}"#
        ])

        let outcome = try await integration.install(.claude)

        #expect(outcome.entry.state == .current)
        #expect(outcome.restartRequired)
        #expect(socket.messages(ofType: "agent_integration.install").first?["agent"] as? String == "claude")
    }

    @Test("還原:只送 agent_integration.restore(不直接叫 herdr uninstall),restored 為 false 時回 false")
    func restoreReportsSkipped() async throws {
        let (integration, socket) = Self.integration([
            "agent_integration.restore":
                #"{"type":"agent_integration.restore.result","restored":false,"reason":"user_installed","integration":{"agent":"claude","state":"current","installed_by_purrdr":false}}"#
        ])

        let restored = try await integration.restore(.claude)

        #expect(restored == false)
        #expect(socket.messages(ofType: "agent_integration.restore").count == 1)
    }

    @Test("主機服務沒宣告 agent_integration(太舊):照實回報,不送訊息")
    func outdatedHostService() async throws {
        let (integration, socket) = Self.integration(features: nil)
        let expected = HostServiceError.hostServiceUpdateRequired(.agentIntegration, installedVersion: "0.19.0")

        await #expect(throws: expected) { try await integration.status() }
        await #expect(throws: expected) { try await integration.install(.claude) }
        #expect(socket.messages(ofType: "agent_integration.status").isEmpty)
        #expect(socket.messages(ofType: "agent_integration.install").isEmpty)
    }

    @Test("六種錯誤碼各對應專屬錯誤,failed 帶主機的摘要")
    func errorCodesMap() async throws {
        let cases: [(String, AgentIntegrationError)] = [
            ("agent_integration_herdr_not_found", .herdrNotFound),
            ("agent_integration_herdr_too_old", .herdrTooOld),
            ("agent_integration_agent_not_found", .agentNotFound),
            ("agent_integration_unsupported", .unsupported),
            ("agent_integration_permission_denied", .permissionDenied),
            ("agent_integration_failed", .failed("boom")),
        ]
        for (code, expected) in cases {
            let (integration, _) = Self.integration([
                "agent_integration.install": #"{"type":"error","code":"\#(code)","message":"boom"}"#
            ])
            await #expect(throws: expected) { try await integration.install(.claude) }
        }
    }

    @Test("唯讀裝置只能查狀態:安裝與還原回 readOnlyDevice")
    func readOnlyDeviceCanOnlyInspect() async throws {
        let (integration, _) = Self.integration(["agent_integration.status": Self.statusReply], readOnly: true)

        _ = try await integration.status()
        await #expect(throws: HostServiceError.readOnlyDevice) { try await integration.install(.claude) }
        await #expect(throws: HostServiceError.readOnlyDevice) { try await integration.restore(.claude) }
    }

    @Test("只接受 Purrdr 代裝的六種 Agent:其他種類不送訊息就拒絕")
    func rejectsAgentsOutsideTheSupportedSix() async throws {
        let (integration, socket) = Self.integration()

        await #expect(throws: AgentIntegrationError.unsupported) { try await integration.install(.gemini) }
        #expect(socket.messages(ofType: "agent_integration.install").isEmpty)
    }
}

private final class AgentIntegrationSocket: HostServiceTransport, WebSocketSession {
    private let replies: [String: String]
    private let features: [String]?
    private let readOnly: Bool
    private let recorded = Mutex<[String]>([])
    private let mailbox = AgentIntegrationMailbox()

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
        } else if readOnly, type == "agent_integration.install" || type == "agent_integration.restore" {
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

private actor AgentIntegrationMailbox {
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
