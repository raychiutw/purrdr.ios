import Crypto
import Foundation
import PurrdrCore
import PurrdrNotificationContent

// 純中繼配對的格式(#1044、purrdr.host ADR-0030):QR 連結的中繼欄位,以及握手後的兩種加密訊息——
// 種類 11 配對請求(app → 主機)與種類 12 配對狀態(主機 → app)。沒有 I/O,位元組與 purrdr.host 的
// `fixtures/relay-pairing/vectors.json` 對拍(`RelayPairingVectorTests`)。

/// 配對 QR／連結:`purrdr://pair?address=…&code=…[&rk=<b64url>&hf=<b64url>&ru=<主機名稱>&ak=<b64url>]`(精簡格式,QR 較小),
/// 也收舊格式 `[&relay_key_hash=<64hex>&host_fingerprint=<64hex>&relay_url=<https 網址>&pairing_app_key=<64hex>]`。
/// 只靠中繼連線的主機沒有 HTTPS 位址,`address` 是空值或缺席(purrdr.host#ADR-0032)。
public struct RelayPairingInvitation: Equatable, Sendable {
    /// 中繼欄位;四個一起出現且格式正確才有值,否則是 `nil`(退回既有的 HTTPS 或 SSH 配對)。
    public struct Relay: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        /// 房間 id:主機中繼金鑰的 SHA-256(小寫 hex,64 字元);配對連線以它找到主機的房間。
        public let keyHash: String
        /// 主機 Noise 靜態公鑰的 SHA-256(小寫 hex,64 字元);握手前釘住。
        public let hostFingerprint: String
        /// 中繼服務網址(`https://…`)。
        public let serviceURL: String
        /// 配對用 app 金鑰(小寫 hex,64 字元;5 分鐘作廢),只用來完成這次配對,不得進 log。
        public let pairingAppKey: String

        public var description: String { "Relay(room: \(keyHash.prefix(8))…, key: <redacted>)" }
        public var debugDescription: String { description }

        /// 配對連線用的憑證;網址不合規(建構時已擋)才會是 `nil`。
        public var credential: RelayCredential? {
            RelayServiceURL.webSocketURL(fromHTTPS: serviceURL).map { RelayCredential(url: $0, room: keyHash, appKey: pairingAppKey) }
        }
    }

    /// 主機的 HTTPS 位址;只靠中繼的主機是空字串。
    public let address: String
    public let pairingCode: String
    public let relay: Relay?
    /// 主機 TLS 公鑰的指紋(`tf`,purrdr.host ADR-0036);沒有就用系統 CA。
    public let tlsPin: TLSKeyFingerprint?

    /// 不是 `purrdr://pair`、缺配對碼,或沒有中繼欄位而缺位址時回 `nil`。
    public init?(link: URL) {
        guard let scheme = link.scheme?.lowercased(), AppIdentity.current.acceptedLinkSchemes.contains(scheme), link.host?.lowercased() == "pair",
              let components = URLComponents(url: link, resolvingAgainstBaseURL: false)
        else { return nil }
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value, values[item.name] == nil { values[item.name] = value }
        }
        guard let code = values["code"], !code.isEmpty else { return nil }
        let parsedRelay = Self.relay(from: values)
        let address = values["address"] ?? ""
        guard parsedRelay != nil || !address.isEmpty else { return nil }
        // `tf` 有帶但不合規(包含沒有值):當成壞連結,不退回系統 CA(不降級)。
        var pin: TLSKeyFingerprint?
        if let field = components.queryItems?.first(where: { $0.name == "tf" }) {
            guard let parsedPin = field.value.flatMap({ TLSKeyFingerprint(base64URL: $0) }) else { return nil }
            pin = parsedPin
        }
        tlsPin = pin
        self.address = address
        pairingCode = code
        relay = parsedRelay
    }

    private static func relay(from values: [String: String]) -> Relay? {
        compactRelay(from: values) ?? legacyRelay(from: values)
    }

    /// 精簡格式(QR 變小;主機 purrdr.host 0.26.0-beta.83 起送):`rk`、`hf`、`ak` 是 32 位元組的 base64url(無填充,43 字元),
    /// `ru` 是中繼服務的主機名稱(省略 `https://`)。四個都在且合規才有值。
    private static func compactRelay(from values: [String: String]) -> Relay? {
        guard let keyHash = hexOf(base64URL: values["rk"]), let fingerprint = hexOf(base64URL: values["hf"]),
              let appKey = hexOf(base64URL: values["ak"]), let host = values["ru"], !host.isEmpty, !host.contains("://"),
              RelayServiceURL.validatedHTTPS("https://" + host) != nil
        else { return nil }
        return Relay(keyHash: keyHash, hostFingerprint: fingerprint, serviceURL: "https://" + host, pairingAppKey: appKey)
    }

    /// 舊格式:`relay_key_hash`、`host_fingerprint`、`pairing_app_key` 是 64 位 hex,`relay_url` 是完整網址。
    private static func legacyRelay(from values: [String: String]) -> Relay? {
        guard let keyHash = hex64(values["relay_key_hash"]), let fingerprint = hex64(values["host_fingerprint"]),
              let serviceURL = values["relay_url"], RelayServiceURL.validatedHTTPS(serviceURL) != nil,
              let appKey = hex64(values["pairing_app_key"])
        else { return nil }
        return Relay(keyHash: keyHash, hostFingerprint: fingerprint, serviceURL: serviceURL, pairingAppKey: appKey)
    }

    /// 43 字元的 base64url(無填充)解成 32 位元組,回小寫 hex;長度、字元集或編碼不是唯一的正規形式(尾端位元非零)都回 `nil`。
    private static func hexOf(base64URL text: String?) -> String? {
        guard let text, text.utf8.count == 43,
              text.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5a) || ($0 >= 0x61 && $0 <= 0x7a) || $0 == 0x2d || $0 == 0x5f })
        else { return nil }
        let standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        guard let data = Data(base64Encoded: standard), data.count == 32 else { return nil }
        // 正規形式:重新編碼要與原文相同(43 字元的最後一個字元低 2 位必須是 0)。
        let reencoded = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        guard reencoded == text else { return nil }
        return data.lowercaseHex
    }

    private static func hex64(_ text: String?) -> String? {
        guard let text, text.utf8.count == 64 else { return nil }
        let lowered = text.lowercased()
        guard lowered.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else { return nil }
        return lowered
    }

    /// 主機 Noise 靜態公鑰(32 bytes 原始位元組)的指紋:SHA-256,小寫 hex。
    public static func fingerprint(ofHostPublicKey key: Data) -> String {
        Data(SHA256.hash(data: key)).lowercaseHex
    }
}

/// 種類 11 的內容。
public struct RelayPairingRequest: Equatable, Sendable {
    public var pairingCode: String
    public var deviceName: String
    /// true 表示 app 認得待核准流程(中繼路徑永遠不自動核准)。
    public var deviceApproval: Bool
    /// 對這支裝置亂數的承諾(64 位小寫 hex)。
    public var commitment: String?

    public init(pairingCode: String, deviceName: String, deviceApproval: Bool = true, commitment: String? = nil) {
        self.pairingCode = pairingCode
        self.deviceName = deviceName
        self.deviceApproval = deviceApproval
        self.commitment = commitment
    }
}

/// `failed` 的原因。
public enum RelayPairingFailure: String, Equatable, Sendable {
    case invalidPairingCode = "invalid_pairing_code"
    /// 猜測太頻繁;帶還要等幾毫秒。
    case rateLimited = "rate_limited"
    /// 主機上沒有已核准的裝置:先在主機上用 `purrdr` 配對第一台。
    case noApprovedDevice = "no_approved_device"
    /// 主機上有已核准的裝置,但都是唯讀(沒人能核准新裝置;purrdr.host#312):在主機產生非唯讀的配對碼,或改用 SSH 配對。
    case noApproverAvailable = "no_approver_available"
    case unsupportedVersion = "unsupported_version"
    case invalidMessage = "invalid_message"
    case pairingUnavailable = "pairing_unavailable"
}

/// 種類 12 的內容:主機送來的原樣。舊主機在待核准帶的驗證碼不解出來,app 沒有地方拿得到它。
public enum RelayPairingHostStatus: Equatable, Sendable {
    /// `hostNonce` 是主機的亂數;舊主機沒有。
    case pending(hostNonce: PairingNonce?, expiresAt: String, approvalID: String? = nil)
    case approved(deviceToken: String?, appKey: String? = nil)
    case denied
    case expired
    case failed(RelayPairingFailure, retryAfterMs: Int?)
}

/// 配對進行到哪裡(`RelayPairingClient.pair` 的串流)。
public enum RelayPairingStatus: Equatable, Sendable {
    /// 待核准:驗證碼由這支新裝置自己算出,只顯示在這裡,等已核准的裝置或主機終端機輸入;`expiresAt` 是 RFC 3339 UTC 原文。
    case pending(verificationCode: String, expiresAt: String, approvalID: String? = nil)
    /// 已核准:`deviceToken` 與這台裝置專屬的 `appKey`(64 位小寫 hex)只在這一則出現一次;沒帶(舊主機的相容形)就只知道核准。
    case approved(deviceToken: String?, appKey: String? = nil)
    case denied
    case expired
    case failed(RelayPairingFailure, retryAfterMs: Int?)

    /// 這則之後主機不會再送狀態(連線會被主機結束)。
    public var isTerminal: Bool {
        if case .pending = self { return false }
        return true
    }
}

public enum RelayPairingDecodeError: Error, Equatable, Sendable {
    /// 種類 byte 不是預期的(11、12 或 13)。
    case wrongKind
    case unsupportedVersion
    case malformed
}

/// 種類 11、12、13 的明文 `[種類 1 byte][UTF-8 JSON]` 編碼與解碼;JSON 一律帶 `"v":1` 且排第一個,欄位順序與主機相同。
public enum RelayPairingCodec {
    public static let requestKind: UInt8 = 11
    public static let statusKind: UInt8 = 12
    public static let revealKind: UInt8 = 13
    private static let version = 1

    public static func encode(_ request: RelayPairingRequest) -> Data {
        var json = #"{"v":1,"pairing_code":\#(string(request.pairingCode)),"device_name":\#(string(request.deviceName)),"device_approval":\#(request.deviceApproval)"#
        if let commitment = request.commitment { json += #","commitment":\#(string(commitment))"# }
        return Data([requestKind]) + Data((json + "}").utf8)
    }

    /// 種類 13:揭露承諾過的亂數。
    public static func encode(reveal deviceNonce: PairingNonce) -> Data {
        Data([revealKind]) + Data(#"{"v":1,"device_nonce":"\#(deviceNonce.hex)"}"#.utf8)
    }

    /// 主機端的編碼;app 只在測試的假主機用。
    public static func encode(_ status: RelayPairingHostStatus) -> Data {
        var json = #"{"v":1,"status":"#
        switch status {
        case .pending(let hostNonce, let expires, let approvalID):
            json += #""pending""#
            if let hostNonce { json += #","host_nonce":\#(string(hostNonce.hex))"# }
            json += #","expires_at":\#(string(expires))"#
            if let approvalID { json += #","approval_id":\#(string(approvalID))"# }
        case .approved(let token, let appKey):
            json += #""approved""#
            if let token { json += #","device_token":\#(string(token))"# }
            if let appKey { json += #","app_key":\#(string(appKey))"# }
        case .denied: json += #""denied""#
        case .expired: json += #""expired""#
        case .failed(let reason, let retryAfter):
            json += #""failed","reason":\#(string(reason.rawValue))"#
            if let retryAfter { json += #","retry_after_ms":\#(retryAfter)"# }
        }
        return Data([statusKind]) + Data((json + "}").utf8)
    }

    /// 主機端的解碼;app 只在測試的假主機用。
    public static func decodeRequest(_ plaintext: Data) throws -> RelayPairingRequest {
        let object = try object(in: plaintext, kind: requestKind)
        guard let code = object["pairing_code"] as? String, let name = object["device_name"] as? String,
              let approval = object["device_approval"] as? Bool
        else { throw RelayPairingDecodeError.malformed }
        var commitment: String?
        if let raw = object["commitment"] { commitment = try nonce(raw).hex }
        return RelayPairingRequest(pairingCode: code, deviceName: name, deviceApproval: approval, commitment: commitment)
    }

    /// 主機端的解碼;app 只在測試的假主機用。
    public static func decodeReveal(_ plaintext: Data) throws -> PairingNonce {
        try nonce(object(in: plaintext, kind: revealKind)["device_nonce"])
    }

    /// 64 位小寫 hex;`null`、長度或字元不對是格式錯誤,不當成沒帶。
    private static func nonce(_ value: Any?) throws -> PairingNonce {
        guard let text = value as? String, let nonce = PairingNonce(hex: text) else { throw RelayPairingDecodeError.malformed }
        return nonce
    }

    public static func decodeStatus(_ plaintext: Data) throws -> RelayPairingHostStatus {
        let object = try object(in: plaintext, kind: statusKind)
        guard let status = object["status"] as? String else { throw RelayPairingDecodeError.malformed }
        switch status {
        case "pending":
            guard let expires = object["expires_at"] as? String else { throw RelayPairingDecodeError.malformed }
            let hostNonce = try object["host_nonce"].map(nonce)
            var approvalID: String?
            if let raw = object["approval_id"] {
                guard let text = raw as? String else { throw RelayPairingDecodeError.malformed }
                approvalID = text
            }
            return .pending(hostNonce: hostNonce, expiresAt: expires, approvalID: approvalID)
        case "approved":
            var token: String?
            if let raw = object["device_token"] {
                guard let text = raw as? String else { throw RelayPairingDecodeError.malformed }
                token = text
            }
            var appKey: String?
            if let raw = object["app_key"] {
                guard let text = raw as? String else { throw RelayPairingDecodeError.malformed }
                appKey = text
            }
            return .approved(deviceToken: token, appKey: appKey)
        case "denied": return .denied
        case "expired": return .expired
        case "failed":
            guard let text = object["reason"] as? String, let reason = RelayPairingFailure(rawValue: text)
            else { throw RelayPairingDecodeError.malformed }
            var retryAfter: Int?
            if let raw = object["retry_after_ms"] {
                guard let number = raw as? NSNumber, let value = Int(exactly: number.int64Value) else { throw RelayPairingDecodeError.malformed }
                retryAfter = value
            }
            return .failed(reason, retryAfterMs: retryAfter)
        default: throw RelayPairingDecodeError.malformed
        }
    }

    /// 種類、JSON、版本依序檢查(與向量的 `result` 一致:種類不符先於格式,格式先於版本)。
    private static func object(in plaintext: Data, kind: UInt8) throws -> [String: Any] {
        guard let first = plaintext.first else { throw RelayPairingDecodeError.malformed }
        guard first == kind else { throw RelayPairingDecodeError.wrongKind }
        guard let object = try? JSONSerialization.jsonObject(with: plaintext.dropFirst()) as? [String: Any],
              let number = object["v"] as? NSNumber
        else { throw RelayPairingDecodeError.malformed }
        guard number.intValue == version else { throw RelayPairingDecodeError.unsupportedVersion }
        return object
    }

    private static func string(_ text: String) -> String {
        guard let data = try? JSONEncoder().encode(text), let encoded = String(data: data, encoding: .utf8) else { return "\"\"" }
        return encoded.replacingOccurrences(of: "\\/", with: "/")
    }
}
