import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PurrdrCore
import Synchronization

/// 以 `URLSession` 連主機服務:沒有 TLS 指紋時 TLS 由系統處理，信任系統的公共 CA(Tailscale 代申請的 Let's Encrypt 憑證);
/// 有指紋(主機服務自己的 TLS 監聽,ADR-0036)時以公鑰指紋比對取代系統信任評估(`TLSPinningDelegate`)。
///
/// 非 Apple 平台經 FoundationNetworking(libcurl)。
public struct URLSessionHostServiceTransport: WebSocketConnecting, HostServiceHTTPSending {
    private let session: URLSession
    /// 釘選用的 session(由 app 層提供,可攜核心不碰 Security);沒有時不能連有指紋的位址。
    private let pinnedSessions: (any TLSPinnedSessionProviding)?
    /// 手動配對的憑證探測(由 app 層提供,可攜核心不碰 Security);沒有時一律視為可信。
    private let presentationProbe: (any TLSPresentationProbing)?
    /// 握手與一般 HTTPS 請求的逾時。
    private let timeout: TimeInterval

    public init(
        timeout: TimeInterval = 15, pinnedSessions: (any TLSPinnedSessionProviding)? = nil,
        presentationProbe: (any TLSPresentationProbing)? = nil
    ) {
        self.pinnedSessions = pinnedSessions
        self.presentationProbe = presentationProbe
        session = URLSession(configuration: .ephemeral, delegate: RedirectRefusingDelegate(), delegateQueue: nil)
        self.timeout = timeout
    }

    public func connect(to url: URL, bearerToken: String) async throws -> any WebSocketSession {
        try await connect(to: url, bearerToken: bearerToken, tlsPin: nil)
    }

    public func connect(to url: URL, bearerToken: String, tlsPin: TLSKeyFingerprint?) async throws -> any WebSocketSession {
        let (session, pinning) = try sessionAndDelegate(for: tlsPin)
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        let task = session.webSocketTask(with: request)
        // 預設上限 1 MiB;對話紀錄的視窗(300 行)可能更大。
        task.maximumMessageSize = 64 << 20
        task.resume()
        return URLSessionWebSocket(task: task, hostName: url.host(), pinning: pinning)
    }

    public func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        try await send(method: "GET", url, bearerToken: bearerToken, body: nil, tlsPin: nil)
    }

    public func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        try await send(method: "POST", url, bearerToken: bearerToken, body: body, tlsPin: nil)
    }

    public func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try await send(method: "GET", url, bearerToken: bearerToken, body: nil, tlsPin: tlsPin)
    }

    public func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try await send(method: "POST", url, bearerToken: bearerToken, body: body, tlsPin: tlsPin)
    }

    public func presentedTLS(of url: URL) async -> TLSPresentation {
        await presentationProbe?.presentedTLS(of: url) ?? .trusted
    }

    /// 沒有指紋用系統信任的共用 session;有指紋用那個指紋專屬的 session(不能釘選的平台不連,不降級)。
    private func sessionAndDelegate(for tlsPin: TLSKeyFingerprint?) throws -> (URLSession, (any TLSPinRejectionReporting)?) {
        guard let tlsPin else { return (session, nil) }
        guard let pinned = pinnedSessions?.session(for: tlsPin) else { throw HostServiceError.unreachable }
        return pinned
    }

    private func send(method: String, _ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        let (session, pinning) = try sessionAndDelegate(for: tlsPin)
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let bearerToken { request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.hostServiceError(error, status: nil, hostName: url.host(), tlsPinRejected: pinning?.didReject ?? false)
        }
        guard let http = response as? HTTPURLResponse else { throw HostServiceError.unexpectedResponse }
        if http.statusCode == 502 { throw HostServiceError.hostServiceNotRunning }
        return HostServiceHTTPResponse(
            status: http.statusCode, body: data, retryAfterSeconds: http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) })
    }

    /// 連線層錯誤換成使用者看得懂的種類。MagicDNS 名稱(`*.ts.net`)只在 tailnet 內解析得到，
    /// 所以查不到名稱是這支裝置不在 tailnet;查得到卻連不上是主機離線。
    /// `tlsPinRejected`:這次握手因為主機的 TLS 公鑰和釘住的不一樣而被擋下(取消握手的錯誤本身看不出原因)。
    static func hostServiceError(_ error: any Error, status: Int?, hostName: String?, tlsPinRejected: Bool = false) -> HostServiceError {
        if tlsPinRejected { return .tlsKeyChanged }
        if status == 502 { return .hostServiceNotRunning }
        // 升級請求拿到一般的 HTTP 回應(網頁、404):對方不是主機服務。401／403 是權杖的事，不在這裡判斷。
        if let status, (200..<500).contains(status), status != 101, status != 401, status != 403 { return .notHostService }
        guard let urlError = error as? URLError else { return .connectionLost }
        switch urlError.code {
        case .cannotFindHost, .dnsLookupFailed:
            return hostName.map(isMagicDNSName) == true ? .notOnTailnet : .hostNotFound
        case .notConnectedToInternet:
            return .notOnTailnet
        case .cannotConnectToHost, .timedOut, .secureConnectionFailed:
            return .unreachable
        default:
            return .connectionLost
        }
    }

    private static func isMagicDNSName(_ hostName: String) -> Bool {
        hostName.lowercased().hasSuffix(".ts.net")
    }
}

/// 釘選用的 session 提供者(purrdr.host ADR-0036):app 層以 `SecTrust` 實作信任判斷,可攜核心不 import Security。
public protocol TLSPinnedSessionProviding: Sendable {
    /// 這個指紋專屬的 session(它的 delegate 以指紋取代系統信任評估);這個平台做不到時回 `nil`,呼叫端不連線。
    func session(for pin: TLSKeyFingerprint) -> (URLSession, any TLSPinRejectionReporting)?
}

/// 探測主機出示的 TLS 憑證(purrdr.host ADR-0036):app 層以 `SecTrust` 實作,只握手、不送請求。
public protocol TLSPresentationProbing: Sendable {
    func presentedTLS(of url: URL) async -> TLSPresentation
}

/// 釘選 delegate 回報:最近一次握手是不是因為指紋不符被擋下(取消握手的錯誤本身看不出原因)。
public protocol TLSPinRejectionReporting: Sendable {
    var didReject: Bool { get }
}

/// 拒絕所有重新導向(#574):請求帶著 Bearer 權杖，跟隨導向會把權杖送到別的主機。拒絕時呼叫端拿到 3xx 回應本身。
/// 中繼的 WebSocket(`URLSessionRelayWire`)也用它(#1068)。
package final class RedirectRefusingDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    package func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// 只交出一次的 continuation(之後的回呼拿到 `nil`)。
private final class FirstCompletion: Sendable {
    private let continuation: Mutex<CheckedContinuation<Void, any Error>?>

    init(_ continuation: CheckedContinuation<Void, any Error>) {
        self.continuation = Mutex(continuation)
    }

    func take() -> CheckedContinuation<Void, any Error>? {
        continuation.withLock { $0.take() }
    }
}

/// `URLSessionWebSocketTask` 的包裝。task 本身可跨執行緒使用。
final class URLSessionWebSocket: WebSocketSession, Sendable {
    private let task: URLSessionWebSocketTask
    private let hostName: String?
    private let pinning: (any TLSPinRejectionReporting)?

    init(task: URLSessionWebSocketTask, hostName: String?, pinning: (any TLSPinRejectionReporting)? = nil) {
        self.task = task
        self.hostName = hostName
        self.pinning = pinning
    }

    private func transportError(_ error: any Error) -> HostServiceError {
        URLSessionHostServiceTransport.hostServiceError(error, status: status, hostName: hostName, tlsPinRejected: pinning?.didReject ?? false)
    }

    func send(_ text: String) async throws {
        do {
            try await task.send(.string(text))
        } catch {
            throw transportError(error)
        }
    }

    func receive() async throws -> WebSocketMessage {
        do {
            switch try await task.receive() {
            case .string(let text):
                return .text(text)
            case .data(let data):
                return .text(String(decoding: data, as: UTF8.self))
            @unknown default:
                throw HostServiceError.unexpectedResponse
            }
        } catch let error as HostServiceError {
            throw error
        } catch {
            let closeCode = task.closeCode.rawValue
            if closeCode != URLSessionWebSocketTask.CloseCode.invalid.rawValue { return .closed(code: closeCode) }
            throw transportError(error)
        }
    }

    func sendPing() async throws {
        // 連線關閉時 URLSession 也會以錯誤呼叫 handler,不會一直等。
        try await Self.completion { task.sendPing(pongReceiveHandler: $0) }
    }

    /// 等系統以 completion handler 回報完成(`nil` 是成功)。
    /// 連線中斷時 URLSession 可能回呼不只一次(例如 pong 與 connection abort):只採用第一次。
    static func completion(_ start: (@escaping @Sendable ((any Error)?) -> Void) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let waiting = FirstCompletion(continuation)
            start { error in
                guard let first = waiting.take() else { return }
                if let error {
                    first.resume(throwing: error)
                } else {
                    first.resume()
                }
            }
        }
    }

    func close() async {
        task.cancel(with: .normalClosure, reason: nil)
    }

    private var status: Int? { (task.response as? HTTPURLResponse)?.statusCode }
}
