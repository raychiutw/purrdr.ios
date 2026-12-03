import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// Codex 啟動器經主機服務(#796、raychiutw/purrdr.host#147):SSH 橋接與 HTTPS 共用,不再經 SSH 寫 ~/.local/bin/codex。
@Suite("Codex 啟動器:主機服務", .timeLimit(.minutes(1)))
struct HostServiceCodexLauncherTests {
    private static func launcher(
        _ replies: [String: String] = [:], features: [String]? = ["codex_launcher"], readOnly: Bool = false
    ) -> (launcher: HostServiceCodexLauncher, socket: CodexLauncherSocket) {
        let socket = CodexLauncherSocket(replies: replies, features: features, readOnly: readOnly)
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        return (HostServiceCodexLauncher(connection: connection), socket)
    }

    private static func reply(_ operation: String, installed: Bool, supported: Bool) -> String {
        #"{"type":"codex_launcher.\#(operation).result","installed":\#(installed),"supported":\#(supported)}"#
    }

    @Test("檢查：送 codex_launcher.status,回報已安裝與平台是否支援")
    func inspectReportsStatus() async throws {
        let (launcher, socket) = Self.launcher(["codex_launcher.status": Self.reply("status", installed: true, supported: true)])

        let inspection = try await launcher.inspect()

        #expect(inspection == CodexLauncherInspection(isInstalled: true, isSupported: true))
        #expect(socket.messages(ofType: "codex_launcher.status").count == 1)
    }

    @Test("Windows:status 回 supported=false,照實交給畫面")
    func windowsIsNotSupported() async throws {
        let (launcher, _) = Self.launcher(["codex_launcher.status": Self.reply("status", installed: false, supported: false)])

        let inspection = try await launcher.inspect()

        #expect(inspection == CodexLauncherInspection(isInstalled: false, isSupported: false))
    }

    @Test("安裝與移除各送對應訊息")
    func installAndRemoveSendMessages() async throws {
        let (launcher, socket) = Self.launcher([
            "codex_launcher.install": Self.reply("install", installed: true, supported: true),
            "codex_launcher.remove": Self.reply("remove", installed: false, supported: true),
        ])

        try await launcher.install()
        try await launcher.restore()

        #expect(socket.messages(ofType: "codex_launcher.install").count == 1)
        #expect(socket.messages(ofType: "codex_launcher.remove").count == 1)
    }

    @Test("主機服務沒宣告 codex_launcher(太舊):照實回報,不送訊息也不退回 SSH")
    func outdatedHostService() async throws {
        let (launcher, socket) = Self.launcher(features: nil)
        let expected = HostServiceError.hostServiceUpdateRequired(.codexLauncher, installedVersion: "0.19.0")

        await #expect(throws: expected) { try await launcher.inspect() }
        await #expect(throws: expected) { try await launcher.install() }
        await #expect(throws: expected) { try await launcher.restore() }
        #expect(socket.messages(ofType: "codex_launcher.status").isEmpty)
        #expect(socket.messages(ofType: "codex_launcher.install").isEmpty)
        #expect(socket.messages(ofType: "codex_launcher.remove").isEmpty)
    }

    @Test("codex_launcher_exists:~/.local/bin/codex 是使用者自己的檔案,安裝回專屬錯誤")
    func existingCodexIsNotOverwritten() async throws {
        let (launcher, _) = Self.launcher([
            "codex_launcher.install": #"{"type":"error","code":"codex_launcher_exists","message":"exists"}"#
        ])

        await #expect(throws: CodexLauncherError.codexAlreadyThere) { try await launcher.install() }
    }

    @Test("codex_launcher_unsupported:Windows 安裝回專屬錯誤")
    func unsupportedPlatform() async throws {
        let (launcher, _) = Self.launcher([
            "codex_launcher.install": #"{"type":"error","code":"codex_launcher_unsupported","message":"windows"}"#
        ])

        await #expect(throws: CodexLauncherError.unsupported) { try await launcher.install() }
    }

    @Test("唯讀裝置只能查狀態:安裝與移除照實回報唯讀")
    func readOnlyDeviceCanOnlyInspect() async throws {
        let (launcher, _) = Self.launcher(["codex_launcher.status": Self.reply("status", installed: true, supported: true)], readOnly: true)

        _ = try await launcher.inspect()
        await #expect(throws: HostServiceError.readOnlyDevice) { try await launcher.install() }
        await #expect(throws: HostServiceError.readOnlyDevice) { try await launcher.restore() }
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
