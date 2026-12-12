import Crypto
import Foundation
import PurrdrCore
import PurrdrFeatures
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

/// 主機服務在 `relay.status.result` 標註「中繼需要更新」(raychiutw/purrdr.host#325、purrdr.ios#1312)。
@Suite("中繼模式:主機標註需要更新", .timeLimit(.minutes(1)))
struct HostServiceRelayUpdateRequiredTests {
    private static let updateRequiredStatus =
        #"{"type":"relay.status.result","paired":true,"state":"connected","apps":0,"key_hash":"ab","update_required":true,"min_relay_version":"1.2.0"}"#

    private static func connection(statusReply: String?) -> HTTPSHostConnection {
        let socket = RelayInstallSocket(reply: "{}", statusReply: statusReply)
        return HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
    }

    @Test("relay.status 回 update_required:status() 帶出標示與最低版本")
    func statusCarriesUpdateRequired() async throws {
        let installer = HostServiceRelayInstaller(connection: Self.connection(statusReply: Self.updateRequiredStatus))

        let status = try await installer.status()

        #expect(status == HostRelayStatus(keyHash: "ab", updateRequired: true, minRelayVersion: "1.2.0"))
    }

    @Test("讀到主機標註需要更新:通知 onUpdateRequired(與後台標註同樣處理)")
    func updateRequiredStatusNotifies() async throws {
        let notified = Mutex(0)
        let installer = HostServiceRelayInstaller(
            connection: Self.connection(statusReply: Self.updateRequiredStatus), onUpdateRequired: { notified.withLock { $0 += 1 } })

        _ = try await installer.installedKeyHash()

        #expect(notified.withLock { $0 } == 1)
    }

    @Test("主機沒有標註:不通知")
    func plainStatusDoesNotNotify() async throws {
        let notified = Mutex(0)
        let installer = HostServiceRelayInstaller(connection: Self.connection(statusReply: nil), onUpdateRequired: { notified.withLock { $0 += 1 } })

        _ = try await installer.installedKeyHash()

        #expect(notified.withLock { $0 } == 0)
    }
}

/// 經 `RelayRuntime.enroll` 的啟用路徑:後台沒下發中繼網址(`relayUrl` 缺席)就是還沒開通,
/// 要在啟用前擋下(`notProvisioned`),主機服務不會收到 `relay.install`,後台剛註冊的雜湊也要撤銷。
@Suite("中繼模式:啟用路徑與後台下發的網址", .timeLimit(.minutes(1)))
struct RelayRuntimeEnrollProvisioningTests {
    typealias FakeBackend = MemberSessionPushDevicesTests.FakeBackend

    private static func enroll(ticketBody: String) async throws -> (socket: RelayInstallSocket, backend: FakeBackend, result: Result<RelayAddress, any Error>) {
        let backend = FakeBackend([
            "POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(200, ticketBody)
        ])
        let tokens = InMemoryTokenStore()
        try tokens.setRefreshToken("refresh-1")
        let session = MemberSession(transport: backend, tokenStore: tokens)
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let runtime = RelayRuntime(
            session: session, deviceID: { deviceID },
            hostTicketURL: URL(string: "https://api.example.com/v1/relay/host-ticket")!)
        let socket = RelayInstallSocket(
            reply: #"{"type":"relay.install.result","paired":true,"state":"connecting","apps":0}"#,
            identityKey: Curve25519.Signing.PrivateKey())
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        do {
            return (socket, backend, .success(try await runtime.enroll(on: connection, name: "Studio")))
        } catch {
            return (socket, backend, .failure(error))
        }
    }

    @Test("後台沒下發 relayUrl:丟 notProvisioned、主機服務沒收到 relay.install、後台雜湊撤銷")
    func missingRelayURLStopsBeforeInstall() async throws {
        let ticket = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z"}"#
        let (socket, backend, result) = try await Self.enroll(ticketBody: ticket)

        guard case .failure(let error) = result else { Issue.record("應該失敗,卻成功了"); return }
        #expect(error as? RelayEndpointError == .notProvisioned)
        #expect(socket.messages(ofType: "relay.install").isEmpty)
        #expect(backend.requests.contains { $0.method == "POST" && $0.path == "/v1/members/me/relay-pairings" })
        #expect(backend.requests.contains { $0.method == "DELETE" && $0.path.hasPrefix("/v1/members/me/relay-pairings/") })
    }

    @Test("後台有下發 relayUrl:送出 relay.install(對照組,確認上一條不是因為流程根本沒走到)")
    func presentRelayURLInstalls() async throws {
        let ticket = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z","relayUrl":"wss://relay.example.com"}"#
        let (socket, _, result) = try await Self.enroll(ticketBody: ticket)

        guard case .success = result else { Issue.record("應該成功: \(result)"); return }
        #expect(socket.messages(ofType: "relay.install").count == 1)
    }
}

private final class RelayInstallSocket: HostServiceTransport, WebSocketSession {
    private let reply: String
    private let identityKey: Curve25519.Signing.PrivateKey?
    private let recorded = Mutex<[String]>([])
    private let mailbox = RelayInstallMailbox()
    private static let noiseKey = String(repeating: "cd", count: 32)

    private let statusReply: String?

    init(reply: String, statusReply: String? = nil, identityKey: Curve25519.Signing.PrivateKey? = nil) {
        self.reply = reply
        self.statusReply = statusReply
        self.identityKey = identityKey
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    /// 依協定簽 `purrdr-host-identity-v1` + NUL + 挑戰 + Noise 公鑰。
    private func identity(challenge: String) throws -> [String: Any]? {
        guard let identityKey, let challengeBytes = HostIdentityVerifier.bytes(hex: challenge),
              let noise = HostIdentityVerifier.bytes(hex: Self.noiseKey) else { return nil }
        var message = Data("purrdr-host-identity-v1".utf8)
        message.append(0)
        message.append(challengeBytes)
        message.append(noise)
        return [
            "noise_public_key": Self.noiseKey, "signing_public_key": Self.hex(identityKey.publicKey.rawRepresentation),
            "challenge_signature": Self.hex(try identityKey.signature(for: message)),
        ]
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
        var out: [String: Any]
        if type == "hello" {
            out = [
                "type": "welcome", "protocol_version": HostServiceProtocol.version, "host_service_version": "0.24.0",
                "herdr": ["version": "0.9.5", "protocol": 22, "capabilities": [String]()] as [String: Any], "read_only": false,
                "features": ["relay_mode"],
            ]
            if let identity = try identity(challenge: message["challenge"] as? String ?? "") { out["host_identity"] = identity }
        } else if type == "relay.status" {
            out = ["type": "relay.status.result", "paired": false, "state": "not_configured", "apps": 0]
            if let statusReply, let object = try JSONSerialization.jsonObject(with: Data(statusReply.utf8)) as? [String: Any] { out = object }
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
