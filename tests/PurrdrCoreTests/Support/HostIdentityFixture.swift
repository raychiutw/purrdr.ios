import Crypto
import Foundation
@testable import PurrdrCore

/// 假主機服務的身分(0.58.0):固定種子的 Ed25519 簽章金鑰與 Noise 公鑰,照協定規則對 hello 的挑戰簽章。
struct HostIdentityFixture: Sendable {
    private let signing: Curve25519.Signing.PrivateKey
    let noisePublicKey: Data
    /// 簽章時改用別的挑戰(模擬重放舊簽章)。
    var signsWrongChallenge = false
    /// 不帶簽章(模擬主機沒簽)。
    var omitsSignature = false

    init(seed: UInt8 = 1) {
        signing = try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: seed, count: 32))
        noisePublicKey = Data(repeating: seed &+ 100, count: 32)
    }

    var pin: HostIdentityPin { HostIdentityPin(signingPublicKey: signing.publicKey.rawRepresentation.lowercaseHex)! }

    func signature(for challenge: Data) -> Data {
        try! signing.signature(for: HostIdentityCheck.domain + challenge + noisePublicKey)
    }

    func identity(challenge: Data?) -> HostServiceProtocol.HostIdentity {
        let signed = signsWrongChallenge ? Data(repeating: 0xAB, count: 32) : challenge
        let signatureHex = omitsSignature ? nil : signed.map { signature(for: $0).lowercaseHex }
        return .init(
            noisePublicKey: noisePublicKey.lowercaseHex, signingPublicKey: signing.publicKey.rawRepresentation.lowercaseHex,
            challengeSignature: signatureHex)
    }

    /// `welcome.host_identity` 的 JSON 值。
    func welcomeValue(challengeHex: String?) -> [String: Any] {
        let identity = identity(challenge: challengeHex.flatMap { Data(hexString: $0) })
        var value: [String: Any] = ["noise_public_key": identity.noisePublicKey, "signing_public_key": identity.signingPublicKey]
        if let signature = identity.challengeSignature { value["challenge_signature"] = signature }
        return value
    }
}
