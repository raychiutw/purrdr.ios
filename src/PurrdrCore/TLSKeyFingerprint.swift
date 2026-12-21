import Foundation

/// 主機 TLS 公鑰的指紋:憑證裡 SubjectPublicKeyInfo(DER)的 SHA-256,32 位元組(purrdr.host ADR-0036)。
///
/// 配對連結的 `tf` 以 base64url(無填充,43 字元)帶來;app 釘住它,之後只認這把公鑰、不經系統 CA。
public struct TLSKeyFingerprint: Sendable, Hashable, Codable, CustomStringConvertible {
    /// 32 位元組的 SHA-256。
    public let digest: Data

    /// 要正好 32 位元組。
    public init?(digest: Data) {
        guard digest.count == 32 else { return nil }
        self.digest = digest
    }

    /// 43 字元的 base64url(無填充);長度、字元集或不是唯一正規形式(尾端位元非零)都回 `nil`。
    public init?(base64URL text: String) {
        guard text.utf8.count == 43,
              text.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5a) || ($0 >= 0x61 && $0 <= 0x7a) || $0 == 0x2d || $0 == 0x5f })
        else { return nil }
        let standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        guard let data = Data(base64Encoded: standard), let fingerprint = Self(digest: data), fingerprint.base64URL == text else { return nil }
        self = fingerprint
    }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let fingerprint = Self(base64URL: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a TLS key fingerprint"))
        }
        self = fingerprint
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(base64URL)
    }

    /// 無填充的 base64url(43 字元)。
    public var base64URL: String {
        digest.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 小寫 hex(64 字元)。
    public var hex: String { digest.lowercaseHex }

    public var description: String { "TLS:\(hex.prefix(16))…" }
}
