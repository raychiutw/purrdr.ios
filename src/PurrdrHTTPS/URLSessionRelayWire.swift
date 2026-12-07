import Foundation
import PurrdrCore

/// 以 `URLSessionWebSocketTask`(系統 TLS)連中繼服務的 WebSocket(#979):`Authorization: Bearer <憑證>`,只收送二進位訊息;
/// 中繼服務的控制通知(文字 JSON)原樣交給上層。連線被拒(401、409 `relay_device_limit`、429 額度用完)到第一次收送才知道。
public struct URLSessionRelayWireConnecting: RelayWireConnecting {
    public init() {}

    public func connect(to url: URL, ticket: String) async throws -> any RelayWireSession {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(ticket)", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral)
        let task = session.webSocketTask(with: request)
        // 與主機服務的 WebSocket 一致的訊息上限。
        task.maximumMessageSize = 64 << 20
        task.resume()
        return URLSessionRelayWire(task: task, session: session)
    }
}

final class URLSessionRelayWire: RelayWireSession, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let session: URLSession

    init(task: URLSessionWebSocketTask, session: URLSession) {
        self.task = task
        self.session = session
    }

    func send(_ data: Data) async throws {
        do { try await task.send(.data(data)) } catch { throw Self.map(response: task.response) }
    }

    func receive() async throws -> RelayWireMessage {
        do {
            switch try await task.receive() {
            case .data(let data): return .binary(data)
            case .string(let text): return .control(text)
            @unknown default: throw HostServiceError.unexpectedResponse
            }
        } catch {
            if task.closeCode != .invalid, task.closeCode != .noStatusReceived { return .closed(code: task.closeCode.rawValue) }
            throw Self.map(response: task.response)
        }
    }

    func sendPing() async throws {
        do { try await task.send(.string("ping")) } catch { throw Self.map(response: task.response) }
    }

    func close() async {
        task.cancel(with: .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }

    /// 升級被拒的 HTTP 狀態對應成中繼的明確錯誤(ADR-0019);其他當成連線中斷。
    private static func map(response: URLResponse?) -> any Error {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 429: RelayConnectionError.quotaExhausted
        case 409: RelayConnectionError.deviceLimit
        case 401: RelayConnectionError.pairingInvalid
        case 503: HostServiceError.unreachable
        default: HostServiceError.connectionLost
        }
    }
}
