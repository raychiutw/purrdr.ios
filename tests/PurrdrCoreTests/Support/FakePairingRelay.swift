import Crypto
import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

/// 假的中繼,給純中繼配對(#1044、ADR-0030)用:行程內、不連網路。主機端是獨立照 ADR-0027 寫的響應端
/// (重用 `FakeRelayWire` 與 `NoiseNKpsk0Responder`),握手後只認種類 11,依腳本回種類 12;待核准之後等種類 13 揭露、核對承諾才繼續。
/// 記錄 app 做了什麼(連線用的網址、房間與 app 金鑰、主機解開的第一個訊息、連線與主動關閉次數),測試以這些記錄守門。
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
        /// 收到請求後依序照做,可以指定不合規則的回應。
        case steps([Step])
    }

    enum Step: Sendable {
        /// 送一則種類 12,內容是這段 JSON。
        case status(String)
        /// 等 app 揭露(種類 13)。
        case awaitReveal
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
        /// 每條連線用的網址、`Purrdr-Room` 與 `Purrdr-Relay-Key`。
        var urls: [URL] = []
        var rooms: [String] = []
        var appKeys: [String] = []
        /// 握手後主機解開的所有加密訊息的明文(依序);配對連線只該有種類 11 一則。
        var plaintexts: [Data] = []
        var closedByApp = 0
        var pongs = 0
        var handshakeHash: Data?
        /// 種類 11 帶的承諾。
        var commitment: String?
        /// 種類 13 揭露的亂數與它對不對得上承諾。
        var deviceNonce: String?
        var revealMatchesCommitment: Bool?
        /// 主機算出、要在主機終端機輸入的驗證碼;app 顯示的要是同一個。
        var verificationCode: String?
    }

    /// 主機的亂數。
    static let hostNonce = PairingNonce(bytes: Data((0..<32).map { UInt8(0xc0 + $0) }))!

    /// 守規則的待核准;`code` 是主機另外多給的驗證碼(app 一律不看)。
    static func pending(hostNonce: PairingNonce? = hostNonce, code: String? = nil, expiresAt: String = "2026-12-07T10:10:00Z", approvalID: String? = nil) -> String {
        var json = #"{"v":1,"status":"pending""#
        if let code { json += #","verification_code":"\#(code)""# }
        if let hostNonce { json += #","host_nonce":"\#(hostNonce.hex)""# }
        json += #","expires_at":"\#(expiresAt)""#
        if let approvalID { json += #","approval_id":"\#(approvalID)""# }
        return json + "}"
    }

    static func approved(deviceToken: String?, appKey: String? = nil) -> String {
        var json = #"{"v":1,"status":"approved""#
        if let deviceToken { json += #","device_token":"\#(deviceToken)""# }
        if let appKey { json += #","app_key":"\#(appKey)""# }
        return json + "}"
    }

    private static func json(_ status: RelayPairingStatus) -> String {
        switch status {
        case .pending(_, let expiresAt, let approvalID): return pending(expiresAt: expiresAt, approvalID: approvalID)
        case .approved(let deviceToken, let appKey): return approved(deviceToken: deviceToken, appKey: appKey)
        case .denied: return #"{"v":1,"status":"denied"}"#
        case .expired: return #"{"v":1,"status":"expired"}"#
        case .failed(let reason, let retryAfterMs):
            let retry = retryAfterMs.map { #","retry_after_ms":\#($0)"# } ?? ""
            return #"{"v":1,"status":"failed","reason":"\#(reason.rawValue)"\#(retry)}"#
        }
    }

    private static func object(_ plaintext: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: plaintext.dropFirst()) as? [String: Any]) ?? [:]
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

    func connect(to url: URL, room: String, appKey: String) async throws -> any RelayWireSession {
        state.withLock {
            $0.connections += 1
            $0.urls.append(url)
            $0.rooms.append(room)
            $0.appKeys.append(appKey)
        }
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
        let secure = RelaySecureChannel(transport: transport)
        let handshakeHash = secure.handshakeHash
        record { $0.handshakeHash = handshakeHash }
        let box = ChannelBox(secure)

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

        guard let first = await next(), first.first == 11 else { return }
        let commitment = object(first)["commitment"] as? String
        record { $0.commitment = commitment }

        func awaitReveal() async -> Bool {
            guard let reveal = await next(), reveal.first == 13, let hex = object(reveal)["device_nonce"] as? String,
                  let deviceNonce = PairingNonce(hex: hex)
            else { return false }
            let matches = RelayPairingCode.commitment(handshakeHash: handshakeHash, deviceNonce: deviceNonce)
                .map { String(format: "%02x", $0) }.joined() == commitment
            let code = RelayPairingCode.verificationCode(handshakeHash: handshakeHash, deviceNonce: deviceNonce, hostNonce: hostNonce)
            record {
                $0.deviceNonce = hex
                $0.revealMatchesCommitment = matches
                $0.verificationCode = matches ? code : nil
            }
            return matches
        }
        func send(_ statuses: [RelayPairingStatus]) async -> Bool {
            for status in statuses {
                send(Data([12]) + Data(json(status).utf8))
                if !status.isTerminal, await !awaitReveal() { return false }
            }
            return true
        }
        switch script {
        case .statuses(let statuses):
            guard await send(statuses) else { return }
        case .statusesThenClose(let statuses):
            guard await send(statuses) else { return }
            send(Data([4, 0x03, 0xE8]))
        case .closeImmediately:
            send(Data([4, 0x03, 0xE8]))
        case .unexpectedKind:
            send(Data([5]) + Data("token".utf8))
        case .pingThenStatuses(let statuses):
            send(Data([2]))
            if let reply = await next(), reply.first == 3 { record { $0.pongs += 1 } }
            guard await send(statuses) else { return }
        case .steps(let steps):
            for step in steps {
                switch step {
                case .status(let json): send(Data([12]) + Data(json.utf8))
                case .awaitReveal: guard await awaitReveal() else { return }
                }
            }
        }
        // 保持連線,等 app 關閉(串流結束)。
        while await next() != nil {}
    }
}
