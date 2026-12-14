import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 主題參考檔的清除經主機服務(#1347):只用 `theme_reference.status` 與 `remove`;SSH 橋接與 HTTPS 共用。
/// 以腳本化的內存連線驗證，不需要真的網路。
@Suite("主題參考檔:主機服務")
struct HostServiceThemeReferenceTests {
    private static func reference(
        features: [String]? = ["herdr_theme"], readOnly: Bool = false
    ) -> (reference: HostServiceThemeReference, socket: ThemeSocket) {
        let socket = ThemeSocket(replies: [:], features: features, readOnly: readOnly)
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        return (HostServiceThemeReference(connection: connection), socket)
    }

    @Test("主機服務沒宣告 herdr_theme(太舊):照實回報，不送任何訊息")
    func outdatedHostService() async throws {
        let (reference, socket) = Self.reference(features: nil)
        let expected = HostServiceError.hostServiceUpdateRequired(.herdrTheme, installedVersion: "0.19.0")

        await #expect(throws: expected) { try await reference.isInstalled() }
        await #expect(throws: expected) { try await reference.remove() }
        #expect(socket.messages(ofType: "theme_reference.status").isEmpty)
        #expect(socket.messages(ofType: "theme_reference.remove").isEmpty)
    }

    @Test("status 查安裝狀態，remove 送對應訊息")
    func statusAndRemove() async throws {
        let (reference, socket) = Self.reference()

        let installed = try await reference.isInstalled()
        try await reference.remove()

        #expect(installed == false)
        #expect(socket.messages(ofType: "theme_reference.status").count == 1)
        #expect(socket.messages(ofType: "theme_reference.remove").count == 1)
        #expect(socket.messages(ofType: "theme_reference.install").isEmpty)
        #expect(socket.messages(ofType: "herdr_theme.read").isEmpty)
    }

    @Test("唯讀裝置的 remove:照實回報")
    func readOnlyDeviceCannotRemove() async throws {
        let (reference, _) = Self.reference(readOnly: true)

        await #expect(throws: HostServiceError.readOnlyDevice) { try await reference.remove() }
    }
}

/// 照協定回應的內存主機服務：`hello` 回帶 `features` 的 welcome，其餘訊息回 `replies`(沒設定的主題訊息回預設值)。
private final class ThemeSocket: HostServiceTransport, WebSocketSession {
    private let replies: [String: String]
    private let features: [String]?
    private let readOnly: Bool
    private let recorded = Mutex<[String]>([])
    private let mailbox = ThemeMailbox()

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
        switch type {
        case "hello":
            reply = [
                "type": "welcome", "protocol_version": HostServiceProtocol.version, "host_service_version": "0.19.0",
                "herdr": ["version": "0.9.5", "protocol": 22, "capabilities": [String]()] as [String: Any], "read_only": readOnly,
            ]
            if let features { reply["features"] = features }
        case "theme_reference.remove":
            reply = readOnly
                ? ["type": "error", "code": "read_only_device", "message": "read only"]
                : ["type": "\(type).result", "installed": false]
        case "theme_reference.status":
            reply = ["type": "theme_reference.status.result", "installed": false]
        default:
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

private actor ThemeMailbox {
    private var queued: [String] = []
    private var waiting: [CheckedContinuation<String, Never>] = []

    func put(_ text: String) {
        if waiting.isEmpty {
            queued.append(text)
        } else {
            waiting.removeFirst().resume(returning: text)
        }
    }

    func take() async -> String {
        if !queued.isEmpty { return queued.removeFirst() }
        return await withCheckedContinuation { waiting.append($0) }
    }
}
