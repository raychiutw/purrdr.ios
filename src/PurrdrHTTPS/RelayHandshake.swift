import Crypto
import Foundation

/// 中繼端對端握手失敗的原因(#979、purrdr.host#ADR-0027)。
public enum RelayHandshakeError: Error, Equatable, Sendable {
    /// 主機沒有任何 app 提供的 suite(`relay_unsupported_suite`):請使用者更新 app;**不退回**較弱的組合。
    case unsupportedSuite(supported: [String])
    case unsupportedVersion
    /// 主機選了 app 沒送出的 suite:當成降級攻擊擋下。
    case unexpectedSuite(String)
    /// 握手失敗(主機的 `relay_handshake_failed`,或 app 這邊的 Noise 驗證不過:主機公鑰不符、prologue 或密文被改)。
    case handshakeFailed
    /// 這台主機已有 3 支 app(`relay_device_limit`)。app 必須主動關閉 WebSocket 才會釋放名額。
    case deviceLimit
    /// 主機處理不及丟掉這條連線(`relay_overloaded`)。app 必須關閉 WebSocket,重連重新握手。
    case overloaded
    /// 主機的其他明文錯誤碼。
    case hostRejected(code: String)
    /// 主機的明文回覆看不懂。
    case invalidReply
}

/// app 端(發起端)的握手:明文協商(hello、主機回覆)加 ML-KEM-768 加 Noise NKpsk0。不碰網路,一步一步呼叫。
public struct RelayHandshake {
    public static let version = 1
    /// 目前唯一的 suite(後量子)。日後加非後量子 suite 要使用者明確同意,且排在它後面(purrdr.host#ADR-0027)。
    public static let suite = "mlkem768-nkpsk0-x25519-chachapoly-sha256-v1"
    private static let prologuePrefix = Data("purrdr-relay-prologue-v1\0".utf8)

    public let offeredSuites: [String]
    private let kemKey: MLKEM768.PrivateKey
    private let noiseEphemeral: Data?
    private var noise: NoiseNKpsk0Initiator?

    public let kemPublicKey: Data
    /// 解封裝得到的 shared secret(Noise 的 PSK);`receive` 之後才有。
    package private(set) var kemSharedSecret = Data()
    /// 兩端都要算出一模一樣的位元組;`receive` 之後才有。
    public private(set) var prologue = Data()

    /// - Parameters:
    ///   - kemSeed: ML-KEM 的 `d ∥ z`(64 bytes),只給測試固定亂數;`nil` 每次產生新的臨時金鑰。
    ///   - noiseEphemeral: Noise 臨時私鑰,只給測試。
    public init(offeredSuites: [String] = [RelayHandshake.suite], kemSeed: Data? = nil, noiseEphemeral: Data? = nil) throws {
        self.offeredSuites = offeredSuites
        self.noiseEphemeral = noiseEphemeral
        if let kemSeed {
            kemKey = try MLKEM768.PrivateKey(seedRepresentation: kemSeed, publicKey: nil)
        } else {
            kemKey = try MLKEM768.PrivateKey()
        }
        kemPublicKey = kemKey.publicKey.rawRepresentation
    }

    /// 第一則明文(app → 主機);欄位順序固定,與參考實作逐字相同。
    public var hello: String {
        let suites = offeredSuites.map { Self.jsonString($0) }.joined(separator: ",")
        return #"{"v":\#(Self.version),"suites":[\#(suites)],"kem_public_key":"\#(kemPublicKey.base64EncodedString())"}"#
    }

    private static func jsonString(_ text: String) -> String {
        guard let data = try? JSONEncoder().encode(text), let string = String(data: data, encoding: .utf8) else { return "\"\"" }
        return string.replacingOccurrences(of: "\\/", with: "/")
    }

    /// prologue 的編碼(purrdr.host#ADR-0027):前綴、版本、suites 個數、每個 suite、選定的 suite、kem 公鑰、kem 密文;
    /// 數字 u32 大端,變長欄位前接 u32 大端長度。**用 app 自己送出的 suites**,不是中繼轉給主機的那份。
    package static func prologue(version: Int, offered: [String], selected: String, kemPublicKey: Data, kemCiphertext: Data) -> Data {
        func u32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
        var bytes = prologuePrefix + u32(version) + u32(offered.count)
        for suite in offered {
            bytes += u32(suite.utf8.count) + Data(suite.utf8)
        }
        for field in [Data(selected.utf8), kemPublicKey, kemCiphertext] {
            bytes += u32(field.count) + field
        }
        return bytes
    }

    /// 收到主機的明文回覆:解封裝、算 prologue,回 Noise 第一則(app → 主機)。
    public mutating func receive(reply: String, hostPublicKey: Data) throws -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else {
            throw RelayHandshakeError.invalidReply
        }
        if let error = object["error"] as? [String: Any], let code = error["code"] as? String {
            throw Self.error(code: code, details: error)
        }
        guard let selected = object["suite"] as? String, let encoded = object["kem_ciphertext"] as? String,
              let ciphertext = Data(base64Encoded: encoded)
        else { throw RelayHandshakeError.invalidReply }
        // 降級防護:只接受自己送出過的 suite。
        guard offeredSuites.contains(selected), selected == Self.suite else { throw RelayHandshakeError.unexpectedSuite(selected) }
        // ML-KEM 隱式拒絕:密文被改不會在這裡報錯,而是得到另一把 secret,失敗出現在 Noise 層。
        guard ciphertext.count == 1088 else { throw RelayHandshakeError.invalidReply }
        let secret = try kemKey.decapsulate(ciphertext)
        kemSharedSecret = secret.withUnsafeBytes { Data($0) }
        prologue = Self.prologue(
            version: Self.version, offered: offeredSuites, selected: selected, kemPublicKey: kemPublicKey, kemCiphertext: ciphertext)
        do {
            var initiator = try NoiseNKpsk0Initiator(
                prologue: prologue, psk: kemSharedSecret, remoteStatic: hostPublicKey, ephemeralSecret: noiseEphemeral)
            let message = try initiator.writeMessage1()
            noise = initiator
            return message
        } catch {
            throw RelayHandshakeError.handshakeFailed
        }
    }

    /// 讀主機的 Noise 第二則,進入傳輸模式。主機公鑰不符、prologue 或密文被改都在這裡失敗。
    public mutating func finish(message2: Data) throws -> RelaySecureChannel {
        guard var initiator = noise else { throw RelayHandshakeError.handshakeFailed }
        do {
            let transport = try initiator.readMessage2(message2)
            noise = nil
            return RelaySecureChannel(transport: transport)
        } catch {
            throw RelayHandshakeError.handshakeFailed
        }
    }

    private static func error(code: String, details: [String: Any]) -> RelayHandshakeError {
        switch code {
        case "relay_unsupported_suite": .unsupportedSuite(supported: details["supported"] as? [String] ?? [])
        case "relay_unsupported_version": .unsupportedVersion
        case "relay_handshake_failed": .handshakeFailed
        case "relay_device_limit": .deviceLimit
        case "relay_overloaded": .overloaded
        default: .hostRejected(code: code)
        }
    }

    /// 握手之外的明文錯誤(`{"v":1,"error":{…}}`,連線沒被服務時主機回,每條連線一次);不是錯誤回覆回 `nil`。
    public static func plaintextError(in message: Data) -> RelayHandshakeError? {
        guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
              let error = object["error"] as? [String: Any], let code = error["code"] as? String
        else { return nil }
        return Self.error(code: code, details: error)
    }
}
