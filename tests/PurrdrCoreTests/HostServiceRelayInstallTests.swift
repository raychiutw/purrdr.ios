import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 啟用中繼模式送給主機服務的 `relay.install`(raychiutw/purrdr.host#293):中繼網址只由後台下發,
/// pairing 只剩金鑰與領憑證的網址,不再帶 `relay_endpoint`。
@Suite("中繼模式:主機服務安裝配對", .timeLimit(.minutes(1)))
struct HostServiceRelayInstallTests {
    private static let key = String(repeating: "ab", count: 32)
    private static let reply =
        #"{"type":"relay.install.result","paired":true,"state":"waiting","last_error":"relay_not_provisioned","apps":0}"#
    private static let endpoints = RelayEndpoints(
        hostTicket: URL(string: "https://api.example.com/v1/relay/host-ticket")!)

    private static func installer(_ socket: RelayInstallSocket) -> HostServiceRelayInstaller {
        HostServiceRelayInstaller(connection: HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" }))
    }

    @Test("install 的 pairing 只有 key 與 ticket_endpoint,沒有 relay_endpoint")
    func pairingHasNoRelayEndpoint() async throws {
        let socket = RelayInstallSocket(reply: Self.reply)

        try await Self.installer(socket).install(key: Self.key, endpoints: Self.endpoints)

        let pairing = try #require(socket.messages(ofType: "relay.install").first?["pairing"] as? [String: Any])
        #expect(Set(pairing.keys) == ["key", "ticket_endpoint"])
        #expect(pairing["key"] as? String == Self.key)
        #expect(pairing["ticket_endpoint"] as? String == "https://api.example.com/v1/relay/host-ticket")
    }

    @Test("主機回 relay_not_provisioned(waiting)時安裝仍算送達:狀態由 relay.status 讀,不當安裝失敗")
    func notProvisionedReplyIsNotAnInstallFailure() async throws {
        try await Self.installer(RelayInstallSocket(reply: Self.reply)).install(key: Self.key, endpoints: Self.endpoints)
    }
}

private final class RelayInstallSocket: HostServiceTransport, WebSocketSession {
    private let reply: String
    private let recorded = Mutex<[String]>([])
    private let mailbox = RelayInstallMailbox()

    init(reply: String) { self.reply = reply }

    func messages(ofType type: String) -> [[String: Any]] {
        recorded.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .filter { $0["type"] as? String == type }
    }

    func open(bearerToken: String) async throws -> any WebSocketSession { self }

    func send(_ text: String) async throws {
        recorded.withLock { $0.append(text) }
        let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        guard let type = message["type"] as? String, let requestID = message["request_id"] as? String else { return }
        var out: [String: Any]
        if type == "hello" {
            out = [
                "type": "welcome", "protocol_version": HostServiceProtocol.version, "host_service_version": "0.24.0",
                "herdr": ["version": "0.9.5", "protocol": 22, "capabilities": [String]()] as [String: Any], "read_only": false,
                "features": ["relay_mode"],
            ]
        } else {
            guard type == "relay.install",
                  let object = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else { return }
            out = object
        }
        out["request_id"] = requestID
        await mailbox.put(String(decoding: try JSONSerialization.data(withJSONObject: out), as: UTF8.self))
    }

    func receive() async throws -> WebSocketMessage { .text(await mailbox.take()) }
    func sendPing() async throws {}
    func close() async {}
}

private actor RelayInstallMailbox {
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
