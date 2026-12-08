import Crypto
import Foundation
import PurrdrCore

/// 測試用的主機身分(purrdr.ios#903):扮演主機服務簽 `hello.challenge`。
/// 簽章訊息依協定寫死(`purrdr-host-identity-v1` + NUL + 挑戰 + Noise 公鑰),不引用 app 的驗證程式。
public struct HostIdentityFixture: Sendable {
    public static let noisePublicKey = String(repeating: "cd", count: 32)

    public let key: Curve25519.Signing.PrivateKey
    /// 為 true 時簽章是錯的(模擬冒充)。
    public var tampersSignature: Bool

    public init(key: Curve25519.Signing.PrivateKey = Curve25519.Signing.PrivateKey(), tampersSignature: Bool = false) {
        self.key = key
        self.tampersSignature = tampersSignature
    }

    /// app 會記下的指紋。
    public var fingerprint: HostKeyFingerprint { HostKeyFingerprint(rawPublicKey: key.publicKey.rawRepresentation) }

    public func identity(challenge: String?) -> HostServiceProtocol.HostIdentity {
        let publicKey = Self.hex(key.publicKey.rawRepresentation)
        guard let challenge else { return .init(noisePublicKey: Self.noisePublicKey, signingPublicKey: publicKey) }
        var message = Data("purrdr-host-identity-v1".utf8)
        message.append(0)
        message.append(Self.bytes(challenge))
        message.append(Self.bytes(Self.noisePublicKey))
        let signature = tampersSignature ? Data(count: 64) : ((try? key.signature(for: message)).map { Data($0) } ?? Data(count: 64))
        return .init(noisePublicKey: Self.noisePublicKey, signingPublicKey: publicKey, challengeSignature: Self.hex(signature))
    }

    private static func hex(_ data: some Sequence<UInt8>) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private static func bytes(_ hex: String) -> Data {
        var result = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            result.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        return result
    }
}
