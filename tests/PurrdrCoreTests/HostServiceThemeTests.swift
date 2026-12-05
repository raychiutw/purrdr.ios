import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 主機主題經主機服務(#757、raychiutw/purrdr.host#155):SSH 橋接與 HTTPS 共用,不再經 SSH 讀 config.toml。
/// 以腳本化的內存連線驗證，不需要真的網路。
@Suite("主機主題:主機服務")
struct HostServiceThemeTests {
    private static let version = "3b1f6a5f0c1d4e9a8b7c6d5e4f30291817161514131211100f0e0d0c0b0a0908"

    private static func theme(
        _ replies: [String: String] = [:], features: [String]? = ["herdr_theme"], readOnly: Bool = false
    ) -> (theme: HostServiceTheme, socket: ThemeSocket) {
        let socket = ThemeSocket(replies: replies, features: features, readOnly: readOnly)
        let connection = HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" })
        return (HostServiceTheme(connection: connection), socket)
    }

    private static let themeReply =
        #"{"type":"herdr_theme.read.result","state":"theme","unchanged":false,"version":"\#(version)","toml":"[theme]\nname = \"tokyo-night\"\n"}"#

    @Test("讀主題：沒有已知版本時送 herdr_theme.read,toml 交給既有的主題解析,版本是主機回的指紋")
    func readsTheme() async throws {
        let (theme, socket) = Self.theme(["herdr_theme.read": Self.themeReply])

        let update = try await theme.readTheme(ifChangedFrom: nil)

        guard case .changed(let hostTheme, let version) = update else { Issue.record("應該是 changed:\(update)"); return }
        #expect(hostTheme.name == "tokyo-night")
        #expect(version == HostFileVersion(checksum: Self.version))
        let sent = try #require(socket.messages(ofType: "herdr_theme.read").first)
        #expect(sent["known_version"] == nil)
    }

    @Test("有已知版本：帶 known_version;主機回 unchanged 就不重讀")
    func skipsUnchanged() async throws {
        let (theme, socket) = Self.theme([
            "herdr_theme.read": #"{"type":"herdr_theme.read.result","state":"theme","unchanged":true,"version":"\#(Self.version)"}"#
        ])

        let update = try await theme.readTheme(ifChangedFrom: HostFileVersion(checksum: Self.version))

        #expect(update == .unchanged)
        let sent = try #require(socket.messages(ofType: "herdr_theme.read").first)
        #expect(sent["known_version"] as? String == Self.version)
    }

    @Test("missing、no_theme、invalid 都是預設主題，不是錯誤", arguments: ["missing", "no_theme", "invalid"])
    func defaultThemeStates(state: String) async throws {
        let (theme, _) = Self.theme(["herdr_theme.read": #"{"type":"herdr_theme.read.result","state":"\#(state)","unchanged":false}"#])

        let update = try await theme.readTheme(ifChangedFrom: nil)

        guard case .changed(let hostTheme, _) = update else { Issue.record("應該是 changed:\(update)"); return }
        #expect(hostTheme.name == "catppuccin")
    }

    @Test("主機服務沒宣告 herdr_theme(太舊):照實回報，不送訊息也不退回 SSH")
    func outdatedHostService() async throws {
        let (theme, socket) = Self.theme(features: nil)
        let expected = HostServiceError.hostServiceUpdateRequired(.herdrTheme, installedVersion: "0.19.0")

        await #expect(throws: expected) { try await theme.readTheme(ifChangedFrom: nil) }
        await #expect(throws: expected) { try await theme.inspect() }
        #expect(socket.messages(ofType: "herdr_theme.read").isEmpty)
        #expect(socket.messages(ofType: "theme_reference.status").isEmpty)
    }

    @Test("同意流程：status 查安裝狀態(沒有使用者名稱),install 與 remove 送對應訊息")
    func referenceLifecycle() async throws {
        let (theme, socket) = Self.theme()

        let inspection = try await theme.inspect()
        try await theme.install()
        try await theme.restore()

        #expect(inspection == HostThemeInspection(user: nil, isInstalled: false))
        #expect(socket.messages(ofType: "theme_reference.status").count == 1)
        #expect(socket.messages(ofType: "theme_reference.install").count == 1)
        #expect(socket.messages(ofType: "theme_reference.remove").count == 1)
    }

    @Test("唯讀裝置不能安裝參考檔:照實回報")
    func readOnlyDeviceCannotInstall() async throws {
        let (theme, _) = Self.theme(readOnly: true)

        await #expect(throws: HostServiceError.readOnlyDevice) { try await theme.install() }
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
        case "theme_reference.install", "theme_reference.remove":
            reply = readOnly
                ? ["type": "error", "code": "read_only_device", "message": "read only"]
                : ["type": "\(type).result", "installed": type == "theme_reference.install"]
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
