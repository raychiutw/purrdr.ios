import Foundation
import PurrdrCore

// 純中繼配對的連線端(#1044、purrdr.host ADR-0030):掃到帶中繼欄位的 QR 後,只靠中繼完成配對。
// 流程: 領憑證 → 連中繼 → 握手(第 2 步取得主機公鑰並核對 QR 指紋)→ 第一個加密訊息是種類 11 配對請求 → 讀種類 12 狀態直到結束。
// 這條連線**沒有接回**:掉線(或待核准期間斷線,權杖就遺失)要用新的配對碼重來,所以這裡不送種類 5 與 6,也不重連。
// 不碰裝置權杖的儲存:`approved` 帶的權杖由呼叫端(#1045)存進 `DeviceTokenStore` 後,再以種類 5 的一般流程連線。

public enum RelayPairingError: Error, Equatable, Sendable {
    /// 會員沒有被營運者開通中繼模式:不能純中繼配對。
    case relayNotEnabled
    /// QR 沒有中繼欄位(手動輸入的短碼同理):退回既有的 HTTPS 或 SSH 配對。
    case invitationLacksRelay
    /// 主機明文回覆的 `host_public_key` 的 SHA-256 不等於 QR 的指紋:中止,不送 Noise 第一則、不送配對請求。
    case hostFingerprintMismatch
    /// 主機的明文回覆沒有 `host_public_key`:無法開始握手。
    case hostPublicKeyMissing
    /// `host_public_key` 不是 64 位小寫 hex。
    case hostPublicKeyInvalid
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
    private let deadlineSleep: Sleep

    public init(
        tickets: @escaping Tickets, connecting: any RelayWireConnecting, handshakeTimeout: Duration = .seconds(30),
        deadlineSleep: @escaping Sleep = Sleeping.task
    ) {
        self.deadlineSleep = deadlineSleep
        self.tickets = tickets
        self.connecting = connecting
        self.handshakeTimeout = handshakeTimeout
    }

    /// 開始配對,回傳狀態串流:依序收到 `pending`(可重複)到一個結束狀態(`approved`、`denied`、`expired`、`failed`)後正常結束;
    /// 連線問題以錯誤結束。取消(串流被放掉)會主動關閉中繼連線,中繼才會釋放名額。
    ///
    /// - Parameters:
    ///   - member: 目前的會員;`relayMode` 不是 true 時不連線。
    ///   - onHostPublicKey: 握手核對指紋通過後呼叫一次,交出主機的 Noise 公鑰(32 bytes);呼叫端核准後要存成中繼主機的身分釘選(#1045)。
    public func pair(
        invitation: RelayPairingInvitation, deviceName: String, member: Member?,
        onHostPublicKey: (@Sendable (Data) -> Void)? = nil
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
        let request = RelayPairingRequest(pairingCode: invitation.pairingCode, deviceName: deviceName)
        let source = tickets(relay.keyHash)
        let task = Task {
            do {
                try await run(
                    request: request, fingerprint: relay.hostFingerprint, tickets: source, continuation: continuation,
                    onHostPublicKey: onHostPublicKey)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    private func run(
        request: RelayPairingRequest, fingerprint: String, tickets: any RelayTicketProviding,
        continuation: AsyncThrowingStream<RelayPairingStatus, any Error>.Continuation,
        onHostPublicKey: (@Sendable (Data) -> Void)?
    ) async throws {
        let attempt = RelayEstablishAttempt()
        let connecting = self.connecting
        let timeout = handshakeTimeout
        let deadlineSleep = self.deadlineSleep
        do {
            // 取消時主動關閉 wire:URLSession 的 receive 不理會取消,只有關閉才會讓卡住的讀取返回(#1068)。
            try await withTaskCancellationHandler {
                let channel = try await Self.establish(
                    attempt: attempt, tickets: tickets, connecting: connecting, fingerprint: fingerprint, request: request,
                    timeout: timeout, sleep: deadlineSleep, onHostPublicKey: onHostPublicKey)
                guard let wire = attempt.currentWire else { throw CancellationError() }
                try await Self.readStatuses(wire: wire, channel: channel, continuation: continuation)
            } onCancel: {
                Task { if let wire = attempt.abandon() { await wire.close() } }
            }
            // 結束狀態之後主動關閉,中繼才會釋放名額。
            if let wire = attempt.abandon() { await wire.close() }
        } catch {
            // 握手失敗、逾時、取消、名額已滿都要主動關閉,中繼才會釋放名額。
            if let wire = attempt.abandon() { await wire.close() }
            throw RelayHostServiceTransport.hostServiceError(for: error)
        }
    }

    /// 領憑證、連中繼、握手,再送種類 11。整段受握手逾時限制;到期立刻返回,不等卡住的 receive 配合取消(`HostCommandDeadline.run`)。
    private static func establish(
        attempt: RelayEstablishAttempt, tickets: any RelayTicketProviding, connecting: any RelayWireConnecting, fingerprint: String,
        request: RelayPairingRequest, timeout: Duration, sleep: @escaping Sleep, onHostPublicKey: (@Sendable (Data) -> Void)?
    ) async throws -> RelaySecureChannel {
        try await HostCommandDeadline.run(timeout, sleep: sleep) { () async throws -> RelaySecureChannel in
            let grant = try await tickets.ticket()
            guard let url = grant.relayURL else { throw RelayEndpointError.notProvisioned }
            let wire = try await connecting.connect(to: url, ticket: grant.ticket)
            guard attempt.attach(wire) else {
                await wire.close()
                throw CancellationError()
            }
            let established = try await handshake(over: wire, fingerprint: fingerprint)
            var channel = established.channel
            onHostPublicKey?(established.hostPublicKey)
            let sealed = try channel.sealPlaintext(RelayPairingCodec.encode(request))
            try await wire.send(sealed)
            return channel
        }
    }

    /// 明文協商三步加 Noise 兩則;主機公鑰取自第 2 步的 `host_public_key`,先以 QR 指紋核對(`RelayPairingHandshake.swift`)。
    private static func handshake(
        over wire: any RelayWireSession, fingerprint: String
    ) async throws -> (channel: RelaySecureChannel, hostPublicKey: Data) {
        var handshake = try RelayHandshake()
        try await wire.send(Data(handshake.hello.utf8))
        let reply = try await RelayHostServiceTransport.nextBinary(from: wire)
        if let failure = RelayHandshake.plaintextError(in: reply) { throw failure }
        let replyText = String(decoding: reply, as: UTF8.self)
        let message1 = try handshake.receive(reply: replyText, expectedHostFingerprint: fingerprint)
        // 指紋已核對通過,回覆裡一定有合格的公鑰。
        let hostKey = RelayHandshake.hostPublicKey(inReply: replyText) ?? Data()
        try await wire.send(message1)
        let message2 = try await RelayHostServiceTransport.nextBinary(from: wire)
        if let failure = RelayHandshake.plaintextError(in: message2) { throw failure }
        return (try handshake.finish(message2: message2), hostKey)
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
