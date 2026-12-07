import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PurrdrCore
import Synchronization

/// 以 `URLSession` 連主機服務:TLS 由系統處理，信任系統的公共 CA(Tailscale 代申請的 Let's Encrypt 憑證),不做 pinning。
///
/// 非 Apple 平台經 FoundationNetworking(libcurl)。
public struct URLSessionHostServiceTransport: WebSocketConnecting, HostServiceHTTPSending {
    private let session: URLSession
    /// 握手與一般 HTTPS 請求的逾時。
    private let timeout: TimeInterval

    public init(timeout: TimeInterval = 15) {
        session = URLSession(configuration: .ephemeral, delegate: RedirectRefusingDelegate(), delegateQueue: nil)
        self.timeout = timeout
    }

    public func connect(to url: URL, bearerToken: String) async throws -> any WebSocketSession {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        let task = session.webSocketTask(with: request)
        // 預設上限 1 MiB;對話紀錄的視窗(300 行)可能更大。
        task.maximumMessageSize = 64 << 20
        task.resume()
        return URLSessionWebSocket(task: task, hostName: url.host())
    }

    public func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        try await send(method: "GET", url, bearerToken: bearerToken, body: nil)
    }

    public func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        try await send(method: "POST", url, bearerToken: bearerToken, body: body)
    }

    private func send(method: String, _ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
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
            throw Self.hostServiceError(error, status: nil, hostName: url.host())
        }
        guard let http = response as? HTTPURLResponse else { throw HostServiceError.unexpectedResponse }
        if http.statusCode == 502 { throw HostServiceError.hostServiceNotRunning }
        return HostServiceHTTPResponse(status: http.statusCode, body: data)
    }

    /// 連線層錯誤換成使用者看得懂的種類。MagicDNS 名稱(`*.ts.net`)只在 tailnet 內解析得到，
    /// 所以查不到名稱是這支裝置不在 tailnet;查得到卻連不上是主機離線。
    static func hostServiceError(_ error: any Error, status: Int?, hostName: String?) -> HostServiceError {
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

    init(task: URLSessionWebSocketTask, hostName: String?) {
        self.task = task
        self.hostName = hostName
    }

    func send(_ text: String) async throws {
        do {
            try await task.send(.string(text))
        } catch {
            throw URLSessionHostServiceTransport.hostServiceError(error, status: status, hostName: hostName)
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
            throw URLSessionHostServiceTransport.hostServiceError(error, status: status, hostName: hostName)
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
