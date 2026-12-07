import Crypto
import Foundation

/// 驗證主機服務在 `welcome.host_identity` 出示的身分(raychiutw/purrdr.host#204、purrdr.ios#903)。
///
/// 簽章是 Ed25519,簽的訊息是 `purrdr-host-identity-v1`、一個 NUL 位元組、app 送的挑戰位元組、Noise 公鑰位元組。
/// 每次連線的挑戰都不同,所以舊簽章無法重放。
public enum HostIdentityVerifier {
    static let domain = "purrdr-host-identity-v1"

    /// 簽章正確回傳簽章公鑰的指紋(釘選用);不正確丟 `HostServiceError.hostIdentityInvalid`。
    public static func verify(identity: HostServiceProtocol.HostIdentity, challenge: String) throws -> HostKeyFingerprint {
        guard let signatureHex = identity.challengeSignature,
              let signature = bytes(hex: signatureHex), let publicKeyBytes = bytes(hex: identity.signingPublicKey),
              let noiseKey = bytes(hex: identity.noisePublicKey), let challengeBytes = bytes(hex: challenge),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyBytes)
        else { throw HostServiceError.hostIdentityInvalid }
        var message = Data(domain.utf8)
        message.append(0)
        message.append(challengeBytes)
        message.append(noiseKey)
        guard publicKey.isValidSignature(signature, for: message) else { throw HostServiceError.hostIdentityInvalid }
        return HostKeyFingerprint(rawPublicKey: publicKeyBytes)
    }

    /// 隨機挑戰(32 位元組,小寫十六進位)。
    public static func makeChallenge() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }

    private static func bytes(hex: String) -> Data? {
        guard hex.utf8.count.isMultiple(of: 2) else { return nil }
        var result = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            result.append(byte)
            index = next
        }
        return result
    }
}

/// 釘選規則:這次出示的身分(沒有是 `nil`)對上已釘的指紋該怎麼辦。
public enum HostIdentityPolicy {
    public enum Decision: Equatable, Sendable {
        /// 通過。
        case accept
        /// 第一次看到:記下這個指紋再通過。
        case remember(HostKeyFingerprint)
        /// 擋下。
        case reject(HostServiceError)
    }

    /// 已釘卻不再出示身分也擋下(否則冒充者只要裝作舊版主機就能繞過);沒釘也沒身分是舊版主機,維持現狀。
    public static func evaluate(presented: HostKeyFingerprint?, pinned: HostKeyFingerprint?) -> Decision {
        switch (presented, pinned) {
        case (nil, nil): .accept
        case (nil, let pinned?): .reject(.hostIdentityMissing(pinned: pinned))
        case (let presented?, nil): .remember(presented)
        case (let presented?, let pinned?):
            presented == pinned ? .accept : .reject(.hostIdentityChanged(presented: presented, pinned: pinned))
        }
    }
}
