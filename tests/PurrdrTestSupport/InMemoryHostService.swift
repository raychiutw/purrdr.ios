import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

/// 測試用的記憶體主機服務傳輸:與 `DemoHostServiceTransport` 同一個 seam(`HostServiceTransport`)，不開 socket。
///
/// 握手自動回 `welcome`;其他訊息交給 `handler`,它回幾則就送幾則(空陣列代表主機不回應)。
public final class InMemoryHostService: HostServiceTransport {
    public typealias Handler = @Sendable (HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage]

    private struct State {
        var received: [HostServiceProtocol.ClientMessage] = []
        var openCount = 0
        var sessions: [InMemoryHostServiceSession] = []
    }

    /// 同步進來的主機服務版本(`vendor/purrdr-host/VERSION` 的 `host_service_version`),預設回報它,與假主機服務一致。
    public static let currentHostServiceVersion: String = {
        let versionFile = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/VERSION")
        let text = (try? String(contentsOf: versionFile, encoding: .utf8)) ?? ""
        let line = text.split(whereSeparator: \.isNewline).first { $0.hasPrefix("host_service_version=") }
        return line.map { String($0.dropFirst("host_service_version=".count)) } ?? "0.20.0"
    }()

    private let hostServiceVersion: String
    private let herdrVersion: String
    private let readOnly: Bool
    private let features: [String]
    private let handler: Handler
    private let state = Mutex(State())

    public init(hostServiceVersion: String = InMemoryHostService.currentHostServiceVersion, herdrVersion: String = "0.9.5", readOnly: Bool = false,
        features: [String] = [], handler: @escaping Handler = { _ in [] }
    ) {
        self.hostServiceVersion = hostServiceVersion
        self.herdrVersion = herdrVersion
        self.readOnly = readOnly
        self.features = features
        self.handler = handler
    }

    /// app 送出的訊息(含握手),依送出順序。
    public var received: [HostServiceProtocol.ClientMessage] { state.withLock { $0.received } }

    /// 握手之外的訊息。
    public var requests: [HostServiceProtocol.ClientMessage] {
        received.filter { if case .hello = $0 { false } else { true } }
    }

    /// 低於主機服務最低需求的版本(HTTPS 握手一定帶版本,「沒有版本」最貼近的情況就是太舊)。
    public static let outdatedHostServiceVersion = "0.18.0"

    /// 這個操作(wire 的 `type`,如 `pane.read`)收到的請求,依送出順序。
    public func requests(of operation: String) -> [HostServiceProtocol.ClientMessage] { [] }

    /// 下一個 `operation` 請求先不回應,等 `releaseHeld()`。
    public func hold(_ operation: String) {}

    /// 正被擋著、還沒回應的請求數。
    public var heldCount: Int { 0 }

    /// 回應所有被擋著的請求。
    public func releaseHeld() {}

    /// 下一個 `operation` 請求回 `code` 錯誤(之後恢復正常)。
    public func fail(_ operation: String, code: HostServiceProtocol.ErrorCode, message: String = "injected") {}

    /// 已開啟的連線數。
    public var openCount: Int { state.withLock { $0.openCount } }

    /// 主機主動推給所有開著的連線(例如事件)。
    public func push(_ message: HostServiceProtocol.ServerMessage) {
        let sessions = state.withLock { $0.sessions }
        for session in sessions { session.deliver(message) }
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        let session = InMemoryHostServiceSession(respond: { [self] message in respond(to: message) })
        state.withLock {
            $0.openCount += 1
            $0.sessions.append(session)
        }
        return session
    }

    private func respond(to message: HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage] {
        state.withLock { $0.received.append(message) }
        if case .hello(let hello) = message {
            return [.welcome(.init(
                requestId: hello.requestId, protocolVersion: HostServiceProtocol.version, hostServiceVersion: hostServiceVersion,
                herdr: .init(version: herdrVersion, protocol: 22, capabilities: []), readOnly: readOnly, homeDirectory: "/Users/demo",
                hostId: "in-memory-host", features: features))]
        }
        return handler(message)
    }
}

/// 一條記憶體連線:收協定訊息、把回應放進收件匣。
final class InMemoryHostServiceSession: WebSocketSession {
    private let respond: @Sendable (HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage]
    private let inbox: AsyncStream<WebSocketMessage>
    private let outbox: AsyncStream<WebSocketMessage>.Continuation
    private let isClosed = Mutex(false)

    init(respond: @escaping @Sendable (HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage]) {
        self.respond = respond
        (inbox, outbox) = AsyncStream<WebSocketMessage>.makeStream()
    }

    func deliver(_ message: HostServiceProtocol.ServerMessage) {
        guard !isClosed.withLock({ $0 }), let data = try? JSONEncoder().encode(message) else { return }
        outbox.yield(.text(String(decoding: data, as: UTF8.self)))
    }

    func send(_ text: String) async throws {
        guard !isClosed.withLock({ $0 }) else { throw HostServiceError.connectionLost }
        guard let message = try? JSONDecoder().decode(HostServiceProtocol.ClientMessage.self, from: Data(text.utf8)) else { return }
        for reply in respond(message) { deliver(reply) }
    }

    func receive() async throws -> WebSocketMessage {
        var iterator = inbox.makeAsyncIterator()
        return await iterator.next() ?? .closed(code: nil)
    }

    func sendPing() async throws {}

    func close() async {
        let wasClosed = isClosed.withLock { closed in
            defer { closed = true }
            return closed
        }
        guard !wasClosed else { return }
        outbox.yield(.closed(code: 1000))
        outbox.finish()
    }
}

extension HostServiceProtocol.ClientMessage {
    /// 訊息的 `request_id`(握手與沒有的訊息回 `nil`)。
    public var requestID: String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["request_id"] as? String
    }
}
