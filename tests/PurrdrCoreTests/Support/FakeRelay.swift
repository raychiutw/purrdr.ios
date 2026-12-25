import Crypto
import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization

/// 假的中繼(#979):行程內、不連網路,同時扮演「憑證來源」、「中繼服務」與「主機的握手層」。
///
/// 主機這一端是獨立照 purrdr.host#ADR-0027 寫的響應端(不重用 app 的發起端程式碼,只共用 Noise 原語),
/// 握手完成後把解密的文字轉給真的 `FakeHostService`(經 WebSocket),回覆再加密送回。
/// 記錄 app 做了什麼(領了幾次憑證、第一個加密訊息的內容、有沒有主動關閉),測試以這些記錄守門。
final class FakeRelay: RelayCredentialProviding, RelayWireConnecting, Sendable {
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
        /// 主機還沒進房:中繼在連線時先送 `peer down`(連線保持),之後由 `hostComesOnline()` 送 `peer up`。
        case hostAbsent
        /// 握手與接回都完成,但主機服務不回任何東西(連上後沒有 welcome;中繼層持續正常,#1211)。
        case muteService
    }

    struct Log: Sendable, Equatable {
        var credentialsIssued = 0
        var connections = 0
        /// 每次取得的 app 金鑰,以及每條連線實際帶的房間與 app 金鑰。
        var appKeys: [String] = []
        var connectedRooms: [String] = []
        var connectedAppKeys: [String] = []
        /// 每條連線連去的網址(主機配對時記下的中繼服務網址,不是 app 內建的)。
        var connectedURLs: [URL] = []
        /// 主機解開的第一個加密訊息(裝置權杖);沒握手成功就是 `nil`。
        var firstEncryptedFrame: RelayFrame?
        /// app 主動關閉 WebSocket 的次數。
        var closedByApp = 0
        var helloSeen: String?
        /// 主機收到的接回請求(依連線順序);重連時 session id 相同(#982)。
        var resumeRequests: [RelayResumeRequest] = []
        /// 同一支裝置的新連線以 4000 取代(踢掉)舊連線的次數(`replacesPreviousConnection` 開啟時)。
        var replacedKicks = 0
    }

    let hostStaticSecret: Data
    var hostPublicKey: Data {
        // 固定的種子衍生的 X25519 金鑰。
        (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hostStaticSecret).publicKey.rawRepresentation) ?? Data()
    }
    private let service: FakeHostService?
    /// 假主機端的接回狀態(purrdr.host#ADR-0029):每個 session id 一份,跨連線存活。
    private let hostSessions = Mutex<[String: FakeHostSession]>([:])
    private let wireList = Mutex<[FakeRelayWire]>([])
    /// 這台主機記的中繼網址;`nil` 模擬舊設定(沒有記網址,取憑證失敗)。
    let relayURL: URL?
    private let state = Mutex(State())
    private let pingers = Mutex<[@Sendable () -> Void]>([])

    /// 模擬真中繼:同一個 dev 只允許一條 app 連線,新連線連入就以 4000 取代(踢掉)還活著的舊連線(#1211)。預設關閉。
    func setReplacesPreviousConnection(_ on: Bool) { state.withLock { $0.replacesPrevious = on } }
    /// 所有已握手的連線,主機各送一個加密通道的 ping(主機服務自己的心跳,每 15 秒一次)。
    func hostSendsPing() { for ping in pingers.withLock({ $0 }) { ping() } }
    func registerPinger(_ pinger: @escaping @Sendable () -> Void) { pingers.withLock { $0.append(pinger) } }

    struct State {
        var replacesPrevious = false
        var behaviors: [Behavior] = []
        var log = Log()
        var credentialFailure: (any Error)?
    }

    init(
        hostStaticSecret: Data = Data(repeating: 0x42, count: 32), service: FakeHostService? = nil,
        relayURL: URL? = URL(string: "wss://relay.example.test")
    ) {
        self.hostStaticSecret = hostStaticSecret
        self.service = service
        self.relayURL = relayURL
    }

    var log: Log { state.withLock { $0.log } }
    /// 每條連線的 app 端線(測試用它模擬中繼回收連線:`deliver(.closed(code: 1006))`)。
    var wires: [FakeRelayWire] { wireList.withLock { $0 } }

    /// 主機進房:對所有連線送 `peer up`(中繼在主機進房時的行為)。
    func hostComesOnline() { for wire in wires { wire.deliver(.control(Self.peerUp)) } }

    /// 同一支裝置的新連線取代舊連線(#1211):中繼以關閉碼 4000(replaced)關掉先前那一條。
    func replaceConnection(at index: Int) { wires[index].deliver(.closed(code: 4000)) }

    static let peerUp = #"{"type":"peer","state":"up"}"#
    static let peerDown = #"{"type":"peer","state":"down"}"#
    /// 假主機交給服務處理的 app 訊息(已去重、依序)。
    var hostDelivered: [String] { hostSessions.withLock { $0.values.first?.delivered ?? [] } }
    /// 假主機收到的有序號框的序號(含重送的)。
    var hostArrivals: [UInt64] { hostSessions.withLock { $0.values.first?.arrivals ?? [] } }

    /// 接回協商:主機認得 session 且補得回來才算接回;否則是全新的 session。
    func negotiate(_ request: RelayResumeRequest) -> (resumed: Bool, lastReceived: UInt64, replay: [(seq: UInt64, text: String)]) {
        state.withLock { $0.log.resumeRequests.append(request) }
        return hostSessions.withLock { sessions in
            var session = sessions[request.sessionID]
            var replay: [(seq: UInt64, text: String)]?
            if var known = session {
                replay = known.sendBuffer.replay(after: request.lastReceivedSeq, at: ContinuousClock.now)
                if replay != nil { known.sendBuffer.acknowledge(through: request.lastReceivedSeq) }
                session = known
            }
            let resumed = session != nil && replay != nil
            if !resumed { session = FakeHostSession() }
            sessions[request.sessionID] = session
            return (resumed, session?.receive.lastReceived ?? 0, resumed ? replay ?? [] : [])
        }
    }

    /// app 的一則有序號訊息到了:去重,回這則該怎麼處理。
    func arrive(sessionID: String, seq: UInt64, text: String) -> RelayArrival {
        hostSessions.withLock { sessions in
            guard var session = sessions[sessionID] else { return .gap }
            session.arrivals.append(seq)
            let arrival = session.receive.arrive(seq)
            if arrival == .deliver { session.delivered.append(text) }
            sessions[sessionID] = session
            return arrival
        }
    }

    func acknowledge(sessionID: String, through: UInt64) {
        hostSessions.withLock { sessions in
            guard var session = sessions[sessionID] else { return }
            session.sendBuffer.acknowledge(through: through)
            sessions[sessionID] = session
        }
    }

    /// 主機要送給 app 的訊息:進重送緩衝,回它的序號。
    func pushFromHost(sessionID: String, text: String) -> UInt64 {
        hostSessions.withLock { sessions in
            var session = sessions[sessionID] ?? FakeHostSession()
            let seq = session.sendBuffer.push(text, at: ContinuousClock.now)
            sessions[sessionID] = session
            return seq
        }
    }

    /// 下一條連線的行為(依序取用,沒有就是 `normal`)。
    func enqueue(_ behavior: Behavior) { state.withLock { $0.behaviors.append(behavior) } }
    /// 取憑證失敗(例如金鑰讀不到)。
    func failCredentials(with error: (any Error)?) { state.withLock { $0.credentialFailure = error } }

    static let room = String(repeating: "ab", count: 32)

    func credential() async throws -> RelayCredential {
        let relayURL = relayURL
        return try state.withLock { state in
            if let failure = state.credentialFailure { throw failure }
            guard let relayURL else { throw RelayEndpointError.notConfigured }
            state.log.credentialsIssued += 1
            let appKey = String(format: "%064x", state.log.credentialsIssued)
            state.log.appKeys.append(appKey)
            return RelayCredential(url: relayURL, room: Self.room, appKey: appKey)
        }
    }

    func connect(to url: URL, room: String, appKey: String) async throws -> any RelayWireSession {
        let behavior: Behavior = state.withLock {
            $0.log.connections += 1
            $0.log.connectedURLs.append(url)
            $0.log.connectedRooms.append(room)
            $0.log.connectedAppKeys.append(appKey)
            return $0.behaviors.isEmpty ? .normal : $0.behaviors.removeFirst()
        }
        if state.withLock({ $0.replacesPrevious }) {
            for old in wires where !old.isClosed {
                old.deliver(.closed(code: 4000))
                old.markReplaced()
                state.withLock { $0.log.replacedKicks += 1 }
            }
        }
        let wire = FakeRelayWire(onClose: { [self] in self.state.withLock { $0.log.closedByApp += 1 } })
        wireList.withLock { $0.append(wire) }
        // 真的中繼在 app 連上時一定先送一則 `peer` 通知(主機在線是 up、缺席是 down),連線都保持。
        wire.deliver(.control(behavior == .hostAbsent ? Self.peerDown : Self.peerUp))
        let host = FakeRelayHost(
            staticSecret: hostStaticSecret, behavior: behavior, service: service, wire: wire, relay: self,
            record: { [self] update in self.state.withLock { update(&$0.log) } })
        Task { await host.run() }
        return wire
    }
}

/// app 與假主機之間的一條線(兩個方向的佇列)。
final class FakeRelayWire: RelayWireSession, Sendable {
    let toHost: AsyncStream<Data>
    private let toHostContinuation: AsyncStream<Data>.Continuation
    private let inbox: RelayWireInbox
    private let fromHost: AsyncStream<RelayWireMessage>.Continuation
    private let onClose: @Sendable () -> Void
    private let closed = Mutex(false)
    private let sentFrames = Mutex(0)

    /// app 送出過幾則二進位資料。
    var sentCount: Int { sentFrames.withLock { $0 } }
    private let receives = Mutex(0)
    /// app 呼叫過幾次 `receive`(第 N 次代表前 N-1 則已處理完)。
    var receiveCount: Int { receives.withLock { $0 } }
    var isClosed: Bool { closed.withLock { $0 } }
    /// 被中繼以 4000 取代後視同已斷(不再被算成存活)。
    func markReplaced() { closed.withLock { $0 = true } }

    init(onClose: @escaping @Sendable () -> Void) {
        (toHost, toHostContinuation) = AsyncStream<Data>.makeStream()
        let (incoming, continuation) = AsyncStream<RelayWireMessage>.makeStream()
        inbox = RelayWireInbox(incoming)
        fromHost = continuation
        self.onClose = onClose
    }

    func send(_ data: Data) async throws {
        if closed.withLock({ $0 }) { throw HostServiceError.connectionLost }
        sentFrames.withLock { $0 += 1 }
        toHostContinuation.yield(data)
    }

    func receive() async throws -> RelayWireMessage {
        receives.withLock { $0 += 1 }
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

/// 假主機的握手層(響應端,purrdr.host#ADR-0027)。
final class FakeRelayHost: Sendable {
    let staticSecret: Data
    let behavior: FakeRelay.Behavior
    let service: FakeHostService?
    let wire: FakeRelayWire
    let relay: FakeRelay
    let record: @Sendable (@Sendable (inout FakeRelay.Log) -> Void) -> Void

    init(
        staticSecret: Data, behavior: FakeRelay.Behavior, service: FakeHostService?, wire: FakeRelayWire, relay: FakeRelay,
        record: @escaping @Sendable (@Sendable (inout FakeRelay.Log) -> Void) -> Void
    ) {
        self.staticSecret = staticSecret
        self.behavior = behavior
        self.service = service
        self.wire = wire
        self.relay = relay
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
        // 權杖之後是接回請求(purrdr.host#ADR-0029):回覆認得與否,認得就補送主機還欠 app 的。
        guard let second = await nextFrame(&iterator, &channel), case .resumeRequest(let request) = second else { return }
        let negotiated = relay.negotiate(request)
        let box = ChannelBox(channel)
        send(.resumeReply(.accepted(resumed: negotiated.resumed, lastReceivedSeq: negotiated.lastReceived)), box)
        for item in negotiated.replay { send(.sequencedText(seq: item.seq, text: item.text), box) }
        relay.registerPinger { [self] in send(.ping, box) }
        await bridge(token: token, sessionID: request.sessionID, iterator: &iterator, box: box)
    }

    private func send(_ frame: RelayFrame, _ box: ChannelBox) {
        let sealed: [Data] = box.channel.withLock { (try? $0.seal(frame)) ?? [] }
        for part in sealed { wire.deliver(.binary(part)) }
    }

    private func nextFrame(_ iterator: inout AsyncStream<Data>.AsyncIterator, _ channel: inout RelaySecureChannel) async -> RelayFrame? {
        while let data = await iterator.next() {
            if let frame = try? channel.open(data) { return frame }
        }
        return nil
    }

    /// 解密 app 的有序號文字(去重後)轉給真的假主機服務,回覆編號後加密送回;沒有服務時只記錄收到的訊息。
    /// 服務連線只屬於這條連線:重連的接回測試用沒有服務的假中繼(接回的是序號與緩衝,不是主機服務的連線狀態)。
    private func bridge(
        token: String, sessionID: String, iterator: inout AsyncStream<Data>.AsyncIterator, box: ChannelBox
    ) async {
        var upstream: (any WebSocketSession)?
        if let service, behavior != .muteService {
            upstream = try? await URLSessionHostServiceTransport().connect(to: service.address.webSocketURL, bearerToken: token)
            if upstream == nil { return }
        }
        let relay = self.relay
        let pump = Task { [upstream] in
            guard let upstream else { return }
            while let message = try? await upstream.receive() {
                guard case .text(let text) = message else { break }
                let seq = relay.pushFromHost(sessionID: sessionID, text: text)
                self.send(.sequencedText(seq: seq, text: text), box)
            }
        }
        while let data = await iterator.next() {
            guard let frame = box.channel.withLock({ try? $0.open(data) }) else { continue }
            switch frame {
            case .sequencedText(let seq, let text):
                if relay.arrive(sessionID: sessionID, seq: seq, text: text) == .deliver { try? await upstream?.send(text) }
            case .ack(let through):
                relay.acknowledge(sessionID: sessionID, through: through)
            case .ping:
                send(.pong, box)
            default:
                break
            }
        }
        pump.cancel()
        await upstream?.close()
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

/// Mutex 不能複製、不能當參數傳,包進 class 再傳。
final class ChannelBox: Sendable {
    let channel: Mutex<RelaySecureChannel>
    init(_ value: RelaySecureChannel) { channel = Mutex(value) }
}
