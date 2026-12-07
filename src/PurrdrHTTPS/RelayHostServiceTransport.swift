import Foundation
import PurrdrCore

// 中繼模式的傳輸 adapter(#979;purrdr.server ADR-0018／0019、purrdr.host ADR-0027)。
// 對上仍是 `HostServiceTransport`:`HTTPSHostConnection` 與主機服務協定完全不知道中間隔了中繼服務。
// 兩個對外的縫(seam),測試以假的中繼換掉,不連網路:
// - `RelayTicketProviding`:向後台領 2 分鐘的中繼憑證(每次連線領一次);
// - `RelayWireConnecting`:以憑證連上中繼服務的 WebSocket(只收送二進位訊息與中繼的文字通知)。

/// 向後台領中繼憑證(`POST /v1/members/me/relay-tickets`)。憑證內容不進 log。
/// 回的 `relayURL` 是後台下發的中繼網址(#1047),直接當連線網址。
public protocol RelayTicketProviding: Sendable {
    func ticket() async throws -> RelayTicketGrant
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

/// 中繼模式的傳輸。中繼服務網址不內建:每次連線領憑證時由後台下發(`relayUrl`,#1047),沒有就 `RelayEndpointError.notProvisioned`。
/// `hostPublicKey` 是 app 配對時釘住的主機身分(X25519,32 bytes);不符的主機握手必然失敗。
public struct RelayHostServiceTransport: HostServiceTransport {
    private let hostPublicKey: Data
    private let tickets: any RelayTicketProviding
    private let connecting: any RelayWireConnecting
    private let handshakeTimeout: Duration
    private let replay: RelayReplaySettings
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: Sleep

    /// - Parameters:
    ///   - replay: 斷線補送的重送緩衝上限(預設與主機端一致:2 MiB、256 則、保留 30 秒)。
    ///   - now: 緩衝與重連期限的時鐘;`sleep` 是重連的等待(測試注入)。
    public init(
        hostPublicKey: Data, tickets: any RelayTicketProviding, connecting: any RelayWireConnecting,
        handshakeTimeout: Duration = .seconds(30), replay: RelayReplaySettings = RelayReplaySettings(),
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }, sleep: @escaping Sleep = Sleeping.task
    ) {
        self.replay = replay
        self.now = now
        self.sleep = sleep
        self.hostPublicKey = hostPublicKey
        self.tickets = tickets
        self.connecting = connecting
        self.handshakeTimeout = handshakeTimeout
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        let sessionID = RelaySessionID.random()
        let first = try await establish(bearerToken: bearerToken, request: RelayResumeRequest(sessionID: sessionID, lastReceivedSeq: 0))
        // 之後被中繼服務回收時,以同一個 session id 重連、接回(#982):上層看到的仍是同一條連線。
        return RelayResumableSession(
            first: first, sessionID: sessionID, settings: replay, now: now, sleep: sleep,
            plaintextError: { data in RelayHandshake.plaintextError(in: data).map { Self.hostServiceError(for: $0) } },
            reestablish: { request in try await self.establish(bearerToken: bearerToken, request: request) })
    }

    /// 領憑證、連中繼服務、握手、送裝置權杖與接回請求、等接回回覆。整段受握手逾時限制。
    private func establish(bearerToken: String, request: RelayResumeRequest) async throws -> RelayEstablishedLink {
        let grant = try await tickets.ticket()
        guard let relayURL = grant.relayURL else { throw RelayEndpointError.notProvisioned }
        let wire = try await connecting.connect(to: relayURL, ticket: grant.ticket)
        do {
            return try await withThrowingTaskGroup(of: RelayEstablishedLink.self) { group in
                group.addTask { try await Self.negotiate(over: wire, hostPublicKey: hostPublicKey, token: bearerToken, request: request) }
                group.addTask {
                    try await Task.sleep(for: handshakeTimeout)
                    throw HostServiceError.unreachable
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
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

    /// 握手之後:第一個加密訊息是裝置權杖(ADR-0027),緊接著接回請求,再等主機的接回回覆(ADR-0029)。
    private static func negotiate(
        over wire: any RelayWireSession, hostPublicKey: Data, token: String, request: RelayResumeRequest
    ) async throws -> RelayEstablishedLink {
        var channel = try await handshake(over: wire, hostPublicKey: hostPublicKey)
        for frame in [RelayFrame.auth(token), .resumeRequest(request)] {
            for ciphertext in try channel.seal(frame) { try await wire.send(ciphertext) }
        }
        while true {
            let data = try await nextBinary(from: wire)
            let frame: RelayFrame?
            do { frame = try channel.open(data) } catch {
                // 解不開:可能是主機的明文錯誤(`relay_overloaded`),或通道壞了。
                if let plain = RelayHandshake.plaintextError(in: data) { throw plain }
                throw HostServiceError.connectionLost
            }
            switch frame {
            case .resumeReply(.accepted(let resumed, let last)):
                return RelayEstablishedLink(wire: wire, channel: channel, resumed: resumed, peerLastReceived: last)
            case .resumeReply(.rejected(let code)):
                throw code == "relay_unsupported_version" ? RelayConnectionError.unsupportedResumeVersion : RelayConnectionError.handshakeFailed
            case .close: throw HostServiceError.connectionLost
            case .ping:
                for ciphertext in try channel.seal(.pong) { try await wire.send(ciphertext) }
            default: break
            }
        }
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
    /// 主機不認得 app 的接回協定版本(`relay_unsupported_version`):app 太舊或太新,不重試。
    case unsupportedResumeVersion
    case handshakeFailed
    /// 今日額度用完(後台 `relay_quota_exhausted`、中繼服務 429;UTC 0:00 恢復,#980 的畫面處理)。
    case quotaExhausted
    /// 會員沒有開通中繼模式(`relay_not_enabled`)。
    case notEnabled
    /// 配對金鑰不認得或已撤銷(`relay_pairing_invalid`):要重新啟用。
    case pairingInvalid
    /// 中繼服務關閉連線(4429 是今日額度用完,#980)。
    case closed(code: Int?)

    public var requiresAppUpdate: Bool { self == .unsupportedSuite || self == .unsupportedResumeVersion }
}
