import Foundation

/// 中繼模式(Relay Mode,GLOSSARY)主機的連線設定(#979、purrdr.host#ADR-0027、purrdr.host#ADR-0032)。
///
/// 只放**不是祕密**的東西:房間 id(主機中繼金鑰的雜湊)、主機身分釘選、中繼服務網址。
/// 主機中繼金鑰只在主機上;這台裝置的 app 金鑰與裝置權杖另存 Keychain。所以主機同步與分享連結都不需要、也不帶這個型別。
public struct RelayAddress: Sendable, Hashable, Codable {
    /// 房間 id:主機中繼金鑰的 SHA-256(32 bytes,64 位小寫 hex)。
    public let keyHash: String
    /// 主機身分釘選:第一次配對時記下的 Noise 靜態公鑰(X25519,32 bytes,64 位小寫 hex)。之後每次握手都要對得上,不符一律擋下、不能略過。
    public let hostPublicKey: String
    /// 這台主機用的中繼服務網址(`https://<網域>[:<埠>]`,來自配對 QR)。舊版設定沒有,連線時要求重新設定。
    public let relayURL: String?

    public init?(keyHash: String, hostPublicKey: String, relayURL: String? = nil) {
        guard Self.isLowercaseHex(keyHash, bytes: 32), Self.isLowercaseHex(hostPublicKey, bytes: 32) else { return nil }
        if let relayURL, RelayServiceURL.validatedHTTPS(relayURL) == nil { return nil }
        self.keyHash = keyHash
        self.hostPublicKey = hostPublicKey
        self.relayURL = relayURL
    }

    private static func isLowercaseHex(_ text: String, bytes: Int) -> Bool {
        text.utf8.count == bytes * 2 && text.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// 連線用的 `wss://` 網址;沒有記網址(舊設定)是 `nil`。
    public var webSocketURL: URL? { RelayServiceURL.webSocketURL(fromHTTPS: relayURL) }

    /// 釘住的主機公鑰原始位元組。
    public var hostPublicKeyData: Data { HostIdentityVerifier.bytes(hex: hostPublicKey) ?? Data() }

    private enum CodingKeys: String, CodingKey {
        case keyHash, hostPublicKey, relayURL
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keyHash = try container.decode(String.self, forKey: .keyHash)
        let hostPublicKey = try container.decode(String.self, forKey: .hostPublicKey)
        let relayURL = try container.decodeIfPresent(String.self, forKey: .relayURL)
        guard let address = RelayAddress(keyHash: keyHash, hostPublicKey: hostPublicKey, relayURL: relayURL) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "中繼設定的雜湊、公鑰或網址格式不對"))
        }
        self = address
    }
}
