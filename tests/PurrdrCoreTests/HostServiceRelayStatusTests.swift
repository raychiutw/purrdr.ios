import Crypto
import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 主機服務在 `relay.status.result` 標註「中繼需要更新」(raychiutw/purrdr.host#325、purrdr.ios#1312;新版主機不再送)。
@Suite("中繼模式:主機標註需要更新", .timeLimit(.minutes(1)))
struct HostServiceRelayUpdateRequiredTests {
    private static let updateRequiredStatus =
        #"{"type":"relay.status.result","paired":true,"state":"connected","apps":0,"key_hash":"ab","update_required":true,"min_relay_version":"1.2.0"}"#

    private static func connection(statusReply: String?) -> HTTPSHostConnection {
        let socket = RelayStatusSocket(reply: "{}", statusReply: statusReply)
        return HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
    }

    @Test("relay.status 回 update_required:status() 帶出標示與最低版本")
    func statusCarriesUpdateRequired() async throws {
        let reader = HostServiceRelayStatusReader(connection: Self.connection(statusReply: Self.updateRequiredStatus))

        let status = try await reader.status()

        #expect(status == HostRelayStatus(keyHash: "ab", updateRequired: true, minRelayVersion: "1.2.0"))
    }

    @Test("讀到主機標註需要更新:通知 onUpdateRequired")
    func updateRequiredStatusNotifies() async throws {
        let notified = Mutex(0)
        let reader = HostServiceRelayStatusReader(
            connection: Self.connection(statusReply: Self.updateRequiredStatus), onUpdateRequired: { notified.withLock { $0 += 1 } })

        _ = try await reader.status()

        #expect(notified.withLock { $0 } == 1)
    }

    @Test("主機沒有標註:不通知")
    func plainStatusDoesNotNotify() async throws {
        let notified = Mutex(0)
        let reader = HostServiceRelayStatusReader(connection: Self.connection(statusReply: nil), onUpdateRequired: { notified.withLock { $0 += 1 } })

        _ = try await reader.status()

        #expect(notified.withLock { $0 } == 0)
    }
}

/// 既有主機改用中繼(purrdr.ios#1331、purrdr.host#334):`relay.access` 讀這台裝置的房間資訊與新的 app 金鑰。
@Suite("中繼模式:relay.access 讀取", .timeLimit(.minutes(1)))
struct HostServiceRelayAccessTests {
    private static let identityKey = Curve25519.Signing.PrivateKey()
    private static let grantedReply =
        #"{"type":"relay.access.result","paired":true,"relay_url":"https://purrdr-relay.example.workers.dev","room_id":"ef56","app_key":"ab12"}"#

    private static func reader(features: [String], accessReply: String?) -> (HostServiceRelayStatusReader, RelayStatusSocket) {
        let socket = RelayStatusSocket(reply: "{}", accessReply: accessReply, features: features, identityKey: identityKey)
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        return (HostServiceRelayStatusReader(connection: connection), socket)
    }

    @Test("主機宣告 relay_access 且設了中繼:回房間資訊、新的 app 金鑰,與經驗證的主機公鑰")
    func readsTheGrant() async throws {
        let (reader, socket) = Self.reader(features: ["relay_mode", "relay_access"], accessReply: Self.grantedReply)

        let reading = try await reader.access()

        #expect(reading == .granted(RelayAccessGrant(
            relayURL: "https://purrdr-relay.example.workers.dev", roomID: "ef56", appKey: "ab12", hostPublicKey: String(repeating: "cd", count: 32))))
        #expect(socket.messages(ofType: "relay.access").count == 1)
    }

    @Test("主機沒設中繼:paired 為 false,回 notConfigured")
    func notConfigured() async throws {
        let (reader, _) = Self.reader(features: ["relay_mode", "relay_access"], accessReply: #"{"type":"relay.access.result","paired":false}"#)

        #expect(try await reader.access() == .notConfigured)
    }

    @Test("主機沒宣告 relay_access:不送請求(送了會換掉金鑰),丟 hostLacksRelay")
    func unsupportedHostIsNeverAsked() async throws {
        let (reader, socket) = Self.reader(features: ["relay_mode"], accessReply: Self.grantedReply)

        await #expect(throws: RelayHostSupportError.hostLacksRelay) { try await reader.access() }
        #expect(socket.messages(ofType: "relay.access").isEmpty)
    }

    @Test("連線在主機設好中繼之前就建立了:welcome 的舊清單沒有 relay_access,access() 要重新握手,不能直接說不支援(purrdr.ios#1331 熱修)")
    func reconnectsWhenTheCachedWelcomeLacksRelayAccess() async throws {
        let socket = RelayStatusSocket(reply: "{}", accessReply: Self.grantedReply, features: ["relay_mode"], identityKey: Self.identityKey)
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        // App 先連上主機(這時主機還沒設中繼,welcome 沒有 relay_access),之後使用者才在主機上執行 `purrdr relay set`。
        _ = try await connection.hostServiceInfo()
        socket.features = ["relay_mode", "relay_access"]

        let reading = try await HostServiceRelayStatusReader(connection: connection).access()

        #expect(reading == .granted(RelayAccessGrant(
            relayURL: "https://purrdr-relay.example.workers.dev", roomID: "ef56", appKey: "ab12", hostPublicKey: String(repeating: "cd", count: 32))))
    }

    @Test("重新握手後主機仍然沒宣告 relay_access:照舊丟 hostLacksRelay,不送請求")
    func stillUnsupportedAfterReconnect() async throws {
        let socket = RelayStatusSocket(reply: "{}", accessReply: Self.grantedReply, features: ["relay_mode"], identityKey: Self.identityKey)
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        _ = try await connection.hostServiceInfo()

        await #expect(throws: RelayHostSupportError.hostLacksRelay) { try await HostServiceRelayStatusReader(connection: connection).access() }
        #expect(socket.messages(ofType: "relay.access").isEmpty)
    }
}

private final class RelayStatusSocket: HostServiceTransport {
    private let reply: String
    private let identityKey: Curve25519.Signing.PrivateKey?
    private let recorded = Mutex<[String]>([])
    private static let noiseKey = String(repeating: "cd", count: 32)

    private let statusReply: String?

    private let accessReply: String?
    private let featureList: Mutex<[String]>
    var features: [String] {
        get { featureList.withLock { $0 } }
        set { featureList.withLock { $0 = newValue } }
    }

    init(
        reply: String, statusReply: String? = nil, accessReply: String? = nil, features: [String] = ["relay_mode"],
        identityKey: Curve25519.Signing.PrivateKey? = nil
    ) {
        self.reply = reply
        self.statusReply = statusReply
        self.accessReply = accessReply
        featureList = Mutex(features)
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

    /// 每次連線一條獨立的 session(各自的信箱),與真的 WebSocket 一樣:舊連線關閉後不會偷新連線的回應。
    func open(bearerToken: String) async throws -> any WebSocketSession { RelayStatusSession(owner: self) }

    fileprivate func record(_ text: String) { recorded.withLock { $0.append(text) } }

    fileprivate func response(to text: String) throws -> String? {
        let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        guard let type = message["type"] as? String, let requestID = message["request_id"] as? String else { return nil }
        var out: [String: Any]
        if type == "hello" {
            out = [
                "type": "welcome", "protocol_version": HostServiceProtocol.version, "host_service_version": "0.24.0",
                "herdr": ["version": "0.9.5", "protocol": 22, "capabilities": [String]()] as [String: Any], "read_only": false,
                "features": features,
            ]
            if let identity = try identity(challenge: message["challenge"] as? String ?? "") { out["host_identity"] = identity }
        } else if type == "relay.status" {
            out = ["type": "relay.status.result", "paired": false, "state": "not_configured", "apps": 0]
            if let statusReply, let object = try JSONSerialization.jsonObject(with: Data(statusReply.utf8)) as? [String: Any] { out = object }
        } else if type == "relay.access" {
            guard let accessReply, let object = try JSONSerialization.jsonObject(with: Data(accessReply.utf8)) as? [String: Any] else { return nil }
            out = object
        } else {
            guard type == "relay.install",
                  let object = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else { return nil }
            out = object
        }
        out["request_id"] = requestID
        return String(decoding: try JSONSerialization.data(withJSONObject: out), as: UTF8.self)
    }
}

private final class RelayStatusSession: WebSocketSession {
    private let owner: RelayStatusSocket
    private let mailbox = RelayStatusMailbox()

    init(owner: RelayStatusSocket) { self.owner = owner }

    func send(_ text: String) async throws {
        owner.record(text)
        if let reply = try owner.response(to: text) { await mailbox.put(reply) }
    }

    func receive() async throws -> WebSocketMessage { .text(await mailbox.take()) }
    func sendPing() async throws {}
    func close() async {}
}

private actor RelayStatusMailbox {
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
