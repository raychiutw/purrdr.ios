import Foundation
import PurrdrCore

// 純中繼配對的連線端(#1044、purrdr.host ADR-0030):掃到帶中繼欄位的 QR 後,只靠中繼完成配對。
// 流程:核對主機指紋 → 領憑證 → 連中繼 → 握手 → 第一個加密訊息是種類 11 配對請求 → 讀種類 12 狀態直到結束。
// 這條連線**沒有接回**:掉線(或待核准期間斷線,權杖就遺失)要用新的配對碼重來,所以這裡不送種類 5 與 6,也不重連。
// 不碰裝置權杖的儲存:`approved` 帶的權杖由呼叫端(#1045)存進 `DeviceTokenStore` 後,再以種類 5 的一般流程連線。

public enum RelayPairingError: Error, Equatable, Sendable {
    /// 會員沒有被營運者開通中繼模式:不能純中繼配對。
    case relayNotEnabled
    /// QR 沒有中繼欄位(手動輸入的短碼同理):退回既有的 HTTPS 或 SSH 配對。
    case invitationLacksRelay
    /// 主機公鑰的 SHA-256 不等於 QR 的指紋:不連線、不送配對請求。
    case hostFingerprintMismatch
    /// 連線在拿到結束狀態之前中斷;要用新的配對碼重來。
    case connectionLost
    /// 主機送了這條連線上不該出現的訊息,或內容看不懂。
    case unexpectedMessage
}

public struct RelayPairingClient: Sendable {
    /// 依 QR 的 `relay_key_hash` 取得領憑證的來源(正式是 `MemberRelayTickets`,測試是假的)。
    public typealias Tickets = @Sendable (_ keyHash: String) -> any RelayTicketProviding

    private let tickets: Tickets
    private let connecting: any RelayWireConnecting
    private let handshakeTimeout: Duration

    public init(tickets: @escaping Tickets, connecting: any RelayWireConnecting, handshakeTimeout: Duration = .seconds(30)) {
        self.tickets = tickets
        self.connecting = connecting
        self.handshakeTimeout = handshakeTimeout
    }

    /// 開始配對,回傳狀態串流:依序收到 `pending`(可重複)到一個結束狀態(`approved`、`denied`、`expired`、`failed`)後正常結束;
    /// 連線問題以錯誤結束。取消(串流被放掉)會主動關閉中繼連線,中繼才會釋放名額。
    ///
    /// - Parameters:
    ///   - hostPublicKey: 主機 Noise 靜態公鑰(32 bytes)。**握手前**先核對它的 SHA-256 等於 QR 的 `host_fingerprint`。
    ///   - member: 目前的會員;`relayMode` 不是 true 時不連線。
    public func pair(
        invitation: RelayPairingInvitation, hostPublicKey: Data, deviceName: String, member: Member?
    ) -> AsyncThrowingStream<RelayPairingStatus, any Error> {
        let (stream, continuation) = AsyncThrowingStream<RelayPairingStatus, any Error>.makeStream()
        guard RelayModeAvailability.isAvailable(for: member) else {
            continuation.finish(throwing: RelayPairingError.relayNotEnabled)
            return stream
        }
        guard let relay = invitation.relay else {
            continuation.finish(throwing: RelayPairingError.invitationLacksRelay)
            return stream
        }
        guard RelayPairingInvitation.fingerprint(ofHostPublicKey: hostPublicKey) == relay.hostFingerprint else {
            continuation.finish(throwing: RelayPairingError.hostFingerprintMismatch)
            return stream
        }
        let request = RelayPairingRequest(pairingCode: invitation.pairingCode, deviceName: deviceName)
        let source = tickets(relay.keyHash)
        let task = Task {
            do {
                try await run(request: request, hostPublicKey: hostPublicKey, tickets: source, continuation: continuation)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    private func run(
        request: RelayPairingRequest, hostPublicKey: Data, tickets: any RelayTicketProviding,
        continuation: AsyncThrowingStream<RelayPairingStatus, any Error>.Continuation
    ) async throws {
        let grant = try await tickets.ticket()
        guard let url = grant.relayURL else { throw RelayEndpointError.notProvisioned }
        let wire = try await connecting.connect(to: url, ticket: grant.ticket)
        let channel: RelaySecureChannel
        do {
            channel = try await Self.establish(wire: wire, hostPublicKey: hostPublicKey, request: request, timeout: handshakeTimeout)
        } catch {
            // 握手失敗、名額已滿都要主動關閉,中繼才會釋放名額。
            await wire.close()
            throw RelayHostServiceTransport.hostServiceError(for: error)
        }
        do {
            try await Self.readStatuses(wire: wire, channel: channel, continuation: continuation)
            await wire.close()
        } catch {
            await wire.close()
            throw error
        }
    }

    /// 握手,再送種類 11。整段受握手逾時限制。
    private static func establish(
        wire: any RelayWireSession, hostPublicKey: Data, request: RelayPairingRequest, timeout: Duration
    ) async throws -> RelaySecureChannel {
        try await withThrowingTaskGroup(of: RelaySecureChannel.self) { group in
            group.addTask {
                var channel = try await handshake(over: wire, hostPublicKey: hostPublicKey)
                let sealed = try channel.sealPlaintext(RelayPairingCodec.encode(request))
                try await wire.send(sealed)
                return channel
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw HostServiceError.unreachable
            }
            defer { group.cancelAll() }
            guard let channel = try await group.next() else { throw HostServiceError.unreachable }
            return channel
        }
    }

    /// 明文協商三步加 Noise 兩則(與 `RelayHostServiceTransport` 相同的握手)。
    private static func handshake(over wire: any RelayWireSession, hostPublicKey: Data) async throws -> RelaySecureChannel {
        var handshake = try RelayHandshake()
        try await wire.send(Data(handshake.hello.utf8))
        let reply = try await RelayHostServiceTransport.nextBinary(from: wire)
        if let failure = RelayHandshake.plaintextError(in: reply) { throw failure }
        let message1 = try handshake.receive(reply: String(decoding: reply, as: UTF8.self), hostPublicKey: hostPublicKey)
        try await wire.send(message1)
        let message2 = try await RelayHostServiceTransport.nextBinary(from: wire)
        if let failure = RelayHandshake.plaintextError(in: message2) { throw failure }
        return try handshake.finish(message2: message2)
    }

    /// 讀種類 12 直到結束狀態;ping 回 pong,close 或連線中斷(在結束狀態之前)是 `connectionLost`。
    private static func readStatuses(
        wire: any RelayWireSession, channel: RelaySecureChannel,
        continuation: AsyncThrowingStream<RelayPairingStatus, any Error>.Continuation
    ) async throws {
        var channel = channel
        while true {
            let data: Data
            do { data = try await RelayHostServiceTransport.nextBinary(from: wire) } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw RelayPairingError.connectionLost
            }
            let plaintext: Data
            do { plaintext = try channel.openPlaintext(data) } catch {
                // 解不開:可能是主機的明文錯誤(如 `relay_overloaded`),或通道壞了。
                if let plain = RelayHandshake.plaintextError(in: data) { throw RelayHostServiceTransport.hostServiceError(for: plain) }
                throw RelayPairingError.connectionLost
            }
            guard let kind = plaintext.first else { throw RelayPairingError.unexpectedMessage }
            switch kind {
            case RelayPairingCodec.statusKind:
                guard let status = try? RelayPairingCodec.decodeStatus(plaintext) else { throw RelayPairingError.unexpectedMessage }
                continuation.yield(status)
                if status.isTerminal { return }
            case RelayFrame.Kind.ping:
                try await wire.send(try channel.sealPlaintext(Data([RelayFrame.Kind.pong])))
            case RelayFrame.Kind.pong:
                break
            case RelayFrame.Kind.close:
                throw RelayPairingError.connectionLost
            default:
                throw RelayPairingError.unexpectedMessage
            }
        }
    }
}
