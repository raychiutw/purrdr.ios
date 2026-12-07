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

    package static func bytes(hex: String) -> Data? {
        let digits = Array(hex.utf8)
        guard digits.count.isMultiple(of: 2) else { return nil }
        var result = Data()
        result.reserveCapacity(digits.count / 2)
        for position in stride(from: 0, to: digits.count, by: 2) {
            guard let high = nibble(digits[position]), let low = nibble(digits[position + 1]) else { return nil }
            result.append(high << 4 | low)
        }
        return result
    }

    /// 只收 ASCII 十六進位字元(不依賴 Character 步進,多位元組字元不會讓位元組數與字元數對不上)。
    private static func nibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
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
