import Crypto
import Foundation

/// HTTPS 主機的身分釘選(0.58.0、raychiutw/purrdr.host#204):首次配對時記下主機服務的簽章公鑰(Ed25519),
/// 之後每次握手都要求主機用同一把金鑰簽下 app 當次的隨機挑戰;金鑰不同或簽章不對就擋下。
/// 釘選的是簽章公鑰本身(不是憑證、也不是位址),所以主機換網址或重裝 TLS 都不受影響。
public struct HostIdentityPin: Sendable, Hashable, Codable {
    /// 簽章公鑰(Ed25519,32 位元組),小寫十六進位。
    public let signingPublicKey: String

    /// 公鑰不是 32 位元組的小寫十六進位時回 `nil`。
    public init?(signingPublicKey: String) {
        guard Self.rawKey(from: signingPublicKey) != nil else { return nil }
        self.signingPublicKey = signingPublicKey
    }

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard let pin = HostIdentityPin(signingPublicKey: value) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "不是 32 位元組的十六進位公鑰"))
        }
        self = pin
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(signingPublicKey)
    }

    /// 給使用者比對的指紋(公鑰的 SHA-256,與 SSH 主機身分確認畫面同一種呈現)。
    public var fingerprint: HostKeyFingerprint {
        HostKeyFingerprint(wireEncodedKey: Self.rawKey(from: signingPublicKey) ?? Data())
    }

    static func rawKey(from hex: String) -> Data? {
        guard hex == hex.lowercased(), let data = Data(hexString: hex), data.count == 32 else { return nil }
        return data
    }
}

/// 握手時比對主機身分的規則(純函式,不連線)。
public enum HostIdentityCheck {
    /// 簽章訊息的網域前綴(後面接一個 NUL 位元組,再接挑戰與 Noise 公鑰);與主機服務一致。
    static let domain = Data("purrdr-host-identity-v1".utf8) + [0]

    public enum Outcome: Sendable, Equatable {
        /// 主機沒有回報身分(舊版主機服務):維持現狀,不釘選也不擋。
        case unsupported
        /// 簽章正確,而且與已釘選的公鑰相同。
        case verified
        /// 簽章正確,但還沒有釘選:呼叫端記下它。
        case firstSeen(HostIdentityPin)
        /// 簽章正確,但公鑰與已釘選的不同:擋下。
        case changed(presented: HostIdentityPin, pinned: HostIdentityPin)
        /// 簽章不對、缺簽章或格式壞掉:擋下(不論有沒有釘選)。
        case invalid
    }

    /// - Parameters:
    ///   - identity: `welcome.host_identity`;`nil` 是主機沒有這個功能。
    ///   - challenge: app 這次連線送出的挑戰位元組。
    ///   - pinned: 這台主機已釘選的公鑰;`nil` 是還沒有。
    public static func evaluate(
        identity: HostServiceProtocol.HostIdentity?, challenge: Data, pinned: HostIdentityPin?
    ) -> Outcome {
        guard let identity else { return .unsupported }
        guard let presented = HostIdentityPin(signingPublicKey: identity.signingPublicKey),
            let keyBytes = HostIdentityPin.rawKey(from: identity.signingPublicKey),
            let noise = Data(hexString: identity.noisePublicKey), noise.count == 32,
            let signatureHex = identity.challengeSignature, let signature = Data(hexString: signatureHex), signature.count == 64,
            let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyBytes),
            key.isValidSignature(signature, for: domain + challenge + noise)
        else { return .invalid }
        guard let pinned else { return .firstSeen(presented) }
        return presented == pinned ? .verified : .changed(presented: presented, pinned: pinned)
    }
}

extension Data {
    /// 十六進位字串;長度為奇數或含其他字元回 `nil`。
    package init?(hexString: String) {
        guard hexString.utf8.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hexString.utf8.count / 2)
        var iterator = hexString.utf8.makeIterator()
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: c - 48
            case 97...102: c - 87
            case 65...70: c - 55
            default: nil
            }
        }
        while let high = iterator.next(), let low = iterator.next() {
            guard let h = nibble(high), let l = nibble(low) else { return nil }
            bytes.append(h << 4 | l)
        }
        self.init(bytes)
    }

    package var lowercaseHex: String { map { String(format: "%02x", $0) }.joined() }
}
