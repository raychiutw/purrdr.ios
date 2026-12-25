import Foundation
import PurrdrCore
import Synchronization

/// 以 `URLSessionWebSocketTask`(系統 TLS)連中繼服務的 `/v1/app`(#979、purrdr.host#ADR-0032):header 帶 `Purrdr-Room` 與 `Purrdr-Relay-Key`
/// (金鑰不放網址、也不用 URLSession 自己管理的 `Authorization`),只收送二進位訊息;中繼服務的控制通知(文字 JSON)原樣交給上層。
/// 連線被拒(401 `relay_unauthorized`、409 `relay_device_limit`)到第一次收送才知道。
/// 升級請求帶金鑰,所以拒絕所有重新導向(#574 的做法,#1068)。
public struct URLSessionRelayWireConnecting: RelayWireConnecting {
    public init() {}

    public func connect(to url: URL, room: String, appKey: String) async throws -> any RelayWireSession {
        let request = Self.request(for: url, room: room, appKey: appKey)
        let session = Self.makeSession()
        let task = session.webSocketTask(with: request)
        // 與主機服務的 WebSocket 一致的訊息上限。
        task.maximumMessageSize = 64 << 20
        task.resume()
        return URLSessionRelayWire(task: task, session: session)
    }

    package static let roomHeader = "Purrdr-Room"
    package static let keyHeader = "Purrdr-Relay-Key"

    /// 升級請求:金鑰只放 header(網址會進中繼服務的請求紀錄),不用 URLSession 自己管理的 `Authorization`。
    package static func request(for base: URL, room: String, appKey: String) -> URLRequest {
        var request = URLRequest(url: appURL(for: base))
        request.setValue(room, forHTTPHeaderField: roomHeader)
        request.setValue(appKey, forHTTPHeaderField: keyHeader)
        return request
    }

    /// `wss://<網域>` 加上 app 的連線路徑。
    package static func appURL(for base: URL) -> URL { base.appending(path: "v1/app") }

    /// 連中繼服務用的 URLSession:不跟隨重新導向(憑證不能被帶到別的主機)。
    package static func makeSession() -> URLSession {
        URLSession(configuration: .ephemeral, delegate: RedirectRefusingDelegate(), delegateQueue: nil)
    }
}

final class URLSessionRelayWire: RelayWireSession, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let session: URLSession
    private let pongs = RelayPongWaiters()

    init(task: URLSessionWebSocketTask, session: URLSession) {
        self.task = task
        self.session = session
    }

    func send(_ data: Data) async throws {
        do { try await task.send(.data(data)) } catch { throw Self.map(response: task.response) }
    }

    func receive() async throws -> RelayWireMessage {
        while true {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await task.receive()
            } catch {
                if task.closeCode != .invalid, task.closeCode != .noStatusReceived {
                    pongs.fail(HostServiceError.connectionLost)
                    return .closed(code: task.closeCode.rawValue)
                }
                let failure = Self.map(response: task.response)
                pongs.fail(failure)
                throw failure
            }
            switch message {
            case .data(let data):
                return .binary(data)
            case .string(let text):
                // 協定 ping 的回覆(中繼自動回 `pong`):交給等待的心跳,不往上層傳。
                if text == RelayPongWaiters.pongText {
                    pongs.arrived()
                } else {
                    return .control(text)
                }
            @unknown default:
                throw HostServiceError.unexpectedResponse
            }
        }
    }

    /// 送協定 ping,收到 `pong` 才返回(`WebSocketSession.sendPing` 的契約);沒回應時由呼叫端的期限收掉。
    func sendPing() async throws {
        let ticket = pongs.expect()
        do {
            try await task.send(.string("ping"))
        } catch {
            throw Self.map(response: task.response)
        }
        try await pongs.wait(for: ticket)
    }

    func close() async {
        pongs.fail(HostServiceError.connectionLost)
        task.cancel(with: .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }

    private static func map(response: URLResponse?) -> any Error { RelayUpgradeFailure.error(for: response) }
}

/// 升級被拒的 HTTP 狀態對應成中繼的明確錯誤(purrdr.host#ADR-0032):401 金鑰不被接受、409 裝置已滿、503 連不上;
/// 其他狀態帶著狀態碼(`upgradeRejected`,進階資訊看得到);沒有 HTTP 回應(網路層失敗)才是一般的連線中斷。
package enum RelayUpgradeFailure {
    package static func error(for response: URLResponse?) -> any Error {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { return HostServiceError.connectionLost }
        switch status {
        case 409: return RelayConnectionError.deviceLimit
        case 401: return RelayConnectionError.pairingInvalid
        case 503: return HostServiceError.unreachable
        default: return RelayConnectionError.upgradeRejected(status: status)
        }
    }
}

/// 等 `pong` 的心跳:每次 `sendPing` 在送出之前先 `expect()` 取號(pong 早到也算),pong 到了就放行號碼不超過已收到數的等待;
/// 連線失敗或關閉時全部以錯誤結束;呼叫端取消時立刻結束。
package final class RelayPongWaiters: Sendable {
    package static let pongText = "pong"

    private struct State {
        var sent = 0
        var received = 0
        var waiting: [Int: CheckedContinuation<Void, any Error>] = [:]
        var cancelled: Set<Int> = []
        var failure: (any Error)?
    }

    private let state = Mutex(State())

    package init() {}

    /// 正在等 pong 的呼叫數(測試用:確認等待已登記)。
    package var waitingCount: Int { state.withLock { $0.waiting.count } }

    /// 登記一次 ping(在送出之前);回傳這次要等的號碼。
    package func expect() -> Int {
        state.withLock { state in
            state.sent += 1
            return state.sent
        }
    }

    /// 等這個號碼的 pong;連線失敗丟那個錯誤,取消丟 `CancellationError`。
    package func wait(for ticket: Int) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let immediate: Result<Void, any Error>? = state.withLock { state in
                    if let failure = state.failure { return .failure(failure) }
                    if state.cancelled.remove(ticket) != nil { return .failure(CancellationError()) }
                    if state.received >= ticket { return .success(()) }
                    state.waiting[ticket] = continuation
                    return nil
                }
                if let immediate { continuation.resume(with: immediate) }
            }
        } onCancel: {
            cancel(ticket)
        }
    }

    /// 收到一個 `pong`。
    package func arrived() {
        var ready: [CheckedContinuation<Void, any Error>] = []
        state.withLock { state in
            state.received += 1
            for ticket in Array(state.waiting.keys) where ticket <= state.received {
                if let continuation = state.waiting.removeValue(forKey: ticket) { ready.append(continuation) }
            }
        }
        for continuation in ready { continuation.resume() }
    }

    /// 連線失敗或關閉:等待中的全部以這個錯誤結束,之後的等待也立刻失敗。
    package func fail(_ error: any Error) {
        var all: [CheckedContinuation<Void, any Error>] = []
        state.withLock { state in
            if state.failure == nil { state.failure = error }
            all = Array(state.waiting.values)
            state.waiting = [:]
        }
        for continuation in all { continuation.resume(throwing: error) }
    }

    private func cancel(_ ticket: Int) {
        let continuation: CheckedContinuation<Void, any Error>? = state.withLock { state in
            if let waiting = state.waiting.removeValue(forKey: ticket) { return waiting }
            state.cancelled.insert(ticket)
            return nil
        }
        continuation?.resume(throwing: CancellationError())
    }
}
