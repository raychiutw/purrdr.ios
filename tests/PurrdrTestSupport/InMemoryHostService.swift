import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

/// 測試用的記憶體主機服務傳輸:與 `DemoHostServiceTransport` 同一個 seam(`HostServiceTransport`)，不開 socket。
///
/// 握手自動回 `welcome`;其他訊息交給 `handler`,它回幾則就送幾則(空陣列代表主機不回應;預設 `rejectsUnhandled` 立刻回 `invalid_message`,不讓請求白等到期限)。
public final class InMemoryHostService: HostServiceTransport {
    public typealias Handler = @Sendable (HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage]

    private struct State {
        var received: [HostServiceProtocol.ClientMessage] = []
        var openCount = 0
        var sessions: [InMemoryHostServiceSession] = []
        var heldOperations: [String] = []
        var heldReplies: [HeldReply] = []
        var failures: [String: [HostServiceProtocol.ErrorMessage]] = [:]
        var openFailure: (any Error)?
        var droppingAfterAccept: [String] = []
    }

    private struct HeldReply {
        let session: InMemoryHostServiceSession
        let replies: [HostServiceProtocol.ServerMessage]
    }

    /// 同步進來的主機服務版本(`vendor/purrdr-host/VERSION` 的 `host_service_version`),預設回報它,與假主機服務一致。
    public static let currentHostServiceVersion: String = {
        let versionFile = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/VERSION")
        let text = (try? String(contentsOf: versionFile, encoding: .utf8)) ?? ""
        let line = text.split(whereSeparator: \.isNewline).first { $0.hasPrefix("host_service_version=") }
        return line.map { String($0.dropFirst("host_service_version=".count)) } ?? "0.29.1"
    }()

    private let hostServiceVersion: String
    private let herdrVersion: String
    private let readOnly: Bool
    private let features: [String]
    private let handler: Handler
    /// 握手回報的 herdr 狀態與主機作業系統(purrdr.host#432);`nil` 是舊版主機服務,不回報。
    private let herdrSetupHello = Mutex<(state: HostServiceProtocol.HerdrReadiness?, system: String?)>((nil, nil))

    /// 改握手回報的 herdr 狀態(下一次撥號生效)。不是 ready 時 `welcome.herdr` 是空值,與主機服務一樣。
    public func setHerdrState(_ state: HostServiceProtocol.HerdrReadiness?, system: String? = "macos") {
        herdrSetupHello.withLock { $0 = (state, system) }
    }
    /// 握手時出示的主機身分(purrdr.ios#903):收到 `hello.challenge` 回 `welcome.host_identity`;`nil` 是不出示(舊版主機)。
    private let hostIdentity: (@Sendable (String?) -> HostServiceProtocol.HostIdentity?)?
    private let state = Mutex(State())

    public init(hostServiceVersion: String = InMemoryHostService.currentHostServiceVersion, herdrVersion: String = "0.9.5", readOnly: Bool = false,
        features: [String] = [], handler: @escaping Handler = InMemoryHostService.rejectsUnhandled,
        hostIdentity: (@Sendable (String?) -> HostServiceProtocol.HostIdentity?)? = nil
    ) {
        self.hostIdentity = hostIdentity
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
    public static let outdatedHostServiceVersion = "0.29.0"

    /// 這個操作(wire 的 `type`,如 `pane.read`)收到的請求,依送出順序。
    public func requests(of operation: String) -> [HostServiceProtocol.ClientMessage] {
        requests.filter { $0.operation == operation }
    }

    /// 下一個 `operation` 請求先不回應,等 `releaseHeld()`(模擬讀取進行中)。
    public func hold(_ operation: String) {
        state.withLock { $0.heldOperations.append(operation) }
    }

    /// 正被擋著、還沒回應的請求數。
    public var heldCount: Int { state.withLock { $0.heldReplies.count } }

    /// 回應所有被擋著的請求。
    public func releaseHeld() {
        let released = state.withLock { state in
            defer { state.heldReplies = [] }
            return state.heldReplies
        }
        for held in released {
            for reply in held.replies { held.session.deliver(reply) }
        }
    }

    /// 下一個 `operation` 請求回 `code` 錯誤(之後恢復正常);`herdrCode` 是 `herdr_error` 帶的原碼。
    public func fail(_ operation: String, code: HostServiceProtocol.ErrorCode, message: String = "injected", herdrCode: String? = nil) {
        let failure = HostServiceProtocol.ErrorMessage(code: code, message: message, herdrCode: herdrCode)
        state.withLock { $0.failures[operation, default: []].append(failure) }
    }

    /// 下一個 `operation` 請求只回 `request.accepted`(主機已收下),接著斷線:結果沒回到手機(冪等送出,#892)。
    public func dropAfterAccepting(_ operation: String) {
        state.withLock { $0.droppingAfterAccept.append(operation) }
    }

    /// 設了就讓之後開連線都丟這個錯(連不上主機);`nil` 回復正常。
    public func setOpenFailure(_ failure: (any Error)?) {
        state.withLock { $0.openFailure = failure }
    }

    /// 已開啟的連線數。
    public var openCount: Int { state.withLock { $0.openCount } }

    /// 主機主動推給所有開著的連線(例如事件)。
    public func push(_ message: HostServiceProtocol.ServerMessage) {
        let sessions = state.withLock { $0.sessions }
        for session in sessions { session.deliver(message) }
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        if let openFailure = state.withLock({ $0.openFailure }) { throw openFailure }
        let session = InMemoryHostServiceSession(respond: { [self] message, session in
            let replies = respond(to: message, from: session)
            let drops = state.withLock { state -> Bool in
                guard let index = state.droppingAfterAccept.firstIndex(of: message.operation) else { return false }
                state.droppingAfterAccept.remove(at: index)
                return true
            }
            guard drops else { return (replies, false) }
            return (replies.filter { if case .requestAccepted = $0 { true } else { false } }, true)
        })
        state.withLock {
            $0.openCount += 1
            $0.sessions.append(session)
        }
        return session
    }

    private func respond(to message: HostServiceProtocol.ClientMessage, from session: InMemoryHostServiceSession) -> [HostServiceProtocol.ServerMessage] {
        state.withLock { $0.received.append(message) }
        if case .hello(let hello) = message {
            let reported = herdrSetupHello.withLock { $0 }
            let ready = reported.state == nil || reported.state == .ready
            return [.welcome(.init(
                requestId: hello.requestId, protocolVersion: HostServiceProtocol.version,
                herdrState: reported.state, hostOs: reported.state == nil ? nil : reported.system, hostServiceVersion: hostServiceVersion,
                herdr: ready ? .init(version: herdrVersion, protocol: 22, capabilities: []) : .init(version: "", protocol: 0, capabilities: []),
                readOnly: readOnly, homeDirectory: "/Users/demo",
                hostId: "in-memory-host", features: features, hostIdentity: hostIdentity?(hello.challenge)))]
        }
        let operation = message.operation
        let injected = state.withLock { state -> HostServiceProtocol.ErrorMessage? in
            guard var queue = state.failures[operation], !queue.isEmpty else { return nil }
            let failure = queue.removeFirst()
            state.failures[operation] = queue
            return failure
        }
        if var injected {
            injected.requestId = message.requestID
            return [.errorMessage(injected)]
        }
        let replies = handler(message)
        let isHeld = state.withLock { state -> Bool in
            guard let index = state.heldOperations.firstIndex(of: operation) else { return false }
            state.heldOperations.remove(at: index)
            state.heldReplies.append(HeldReply(session: session, replies: replies))
            return true
        }
        return isHeld ? [] : replies
    }
}

/// 一條記憶體連線:收協定訊息、把回應放進收件匣。
final class InMemoryHostServiceSession: WebSocketSession {
    /// 回應與回完之後要不要斷線。
    private let respond: @Sendable (HostServiceProtocol.ClientMessage, InMemoryHostServiceSession) -> ([HostServiceProtocol.ServerMessage], Bool)
    private let inbox: AsyncStream<WebSocketMessage>
    private let outbox: AsyncStream<WebSocketMessage>.Continuation
    private let isClosed = Mutex(false)

    init(respond: @escaping @Sendable (HostServiceProtocol.ClientMessage, InMemoryHostServiceSession) -> ([HostServiceProtocol.ServerMessage], Bool)) {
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
        let (replies, drops) = respond(message, self)
        for reply in replies { deliver(reply) }
        if drops { await close() }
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
    /// 訊息的操作名稱(wire 的 `type`,如 `pane.read`)。
    public var operation: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["type"] as? String ?? ""
    }

    /// 訊息的 `request_id`(握手與沒有的訊息回 `nil`)。
    public var requestID: String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["request_id"] as? String
    }
}
