import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// Codex 啟動器的背景清除經主機服務(#1484):只剩查狀態與移除,SSH 橋接與 HTTPS 共用。
@Suite("Codex 啟動器:主機服務清除")
struct HostServiceCodexLauncherCleanerTests {
    private static func cleaner(
        _ replies: [String: String] = [:], features: [String]? = ["codex_launcher"], readOnly: Bool = false
    ) -> (cleaner: HostServiceCodexLauncherCleaner, socket: CodexLauncherSocket) {
        let socket = CodexLauncherSocket(replies: replies, features: features, readOnly: readOnly)
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        return (HostServiceCodexLauncherCleaner(connection: connection), socket)
    }

    private static func reply(_ operation: String, installed: Bool, supported: Bool) -> String {
        #"{"type":"codex_launcher.\#(operation).result","installed":\#(installed),"supported":\#(supported)}"#
    }

    @Test("查狀態:送 codex_launcher.status,回報是否已安裝")
    func isInstalledReportsStatus() async throws {
        let (cleaner, socket) = Self.cleaner(["codex_launcher.status": Self.reply("status", installed: true, supported: true)])

        #expect(try await cleaner.isInstalled())
        #expect(socket.messages(ofType: "codex_launcher.status").count == 1)
    }

    @Test("移除:送 codex_launcher.remove")
    func removeSendsMessage() async throws {
        let (cleaner, socket) = Self.cleaner(["codex_launcher.remove": Self.reply("remove", installed: false, supported: true)])

        try await cleaner.remove()

        #expect(socket.messages(ofType: "codex_launcher.remove").count == 1)
    }

    @Test("主機服務沒宣告 codex_launcher(太舊):照實回報,不送訊息")
    func outdatedHostService() async throws {
        let (cleaner, socket) = Self.cleaner(features: nil)
        let expected = HostServiceError.hostServiceUpdateRequired(.codexLauncher, installedVersion: "0.19.0")

        await #expect(throws: expected) { try await cleaner.isInstalled() }
        await #expect(throws: expected) { try await cleaner.remove() }
        #expect(socket.messages(ofType: "codex_launcher.status").isEmpty)
        #expect(socket.messages(ofType: "codex_launcher.remove").isEmpty)
    }

    @Test("唯讀裝置:移除照實回報唯讀")
    func readOnlyDeviceCannotRemove() async throws {
        let (cleaner, _) = Self.cleaner(readOnly: true)

        await #expect(throws: HostServiceError.readOnlyDevice) { try await cleaner.remove() }
    }
}

/// 照協定回應的內存主機服務:`hello` 回帶 `features` 的 welcome,其餘訊息回 `replies`;唯讀時寫入類訊息回 `read_only_device`。
private final class CodexLauncherSocket: HostServiceTransport, WebSocketSession {
    private let replies: [String: String]
    private let features: [String]?
    private let readOnly: Bool
    private let recorded = Mutex<[String]>([])
    private let mailbox = CodexLauncherMailbox()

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
        } else if readOnly, type == "codex_launcher.install" || type == "codex_launcher.remove" {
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

private actor CodexLauncherMailbox {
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
