import Crypto
import Foundation
import PurrdrNotificationContent

// 純中繼配對的格式(#1044、purrdr.host ADR-0030):QR 連結的中繼欄位,以及握手後的兩種加密訊息——
// 種類 11 配對請求(app → 主機)與種類 12 配對狀態(主機 → app)。沒有 I/O,位元組與 purrdr.host 的
// `fixtures/relay-pairing/vectors.json` 對拍(`RelayPairingVectorTests`)。

/// 配對 QR／連結:`purrdr://pair?address=…&code=…[&relay_key_hash=<64hex>&host_fingerprint=<64hex>]`。
public struct RelayPairingInvitation: Equatable, Sendable {
    /// 中繼欄位;兩個一起出現且格式正確才有值,否則是 `nil`(退回既有的 HTTPS 或 SSH 配對)。
    public struct Relay: Equatable, Sendable {
        /// 中繼配對金鑰的 SHA-256(小寫 hex,64 字元);向後台領憑證、找到主機的房間。
        public let keyHash: String
        /// 主機 Noise 靜態公鑰的 SHA-256(小寫 hex,64 字元);握手前釘住。
        public let hostFingerprint: String
    }

    public let address: String
    public let pairingCode: String
    public let relay: Relay?

    /// 不是 `purrdr://pair` 或缺位址、配對碼時回 `nil`。
    public init?(link: URL) {
        guard let scheme = link.scheme?.lowercased(), AppIdentity.current.acceptedLinkSchemes.contains(scheme), link.host?.lowercased() == "pair",
              let components = URLComponents(url: link, resolvingAgainstBaseURL: false)
        else { return nil }
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value, values[item.name] == nil { values[item.name] = value }
        }
        guard let address = values["address"], !address.isEmpty, let code = values["code"], !code.isEmpty else { return nil }
        self.address = address
        pairingCode = code
        if let keyHash = Self.hex64(values["relay_key_hash"]), let fingerprint = Self.hex64(values["host_fingerprint"]) {
            relay = Relay(keyHash: keyHash, hostFingerprint: fingerprint)
        } else {
            relay = nil
        }
    }

    private static func hex64(_ text: String?) -> String? {
        guard let text, text.utf8.count == 64 else { return nil }
        let lowered = text.lowercased()
        guard lowered.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else { return nil }
        return lowered
    }

    /// 主機 Noise 靜態公鑰(32 bytes 原始位元組)的指紋:SHA-256,小寫 hex。
    public static func fingerprint(ofHostPublicKey key: Data) -> String {
        SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined()
    }
}

/// 種類 11 的內容。
public struct RelayPairingRequest: Equatable, Sendable {
    public var pairingCode: String
    public var deviceName: String
    /// true 表示 app 認得待核准流程(中繼路徑永遠不自動核准)。
    public var deviceApproval: Bool

    public init(pairingCode: String, deviceName: String, deviceApproval: Bool = true) {
        self.pairingCode = pairingCode
        self.deviceName = deviceName
        self.deviceApproval = deviceApproval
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

/// 種類 12 的內容。
public enum RelayPairingStatus: Equatable, Sendable {
    /// 待核准:驗證碼只顯示在這支新裝置,等已核准的裝置輸入;`expiresAt` 是 RFC 3339 UTC 原文。
    case pending(verificationCode: String, expiresAt: String)
    /// 已核准:`deviceToken` 只在這一則出現一次;沒帶(舊解碼端的相容形)就只知道核准。
    case approved(deviceToken: String?)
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
    /// 種類 byte 不是預期的(11 或 12)。
    case wrongKind
    case unsupportedVersion
    case malformed
}

/// 種類 11、12 的明文 `[種類 1 byte][UTF-8 JSON]` 編碼與解碼;JSON 一律帶 `"v":1` 且排第一個,欄位順序與主機相同。
public enum RelayPairingCodec {
    public static let requestKind: UInt8 = 11
    public static let statusKind: UInt8 = 12
    private static let version = 1

    public static func encode(_ request: RelayPairingRequest) -> Data {
        let json = #"{"v":1,"pairing_code":\#(string(request.pairingCode)),"device_name":\#(string(request.deviceName)),"device_approval":\#(request.deviceApproval)}"#
        return Data([requestKind]) + Data(json.utf8)
    }

    /// 主機端的編碼;app 只在測試的假主機用。
    public static func encode(_ status: RelayPairingStatus) -> Data {
        var json = #"{"v":1,"status":"#
        switch status {
        case .pending(let code, let expires):
            json += #""pending","verification_code":\#(string(code)),"expires_at":\#(string(expires))"#
        case .approved(let token):
            json += #""approved""#
            if let token { json += #","device_token":\#(string(token))"# }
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
        return RelayPairingRequest(pairingCode: code, deviceName: name, deviceApproval: approval)
    }

    public static func decodeStatus(_ plaintext: Data) throws -> RelayPairingStatus {
        let object = try object(in: plaintext, kind: statusKind)
        guard let status = object["status"] as? String else { throw RelayPairingDecodeError.malformed }
        switch status {
        case "pending":
            guard let code = object["verification_code"] as? String, let expires = object["expires_at"] as? String
            else { throw RelayPairingDecodeError.malformed }
            return .pending(verificationCode: code, expiresAt: expires)
        case "approved":
            if let raw = object["device_token"] {
                guard let token = raw as? String else { throw RelayPairingDecodeError.malformed }
                return .approved(deviceToken: token)
            }
            return .approved(deviceToken: nil)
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
