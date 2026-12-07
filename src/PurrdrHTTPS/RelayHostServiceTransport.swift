import Foundation
import PurrdrCore

// 中繼模式的傳輸 adapter(#979;purrdr.server ADR-0018／0019、purrdr.host ADR-0027)。
// 對上仍是 `HostServiceTransport`:`HTTPSHostConnection` 與主機服務協定完全不知道中間隔了中繼服務。
// 兩個對外的縫(seam),測試以假的中繼換掉,不連網路:
// - `RelayTicketProviding`:向後台領 2 分鐘的中繼憑證(每次連線領一次);
// - `RelayWireConnecting`:以憑證連上中繼服務的 WebSocket(只收送二進位訊息與中繼的文字通知)。

/// 向後台領中繼憑證(`POST /v1/members/me/relay-tickets`)。憑證內容不進 log。
public protocol RelayTicketProviding: Sendable {
    func ticket() async throws -> String
}

/// 中繼服務 WebSocket 上收到的東西。
public enum RelayWireMessage: Sendable, Equatable {
    /// 主機的資料(中繼已拿掉連線 id 前綴):握手的明文協商與之後的密文。
    case binary(Data)
    /// 中繼服務的控制通知(JSON 文字):`{"type":"peer","state":"up"|"down"}`、`{"type":"dropped","reason":"host_offline"}`。
    case control(String)
    /// 中繼服務關閉連線(帶 close code,例如額度用完 4429)。
    case closed(code: Int?)
}

/// 一條連上中繼服務的 WebSocket。
public protocol RelayWireSession: Sendable {
    func send(_ data: Data) async throws
    func receive() async throws -> RelayWireMessage
    /// 協定 ping(文字 `ping`,中繼自動回 `pong`,不計費)。
    func sendPing() async throws
    /// 主動關閉:中繼服務才會送 `down` 給主機、釋放 3 個名額之一。
    func close() async
}

public protocol RelayWireConnecting: Sendable {
    func connect(to url: URL, ticket: String) async throws -> any RelayWireSession
}

/// 中繼模式的傳輸。`hostPublicKey` 是 app 配對時釘住的主機身分(X25519,32 bytes);不符的主機握手必然失敗。
public struct RelayHostServiceTransport: HostServiceTransport {
    private let relayURL: URL
    private let hostPublicKey: Data
    private let tickets: any RelayTicketProviding
    private let connecting: any RelayWireConnecting
    private let handshakeTimeout: Duration

    public init(
        relayURL: URL, hostPublicKey: Data, tickets: any RelayTicketProviding, connecting: any RelayWireConnecting,
        handshakeTimeout: Duration = .seconds(30)
    ) {
        self.relayURL = relayURL
        self.hostPublicKey = hostPublicKey
        self.tickets = tickets
        self.connecting = connecting
        self.handshakeTimeout = handshakeTimeout
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        let ticket = try await tickets.ticket()
        let wire = try await connecting.connect(to: relayURL, ticket: ticket)
        do {
            let channel = try await withThrowingTaskGroup(of: RelaySecureChannel.self) { group in
                group.addTask { try await Self.handshake(over: wire, hostPublicKey: hostPublicKey) }
                group.addTask {
                    try await Task.sleep(for: handshakeTimeout)
                    throw HostServiceError.unreachable
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
            let session = RelayChannelSession(wire: wire, channel: channel)
            // 握手後第一個加密訊息一定是裝置權杖(ADR-0027)。
            try await session.sendFirst(.auth(bearerToken))
            return session
        } catch {
            // 握手失敗、relay_device_limit、relay_overloaded 都要主動關閉,中繼才會釋放名額。
            await wire.close()
            throw Self.hostServiceError(for: error)
        }
    }

    static func hostServiceError(for error: any Error) -> any Error {
        switch error as? RelayHandshakeError {
        case .deviceLimit: RelayConnectionError.deviceLimit
        case .overloaded: RelayConnectionError.overloaded
        case .unsupportedSuite: RelayConnectionError.unsupportedSuite
        case .some: RelayConnectionError.handshakeFailed
        case .none: error
        }
    }

    /// 明文協商三步加 Noise 兩則,回加密通道。
    private static func handshake(over wire: any RelayWireSession, hostPublicKey: Data) async throws -> RelaySecureChannel {
        var handshake = try RelayHandshake()
        try await wire.send(Data(handshake.hello.utf8))
        let reply = try await nextBinary(from: wire)
        if let failure = RelayHandshake.plaintextError(in: reply) { throw failure }
        let message1 = try handshake.receive(reply: String(decoding: reply, as: UTF8.self), hostPublicKey: hostPublicKey)
        try await wire.send(message1)
        let message2 = try await nextBinary(from: wire)
        // 主機在第二步之前拒絕時回的是明文錯誤,不是 Noise 訊息。
        if let failure = RelayHandshake.plaintextError(in: message2) { throw failure }
        return try handshake.finish(message2: message2)
    }

    /// 下一則二進位資料;中繼的通知略過(主機不在線時 `dropped` 代表等不到回覆)。
    static func nextBinary(from wire: any RelayWireSession) async throws -> Data {
        while true {
            switch try await wire.receive() {
            case .binary(let data): return data
            case .control(let text):
                if text.contains("\"dropped\"") || text.contains("\"down\"") { throw HostServiceError.unreachable }
            case .closed(let code): throw RelayConnectionError.closed(code: code)
            }
        }
    }
}

/// 中繼模式特有的連線失敗(診斷與重連策略用;畫面文字由上層決定)。
public enum RelayConnectionError: Error, Equatable, Sendable {
    /// 這台主機已有 3 支 app 在連線(#980 的畫面處理)。
    case deviceLimit
    /// 主機處理不及丟掉這條連線;要重連重新握手。
    case overloaded
    case unsupportedSuite
    case handshakeFailed
    /// 今日額度用完(後台 `relay_quota_exhausted`、中繼服務 429;UTC 0:00 恢復,#980 的畫面處理)。
    case quotaExhausted
    /// 會員沒有開通中繼模式(`relay_not_enabled`)。
    case notEnabled
    /// 配對金鑰不認得或已撤銷(`relay_pairing_invalid`):要重新啟用。
    case pairingInvalid
    /// 中繼服務關閉連線(4429 是今日額度用完,#980)。
    case closed(code: Int?)

    public var requiresAppUpdate: Bool { self == .unsupportedSuite }
}

/// 握手完成後的一條連線,對上是文字訊息的 `WebSocketSession`。加解密狀態集中在 actor 裡。
actor RelayChannelSession: WebSocketSession {
    private let wire: any RelayWireSession
    private var channel: RelaySecureChannel

    init(wire: any RelayWireSession, channel: RelaySecureChannel) {
        self.wire = wire
        self.channel = channel
    }

    func sendFirst(_ frame: RelayFrame) async throws { try await transmit(frame) }

    private func transmit(_ frame: RelayFrame) async throws {
        for ciphertext in try channel.seal(frame) { try await wire.send(ciphertext) }
    }

    func send(_ text: String) async throws {
        do { try await transmit(.text(text)) } catch { throw HostServiceError.connectionLost }
    }

    func receive() async throws -> WebSocketMessage {
        while true {
            let message: RelayWireMessage
            do { message = try await wire.receive() } catch { throw HostServiceError.connectionLost }
            switch message {
            case .closed(let code): return .closed(code: code)
            case .control(let text):
                // 主機離線:這條連線等不到任何東西,當成斷線讓上層退避重連。
                if text.contains("\"peer\"") && text.contains("\"down\"") {
                    await wire.close()
                    return .closed(code: nil)
                }
            case .binary(let data):
                let frame: RelayFrame?
                do { frame = try channel.open(data) } catch {
                    // 解不開:可能是主機的明文錯誤(`relay_overloaded`),或通道壞了。都要主動關閉 WebSocket。
                    await wire.close()
                    if let plain = RelayHandshake.plaintextError(in: data) {
                        throw RelayHostServiceTransport.hostServiceError(for: plain)
                    }
                    throw HostServiceError.connectionLost
                }
                switch frame {
                case .text(let text): return .text(text)
                case .ping: try? await transmit(.pong)
                case .pong, .auth, .none: break
                case .close(let code, _):
                    await wire.close()
                    return .closed(code: Int(code))
                }
            }
        }
    }

    func sendPing() async throws {
        do { try await wire.sendPing() } catch { throw HostServiceError.connectionLost }
    }

    func close() async {
        try? await transmit(.close(code: 1000, reason: ""))
        await wire.close()
    }
}
