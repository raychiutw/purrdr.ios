import Crypto
import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

/// 假的中繼(#979):行程內、不連網路,同時扮演「後台發憑證」、「中繼服務」與「主機的握手層」。
///
/// 主機這一端是獨立照 ADR-0027 寫的響應端(不重用 app 的發起端程式碼,只共用 Noise 原語),
/// 握手完成後把解密的文字轉給真的 `FakeHostService`(經 WebSocket),回覆再加密送回。
/// 記錄 app 做了什麼(領了幾次憑證、第一個加密訊息的內容、有沒有主動關閉),測試以這些記錄守門。
final class FakeRelay: RelayTicketProviding, RelayWireConnecting, Sendable {
    /// 這次連線的行為(測試用)。
    enum Behavior: Sendable, Equatable {
        case normal
        /// 收到 hello 先回明文錯誤碼(`relay_device_limit` 等),不進握手。
        case rejectHello(code: String)
        /// 回覆時把選定的 suite 換掉(模擬降級)。
        case unsupportedSuite
        /// 握手完成、收到權杖後,主機丟一則明文 `relay_overloaded`(模擬待處理資料塞滿)。
        case overloadedAfterAuth
        /// 主機收到第一個握手訊息後什麼都不回(握手逾時)。
        case silent
    }

    struct Log: Sendable, Equatable {
        var ticketsIssued = 0
        var connections = 0
        var tickets: [String] = []
        /// 主機解開的第一個加密訊息(裝置權杖);沒握手成功就是 `nil`。
        var firstEncryptedFrame: RelayFrame?
        /// app 主動關閉 WebSocket 的次數。
        var closedByApp = 0
        var helloSeen: String?
    }

    let hostStaticSecret: Data
    var hostPublicKey: Data {
        // 固定的種子衍生的 X25519 金鑰。
        (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hostStaticSecret).publicKey.rawRepresentation) ?? Data()
    }
    private let service: FakeHostService?
    private let state = Mutex(State())

    struct State {
        var behaviors: [Behavior] = []
        var log = Log()
        var ticketFailure: (any Error)?
    }

    init(hostStaticSecret: Data = Data(repeating: 0x42, count: 32), service: FakeHostService? = nil) {
        self.hostStaticSecret = hostStaticSecret
        self.service = service
    }

    var log: Log { state.withLock { $0.log } }

    /// 下一條連線的行為(依序取用,沒有就是 `normal`)。
    func enqueue(_ behavior: Behavior) { state.withLock { $0.behaviors.append(behavior) } }
    /// 領憑證失敗(例如額度用完)。
    func failTickets(with error: (any Error)?) { state.withLock { $0.ticketFailure = error } }

    func ticket() async throws -> String {
        try state.withLock { state in
            if let failure = state.ticketFailure { throw failure }
            state.log.ticketsIssued += 1
            let ticket = "fake-ticket-\(state.log.ticketsIssued)"
            state.log.tickets.append(ticket)
            return ticket
        }
    }

    func connect(to url: URL, ticket: String) async throws -> any RelayWireSession {
        let behavior: Behavior = state.withLock {
            $0.log.connections += 1
            return $0.behaviors.isEmpty ? .normal : $0.behaviors.removeFirst()
        }
        let wire = FakeRelayWire(onClose: { [self] in self.state.withLock { $0.log.closedByApp += 1 } })
        let host = FakeRelayHost(
            staticSecret: hostStaticSecret, behavior: behavior, service: service, wire: wire,
            record: { [self] update in self.state.withLock { update(&$0.log) } })
        Task { await host.run() }
        return wire
    }
}

/// app 與假主機之間的一條線(兩個方向的佇列)。
final class FakeRelayWire: RelayWireSession, Sendable {
    let toHost: AsyncStream<Data>
    private let toHostContinuation: AsyncStream<Data>.Continuation
    private let inbox: Inbox
    private let fromHost: AsyncStream<RelayWireMessage>.Continuation
    private let onClose: @Sendable () -> Void
    private let closed = Mutex(false)

    /// 讀取端只有一個(app 的收訊迴圈),依序呼叫,所以不需要額外的鎖。
    final class Inbox: @unchecked Sendable {
        private var iterator: AsyncStream<RelayWireMessage>.AsyncIterator
        init(_ stream: AsyncStream<RelayWireMessage>) { iterator = stream.makeAsyncIterator() }
        func next() async -> RelayWireMessage? { await iterator.next() }
    }

    init(onClose: @escaping @Sendable () -> Void) {
        (toHost, toHostContinuation) = AsyncStream<Data>.makeStream()
        let (incoming, continuation) = AsyncStream<RelayWireMessage>.makeStream()
        inbox = Inbox(incoming)
        fromHost = continuation
        self.onClose = onClose
    }

    func send(_ data: Data) async throws {
        if closed.withLock({ $0 }) { throw HostServiceError.connectionLost }
        toHostContinuation.yield(data)
    }

    func receive() async throws -> RelayWireMessage {
        guard let message = await inbox.next() else { throw HostServiceError.connectionLost }
        return message
    }

    func sendPing() async throws {}

    func close() async {
        let first = closed.withLock { already in
            defer { already = true }
            return !already
        }
        guard first else { return }
        onClose()
        toHostContinuation.finish()
        fromHost.yield(.closed(code: 1000))
        fromHost.finish()
    }

    func deliver(_ message: RelayWireMessage) { fromHost.yield(message) }
    func hostDisconnects() { fromHost.finish() }
}

/// 假主機的握手層(響應端,ADR-0027)。
final class FakeRelayHost: Sendable {
    let staticSecret: Data
    let behavior: FakeRelay.Behavior
    let service: FakeHostService?
    let wire: FakeRelayWire
    let record: @Sendable (@Sendable (inout FakeRelay.Log) -> Void) -> Void

    init(
        staticSecret: Data, behavior: FakeRelay.Behavior, service: FakeHostService?, wire: FakeRelayWire,
        record: @escaping @Sendable (@Sendable (inout FakeRelay.Log) -> Void) -> Void
    ) {
        self.staticSecret = staticSecret
        self.behavior = behavior
        self.service = service
        self.wire = wire
        self.record = record
    }

    private func plaintextError(_ code: String) -> Data {
        Data(#"{"v":1,"error":{"code":"\#(code)","message":"fake"}}"#.utf8)
    }

    func run() async {
        var iterator = wire.toHost.makeAsyncIterator()
        guard let helloData = await iterator.next(),
              let hello = try? JSONSerialization.jsonObject(with: helloData) as? [String: Any],
              let suites = hello["suites"] as? [String], let keyText = hello["kem_public_key"] as? String,
              let kemPublic = Data(base64Encoded: keyText)
        else { return }
        let helloText = String(decoding: helloData, as: UTF8.self)
        record { $0.helloSeen = helloText }
        if case .rejectHello(let code) = behavior {
            wire.deliver(.binary(plaintextError(code)))
            return
        }
        guard suites.contains(RelayHandshake.suite), let publicKey = try? MLKEM768.PublicKey(rawRepresentation: kemPublic),
              let encapsulated = try? publicKey.encapsulate()
        else {
            wire.deliver(.binary(plaintextError("relay_unsupported_suite")))
            return
        }
        let selected = behavior == .unsupportedSuite ? "weaker-v1" : RelayHandshake.suite
        let ciphertext = encapsulated.encapsulated
        let reply = #"{"v":1,"suite":"\#(selected)","kem_ciphertext":"\#(ciphertext.base64EncodedString())"}"#
        wire.deliver(.binary(Data(reply.utf8)))
        if behavior == .silent { return }

        let prologue = RelayHandshake.prologue(
            version: 1, offered: suites, selected: selected, kemPublicKey: kemPublic, kemCiphertext: ciphertext)
        let sharedSecret = encapsulated.sharedSecret.withUnsafeBytes { Data($0) }
        guard let message1 = await iterator.next(),
              var responder = try? NoiseNKpsk0Responder(prologue: prologue, psk: sharedSecret, staticSecret: staticSecret),
              (try? responder.readMessage1(message1)) != nil,
              let (message2, transport) = try? responder.writeMessage2()
        else {
            // 握手失敗:主機回通用錯誤碼後結束(主機不會替 app 關 WebSocket)。
            wire.deliver(.binary(plaintextError("relay_handshake_failed")))
            return
        }
        wire.deliver(.binary(message2))
        var channel = RelaySecureChannel(transport: transport)

        // 第一個加密訊息必須是裝置權杖。
        guard let first = await nextFrame(&iterator, &channel) else { return }
        record { $0.firstEncryptedFrame = first }
        guard case .auth(let token) = first else { return }
        if behavior == .overloadedAfterAuth {
            wire.deliver(.binary(plaintextError("relay_overloaded")))
            return
        }
        await bridge(token: token, iterator: &iterator, channel: &channel)
    }

    private func nextFrame(_ iterator: inout AsyncStream<Data>.AsyncIterator, _ channel: inout RelaySecureChannel) async -> RelayFrame? {
        while let data = await iterator.next() {
            if let frame = try? channel.open(data) { return frame }
        }
        return nil
    }

    /// 解密 app 的文字轉給真的假主機服務,回覆再加密送回。
    private func bridge(token: String, iterator: inout AsyncStream<Data>.AsyncIterator, channel: inout RelaySecureChannel) async {
        guard let service else {
            while await nextFrame(&iterator, &channel) != nil {}
            return
        }
        guard let upstream = try? await URLSessionHostServiceTransport().connect(to: service.address.webSocketURL, bearerToken: token)
        else { return }
        let box = Mutex(channel)
        let wire = self.wire
        let pump = Task {
            while let message = try? await upstream.receive() {
                guard case .text(let text) = message else { break }
                let sealed = box.withLock { try? $0.seal(.text(text)) } ?? []
                for part in sealed { wire.deliver(.binary(part)) }
            }
        }
        while let data = await iterator.next() {
            guard let frame = box.withLock({ try? $0.open(data) }) else { continue }
            if case .text(let text) = frame { try? await upstream.send(text) }
        }
        pump.cancel()
        await upstream.close()
    }
}

/// NKpsk0 的響應端(只給假主機;與 app 的發起端獨立照規格寫)。
struct NoiseNKpsk0Responder {
    private var state = NoiseSymmetricState(protocolName: NoiseNKpsk0Initiator.protocolName)
    private let secret: Curve25519.KeyAgreement.PrivateKey
    private let psk: Data
    private var remoteEphemeral: Curve25519.KeyAgreement.PublicKey?

    init(prologue: Data, psk: Data, staticSecret: Data) throws {
        secret = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: staticSecret)
        self.psk = psk
        state.mixHash(prologue)
        state.mixHash(secret.publicKey.rawRepresentation)
    }

    mutating func readMessage1(_ message: Data) throws {
        guard message.count >= 48 else { throw NoiseError.invalidMessage }
        let bytes = Data(message.prefix(32))
        let re = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: bytes)
        state.mixKeyAndHash(psk)
        state.mixHash(bytes)
        state.mixKey(bytes)
        state.mixKey(try NoiseNKpsk0Initiator.agree(secret, re))
        _ = try state.decryptAndHash(Data(message.dropFirst(32)))
        remoteEphemeral = re
    }

    mutating func writeMessage2() throws -> (Data, NoiseTransport) {
        guard let re = remoteEphemeral else { throw NoiseError.invalidMessage }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let publicKey = ephemeral.publicKey.rawRepresentation
        state.mixHash(publicKey)
        state.mixKey(publicKey)
        state.mixKey(try NoiseNKpsk0Initiator.agree(ephemeral, re))
        let message = publicKey + (try state.encryptAndHash(Data()))
        let keys = state.split()
        return (message, NoiseTransport(handshakeHash: state.hash, sending: keys.responderToInitiator, receiving: keys.initiatorToResponder))
    }
}
