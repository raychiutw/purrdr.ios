import Foundation
import PurrdrCore

/// 到主機服務的傳輸 seam(ADR-0018):帶裝置權杖開一條已完成 WebSocket 升級的訊息通道。
///
/// 上面的協定(`hello`、請求、串流、心跳、權杖被拒)由 `HTTPSHostConnection` 處理，與連線方式無關;
/// adapter 只決定位元組怎麼到主機服務:HTTPS(`WebSocketHostServiceTransport`)、SSH 橋接(`SSHBridgeHostServiceTransport`)。
public protocol HostServiceTransport: Sendable {
    func open(bearerToken: String) async throws -> any WebSocketSession

    /// 使用者明確重試(#831):取消過 Tailscale 重新驗證的傳輸,下一次 `open` 才再撥號。
    func allowTailscaleCheckRetry() async
}

extension HostServiceTransport {
    public func allowTailscaleCheckRetry() async {}
}

/// HTTPS adapter:經 WSS 連到主機服務的位址(Tailscale Serve)。
public struct WebSocketHostServiceTransport: HostServiceTransport {
    private let address: HostServiceAddress
    private let connecting: any WebSocketConnecting

    public init(address: HostServiceAddress, connecting: any WebSocketConnecting = URLSessionHostServiceTransport()) {
        self.address = address
        self.connecting = connecting
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        try await connecting.connect(to: address.webSocketURL, bearerToken: bearerToken, tlsPin: address.tlsPin)
    }
}

/// 開一條到主機服務的 WebSocket(WSS)。正式實作 `URLSessionHostServiceTransport`(系統 TLS、公共 CA,不 pin)。
public protocol WebSocketConnecting: Sendable {
    /// 帶 `Authorization: Bearer <裝置權杖>` 連到 `url`。握手失敗可能要到第一次收送才知道。
    func connect(to url: URL, bearerToken: String) async throws -> any WebSocketSession
    /// 同上,`tlsPin` 有值時 TLS 只認那把公鑰(purrdr.host ADR-0036)、不經系統 CA。
    func connect(to url: URL, bearerToken: String, tlsPin: TLSKeyFingerprint?) async throws -> any WebSocketSession
}

extension WebSocketConnecting {
    /// 不會釘選的連線器(測試替身):沒有指紋照舊連;有指紋就不連(不降級成系統 CA)。
    public func connect(to url: URL, bearerToken: String, tlsPin: TLSKeyFingerprint?) async throws -> any WebSocketSession {
        guard tlsPin == nil else { throw HostServiceError.unreachable }
        return try await connect(to: url, bearerToken: bearerToken)
    }
}

/// 一條 WebSocket。只用文字訊息(協定是 JSON)。
public protocol WebSocketSession: Sendable {
    func send(_ text: String) async throws
    /// 下一個訊息;主機服務關閉連線時回 `.closed`,連線層失敗丟 `HostServiceError`。
    func receive() async throws -> WebSocketMessage
    /// 送 WebSocket ping,收到 pong 才返回(心跳)。
    func sendPing() async throws
    func close() async
}

public enum WebSocketMessage: Sendable, Equatable {
    case text(String)
    /// 主機服務送了 close frame(`code` 讀不到時是 `nil`)。
    case closed(code: Int?)
}

/// 連線配對與撤銷用的 HTTPS 請求(`POST`,JSON 本文)。
public protocol HostServiceHTTPSending: Sendable {
    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse
    /// `GET`(新裝置查自己的核准狀態,`/v1/pair/status`)。
    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse
    /// 同上,`tlsPin` 有值時 TLS 只認那把公鑰(purrdr.host ADR-0036)、不經系統 CA。
    func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse
    func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse
}

extension HostServiceHTTPSending {
    /// 不會釘選的傳送器(測試替身):沒有指紋照舊送;有指紋就不送(不降級成系統 CA)。
    public func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        guard tlsPin == nil else { throw HostServiceError.unreachable }
        return try await post(url, bearerToken: bearerToken, body: body)
    }

    public func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        guard tlsPin == nil else { throw HostServiceError.unreachable }
        return try await get(url, bearerToken: bearerToken)
    }
}

public struct HostServiceHTTPResponse: Sendable, Equatable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}
