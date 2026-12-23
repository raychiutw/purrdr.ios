import Foundation
import PurrdrCore

/// 在 WebSocket 傳輸外面計量(#353):每個文字訊息的 UTF-8 位元組算一次(送出的在交給傳輸層時算)(不含 WebSocket 與 TLS 的框架開銷、ping)。
struct MeteredWebSocketTransport: WebSocketConnecting {
    let base: any WebSocketConnecting
    let sink: TrafficSink

    func connect(to url: URL, bearerToken: String) async throws -> any WebSocketSession {
        MeteredWebSocketSession(base: try await base.connect(to: url, bearerToken: bearerToken), sink: sink)
    }

    func connect(to url: URL, bearerToken: String, tlsPin: TLSKeyFingerprint?) async throws -> any WebSocketSession {
        MeteredWebSocketSession(base: try await base.connect(to: url, bearerToken: bearerToken, tlsPin: tlsPin), sink: sink)
    }
}

/// 傳輸 seam 的計量:不論 adapter,都算 WebSocket 文字訊息的位元組。
struct MeteredHostServiceTransport: HostServiceTransport {
    let base: any HostServiceTransport
    let sink: TrafficSink

    func open(bearerToken: String) async throws -> any WebSocketSession {
        MeteredWebSocketSession(base: try await base.open(bearerToken: bearerToken), sink: sink)
    }

    func allowTailscaleCheckRetry() async {
        await base.allowTailscaleCheckRetry()
    }
}

private struct MeteredWebSocketSession: WebSocketSession {
    let base: any WebSocketSession
    let sink: TrafficSink

    func send(_ text: String) async throws {
        // 交給傳輸層的當下就算:`send` 的完成回呼可能比主機的回應更晚才回來(負載高時),等它返回才算會少算最後一則。
        // 送出失敗的訊息仍計入(連線層失敗時位元組多半已經離開);計量是估計,不是帳單。
        sink.record(.sent, text.utf8.count)
        try await base.send(text)
    }

    func receive() async throws -> WebSocketMessage {
        let message = try await base.receive()
        if case .text(let text) = message { sink.record(.received, text.utf8.count) }
        return message
    }

    func sendPing() async throws { try await base.sendPing() }
    func close() async { await base.close() }
}
