import Crypto
import Foundation

/// 手寫的 Noise Protocol Framework(rev 34)`Noise_NKpsk0_25519_ChaChaPoly_SHA256`(#979、purrdr.host#ADR-0027)。
///
/// 沒有 Swift 現成的 Noise 套件,所以只用 swift-crypto 的原語(X25519、ChaChaPoly、SHA-256、HMAC)組合。
/// 實作以 purrdr.host 的 `vectors.json` 逐位元組對拍(`RelayHandshakeVectorTests`),不另外宣稱通用。
/// 只有這個握手型態需要的部分:發起端 NK、PSK 在位置 0;響應端的原語(`package`)只給測試的假主機用。
package enum NoiseError: Error, Equatable {
    case invalidMessage
    case decryptionFailed
}

package struct NoiseCipherState: Sendable {
    private let key: SymmetricKey
    private var nonce: UInt64 = 0

    package init(key: SymmetricKey) { self.key = key }

    private func nonceBytes() throws -> ChaChaPoly.Nonce {
        // Noise 的 ChaChaPoly:4 個 0 位元組接 64 位元小端計數器。
        var bytes = Data(count: 4)
        withUnsafeBytes(of: nonce.littleEndian) { bytes.append(contentsOf: $0) }
        return try ChaChaPoly.Nonce(data: bytes)
    }

    package mutating func encrypt(_ plaintext: Data, associatedData: Data = Data()) throws -> Data {
        guard nonce != .max else { throw NoiseError.invalidMessage }
        let box = try ChaChaPoly.seal(plaintext, using: key, nonce: nonceBytes(), authenticating: associatedData)
        nonce += 1
        return box.ciphertext + box.tag
    }

    package mutating func decrypt(_ ciphertext: Data, associatedData: Data = Data()) throws -> Data {
        guard ciphertext.count >= 16, nonce != .max else { throw NoiseError.decryptionFailed }
        do {
            let box = try ChaChaPoly.SealedBox(
                nonce: nonceBytes(), ciphertext: ciphertext.prefix(ciphertext.count - 16), tag: ciphertext.suffix(16))
            let plaintext = try ChaChaPoly.open(box, using: key, authenticating: associatedData)
            nonce += 1
            return plaintext
        } catch {
            throw NoiseError.decryptionFailed
        }
    }
}

package struct NoiseSymmetricState: Sendable {
    private(set) package var chainingKey: Data
    private(set) package var hash: Data
    private var cipher: NoiseCipherState?

    package init(protocolName: String) {
        let name = Data(protocolName.utf8)
        // 名稱超過 32 bytes 就雜湊,否則補 0(Noise 規格 5.2)。
        hash = name.count <= 32 ? name + Data(count: 32 - name.count) : Data(SHA256.hash(data: name))
        chainingKey = hash
    }

    private static func hmac(_ key: Data, _ data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    /// HKDF(Noise 規格 4.3),輸出 2 或 3 個 32 bytes。
    private static func hkdf(chainingKey: Data, input: Data, outputs: Int) -> [Data] {
        let temp = hmac(chainingKey, input)
        var results: [Data] = []
        var previous = Data()
        for index in 1...outputs {
            previous = hmac(temp, previous + [UInt8(index)])
            results.append(previous)
        }
        return results
    }

    package mutating func mixHash(_ data: Data) {
        hash = Data(SHA256.hash(data: hash + data))
    }

    package mutating func mixKey(_ input: Data) {
        let output = Self.hkdf(chainingKey: chainingKey, input: input, outputs: 2)
        chainingKey = output[0]
        cipher = NoiseCipherState(key: SymmetricKey(data: output[1]))
    }

    package mutating func mixKeyAndHash(_ input: Data) {
        let output = Self.hkdf(chainingKey: chainingKey, input: input, outputs: 3)
        chainingKey = output[0]
        mixHash(output[1])
        cipher = NoiseCipherState(key: SymmetricKey(data: output[2]))
    }

    package mutating func encryptAndHash(_ plaintext: Data) throws -> Data {
        guard var current = cipher else {
            mixHash(plaintext)
            return plaintext
        }
        let ciphertext = try current.encrypt(plaintext, associatedData: hash)
        cipher = current
        mixHash(ciphertext)
        return ciphertext
    }

    package mutating func decryptAndHash(_ ciphertext: Data) throws -> Data {
        guard var current = cipher else {
            mixHash(ciphertext)
            return ciphertext
        }
        let plaintext = try current.decrypt(ciphertext, associatedData: hash)
        cipher = current
        mixHash(ciphertext)
        return plaintext
    }

    /// 握手結束:(發起端送、發起端收)兩個傳輸密鑰。
    package func split() -> (initiatorToResponder: NoiseCipherState, responderToInitiator: NoiseCipherState) {
        let output = Self.hkdf(chainingKey: chainingKey, input: Data(), outputs: 2)
        return (NoiseCipherState(key: SymmetricKey(data: output[0])), NoiseCipherState(key: SymmetricKey(data: output[1])))
    }
}

/// 傳輸模式:已完成握手的雙向加密。
package struct NoiseTransport: Sendable {
    package let handshakeHash: Data
    private var sending: NoiseCipherState
    private var receiving: NoiseCipherState

    package init(handshakeHash: Data, sending: NoiseCipherState, receiving: NoiseCipherState) {
        self.handshakeHash = handshakeHash
        self.sending = sending
        self.receiving = receiving
    }

    package mutating func encrypt(_ plaintext: Data) throws -> Data { try sending.encrypt(plaintext) }
    package mutating func decrypt(_ ciphertext: Data) throws -> Data { try receiving.decrypt(ciphertext) }
}

/// NKpsk0 的發起端(app):`-> psk, e, es`、`<- e, ee`。
package struct NoiseNKpsk0Initiator {
    package static let protocolName = "Noise_NKpsk0_25519_ChaChaPoly_SHA256"
    private var state: NoiseSymmetricState
    private let ephemeral: Curve25519.KeyAgreement.PrivateKey
    private let remoteStatic: Curve25519.KeyAgreement.PublicKey
    private let psk: Data

    /// - Parameters:
    ///   - ephemeralSecret: 只給測試固定亂數;正式一律 `nil`(每次新產生)。
    package init(prologue: Data, psk: Data, remoteStatic: Data, ephemeralSecret: Data? = nil) throws {
        guard psk.count == 32 else { throw NoiseError.invalidMessage }
        self.psk = psk
        self.remoteStatic = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remoteStatic)
        ephemeral = try ephemeralSecret.map { try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: $0) }
            ?? Curve25519.KeyAgreement.PrivateKey()
        state = NoiseSymmetricState(protocolName: Self.protocolName)
        state.mixHash(prologue)
        state.mixHash(remoteStatic)  // 預先已知的 `<- s`
    }

    package mutating func writeMessage1() throws -> Data {
        state.mixKeyAndHash(psk)  // psk(位置 0)
        let publicKey = ephemeral.publicKey.rawRepresentation
        state.mixHash(publicKey)
        state.mixKey(publicKey)  // 有 PSK 時 `e` 也要 MixKey
        state.mixKey(try Self.agree(ephemeral, remoteStatic))  // es
        return publicKey + (try state.encryptAndHash(Data()))
    }

    package mutating func readMessage2(_ message: Data) throws -> NoiseTransport {
        guard message.count >= 48 else { throw NoiseError.invalidMessage }
        let remoteEphemeralBytes = Data(message.prefix(32))
        let remoteEphemeral = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remoteEphemeralBytes)
        state.mixHash(remoteEphemeralBytes)
        state.mixKey(remoteEphemeralBytes)
        state.mixKey(try Self.agree(ephemeral, remoteEphemeral))  // ee
        _ = try state.decryptAndHash(Data(message.dropFirst(32)))
        let keys = state.split()
        return NoiseTransport(handshakeHash: state.hash, sending: keys.initiatorToResponder, receiving: keys.responderToInitiator)
    }

    package static func agree(_ secret: Curve25519.KeyAgreement.PrivateKey, _ peer: Curve25519.KeyAgreement.PublicKey) throws -> Data {
        // 全 0 的共享值(低階點)當握手失敗。
        let shared = try secret.sharedSecretFromKeyAgreement(with: peer)
        let bytes = shared.withUnsafeBytes { Data($0) }
        guard bytes.contains(where: { $0 != 0 }) else { throw NoiseError.invalidMessage }
        return bytes
    }
}
