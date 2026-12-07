import Crypto
import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

/// 假的中繼,給純中繼配對(#1044、ADR-0030)用:行程內、不連網路。主機端是獨立照 ADR-0027 寫的響應端
/// (重用 `FakeRelayWire` 與 `NoiseNKpsk0Responder`),握手後只認種類 11,依腳本回種類 12。
/// 記錄 app 做了什麼(領憑證用的 key hash、主機解開的第一個訊息、連線與主動關閉次數),測試以這些記錄守門。
final class FakePairingRelay: RelayWireConnecting, Sendable {
    /// 主機收到配對請求後的行為。
    enum Script: Sendable {
        /// 依序送這些狀態(之後主機不再送、連線保持開著)。
        case statuses([RelayPairingStatus])
        /// 送完狀態後主機結束連線(close 框)。
        case statusesThenClose([RelayPairingStatus])
        /// 收到請求後直接送 close,沒有任何狀態(模擬待核准前就掉線)。
        case closeImmediately
        /// 送一則不該出現的種類(種類 5)。
        case unexpectedKind
        /// 先送 ping,收到 pong 才送狀態。
        case pingThenStatuses([RelayPairingStatus])
    }

    /// 主機明文回覆裡的 `host_public_key`。
    enum HostKeyReply: Sendable, Equatable {
        /// 這台假主機真正的公鑰(主機正常行為)。
        case actual
        /// 不帶這個欄位(舊主機)。
        case omitted
        /// 宣告另一把公鑰(hex 原文;模擬中間人或 QR 指紋不符)。
        case announced(String)
    }

    struct Log: Sendable, Equatable {
        /// 主機收到 Noise 第一則(app 通過指紋核對後才會送)。
        var noiseMessage1Seen = false
        var connections = 0
        /// 握手後主機解開的所有加密訊息的明文(依序);配對連線只該有種類 11 一則。
        var plaintexts: [Data] = []
        var closedByApp = 0
        var pongs = 0
    }

    let hostStaticSecret: Data
    let relayURL: URL
    private let script: Script
    private let hostKeyReply: HostKeyReply
    private let state = Mutex(Log())
    private let wireList = Mutex<[FakeRelayWire]>([])

    init(hostStaticSecret: Data = Data(repeating: 0x42, count: 32), script: Script, hostKeyReply: HostKeyReply = .actual,
        relayURL: URL = URL(string: "wss://relay.example.test")!
    ) {
        self.hostStaticSecret = hostStaticSecret
        self.script = script
        self.hostKeyReply = hostKeyReply
        self.relayURL = relayURL
    }

    var hostPublicKey: Data {
        (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hostStaticSecret).publicKey.rawRepresentation) ?? Data()
    }

    var log: Log { state.withLock { $0 } }
    var wires: [FakeRelayWire] { wireList.withLock { $0 } }

    func connect(to url: URL, ticket: String) async throws -> any RelayWireSession {
        state.withLock { $0.connections += 1 }
        let wire = FakeRelayWire(onClose: { [self] in self.state.withLock { $0.closedByApp += 1 } })
        wireList.withLock { $0.append(wire) }
        let secret = hostStaticSecret
        let script = script
        let keyField: String
        switch hostKeyReply {
        case .actual: keyField = #","host_public_key":"\#(hostPublicKey.map { String(format: "%02x", $0) }.joined())""#
        case .omitted: keyField = ""
        case .announced(let hex): keyField = #","host_public_key":"\#(hex)""#
        }
        let record: @Sendable (@Sendable (inout Log) -> Void) -> Void = { [self] update in self.state.withLock { update(&$0) } }
        Task { await Self.runHost(wire: wire, staticSecret: secret, script: script, keyField: keyField, record: record) }
        return wire
    }

    private static func runHost(
        wire: FakeRelayWire, staticSecret: Data, script: Script, keyField: String, record: @escaping @Sendable (@Sendable (inout Log) -> Void) -> Void
    ) async {
        var iterator = wire.toHost.makeAsyncIterator()
        guard let helloData = await iterator.next(),
              let hello = try? JSONSerialization.jsonObject(with: helloData) as? [String: Any],
              let suites = hello["suites"] as? [String], let keyText = hello["kem_public_key"] as? String,
              let kemPublic = Data(base64Encoded: keyText),
              let publicKey = try? MLKEM768.PublicKey(rawRepresentation: kemPublic),
              let encapsulated = try? publicKey.encapsulate()
        else { return }
        let ciphertext = encapsulated.encapsulated
        let reply = #"{"v":1,"suite":"\#(RelayHandshake.suite)","kem_ciphertext":"\#(ciphertext.base64EncodedString())"\#(keyField)}"#
        wire.deliver(.binary(Data(reply.utf8)))
        let prologue = RelayHandshake.prologue(
            version: 1, offered: suites, selected: RelayHandshake.suite, kemPublicKey: kemPublic, kemCiphertext: ciphertext)
        let sharedSecret = encapsulated.sharedSecret.withUnsafeBytes { Data($0) }
        guard let message1 = await iterator.next() else { return }
        record { $0.noiseMessage1Seen = true }
        guard
              var responder = try? NoiseNKpsk0Responder(prologue: prologue, psk: sharedSecret, staticSecret: staticSecret),
              (try? responder.readMessage1(message1)) != nil,
              let (message2, transport) = try? responder.writeMessage2()
        else {
            wire.deliver(.binary(Data(#"{"v":1,"error":{"code":"relay_handshake_failed","message":"fake"}}"#.utf8)))
            return
        }
        wire.deliver(.binary(message2))
        let box = ChannelBox(RelaySecureChannel(transport: transport))

        func send(_ plaintext: Data) {
            if let sealed = box.channel.withLock({ try? $0.sealPlaintext(plaintext) }) { wire.deliver(.binary(sealed)) }
        }
        func next() async -> Data? {
            while let data = await iterator.next() {
                if let plaintext = box.channel.withLock({ try? $0.openPlaintext(data) }) {
                    record { $0.plaintexts.append(plaintext) }
                    return plaintext
                }
            }
            return nil
        }

        guard let first = await next(), first.first == RelayPairingCodec.requestKind else { return }
        switch script {
        case .statuses(let statuses):
            for status in statuses { send(RelayPairingCodec.encode(status)) }
        case .statusesThenClose(let statuses):
            for status in statuses { send(RelayPairingCodec.encode(status)) }
            send(Data([4, 0x03, 0xE8]))
        case .closeImmediately:
            send(Data([4, 0x03, 0xE8]))
        case .unexpectedKind:
            send(Data([5]) + Data("token".utf8))
        case .pingThenStatuses(let statuses):
            send(Data([2]))
            if let reply = await next(), reply.first == 3 { record { $0.pongs += 1 } }
            for status in statuses { send(RelayPairingCodec.encode(status)) }
        }
        // 保持連線,等 app 關閉(串流結束)。
        while await next() != nil {}
    }
}

/// 固定回傳同一張憑證、記錄收到的 key hash 的來源。
final class FakePairingTickets: RelayTicketProviding, Sendable {
    let relayURL: URL?
    private let keyHashes = Mutex<[String]>([])
    private let issued = Mutex(0)

    init(relayURL: URL? = URL(string: "wss://relay.example.test")) { self.relayURL = relayURL }

    var requestedKeyHashes: [String] { keyHashes.withLock { $0 } }
    var ticketsIssued: Int { issued.withLock { $0 } }

    func recordKeyHash(_ keyHash: String) { keyHashes.withLock { $0.append(keyHash) } }

    func ticket() async throws -> RelayTicketGrant {
        issued.withLock { $0 += 1 }
        return RelayTicketGrant(ticket: "fake-pairing-ticket", relayURL: relayURL)
    }
}
