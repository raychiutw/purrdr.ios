import Crypto
import Foundation
import PurrdrCore
import Testing

@Suite("主機身分驗證")
struct HostIdentityVerifierTests {
    private static let challenge = String(repeating: "ab", count: 16)
    private static let noiseKey = String(repeating: "cd", count: 32)

    private static func hex(_ data: some Sequence<UInt8>) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private static func data(hex: String) -> Data {
        var bytes = [UInt8]()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return Data(bytes)
    }

    /// 依協定寫的簽章訊息:`purrdr-host-identity-v1` + NUL + 挑戰 + Noise 公鑰。
    static func signed(by key: Curve25519.Signing.PrivateKey, challenge: String = challenge) throws -> HostServiceProtocol.HostIdentity {
        var message = Data("purrdr-host-identity-v1".utf8)
        message.append(0)
        message.append(data(hex: challenge))
        message.append(data(hex: noiseKey))
        let signature = try key.signature(for: message)
        return .init(noisePublicKey: noiseKey, signingPublicKey: hex(key.publicKey.rawRepresentation), challengeSignature: hex(signature))
    }

    @Test("簽章正確:回傳簽章公鑰的指紋")
    func validSignature() throws {
        let key = Curve25519.Signing.PrivateKey()
        let fingerprint = try HostIdentityVerifier.verify(identity: Self.signed(by: key), challenge: Self.challenge)
        #expect(fingerprint == HostKeyFingerprint(rawPublicKey: key.publicKey.rawRepresentation))
    }

    @Test("簽章是別把金鑰簽的:丟 hostIdentityInvalid")
    func wrongSigner() throws {
        var identity = try Self.signed(by: Curve25519.Signing.PrivateKey())
        identity.signingPublicKey = Self.hex(Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        #expect(throws: HostServiceError.hostIdentityInvalid) { try HostIdentityVerifier.verify(identity: identity, challenge: Self.challenge) }
    }

    @Test("簽的是別的挑戰(重放舊簽章):丟 hostIdentityInvalid")
    func replayedChallenge() throws {
        let identity = try Self.signed(by: Curve25519.Signing.PrivateKey(), challenge: String(repeating: "01", count: 16))
        #expect(throws: HostServiceError.hostIdentityInvalid) { try HostIdentityVerifier.verify(identity: identity, challenge: Self.challenge) }
    }

    @Test("有身分卻沒有簽章:丟 hostIdentityInvalid")
    func missingSignature() throws {
        var identity = try Self.signed(by: Curve25519.Signing.PrivateKey())
        identity.challengeSignature = nil
        #expect(throws: HostServiceError.hostIdentityInvalid) { try HostIdentityVerifier.verify(identity: identity, challenge: Self.challenge) }
    }

    @Test("簽章或公鑰欄位含多位元組字元(如 é):丟 hostIdentityInvalid,不當機")
    func multibyteHexFields() throws {
        let valid = try Self.signed(by: Curve25519.Signing.PrivateKey())
        for field in 0..<3 {
            var identity = valid
            switch field {
            case 0: identity.challengeSignature = "é"
            case 1: identity.signingPublicKey = "é" + String(identity.signingPublicKey.dropFirst(2))
            default: identity.noisePublicKey = "ab" + "é"
            }
            #expect(throws: HostServiceError.hostIdentityInvalid) { try HostIdentityVerifier.verify(identity: identity, challenge: Self.challenge) }
        }
        #expect(throws: HostServiceError.hostIdentityInvalid) { try HostIdentityVerifier.verify(identity: valid, challenge: "é") }
    }

    @Test("主機設定存取後保留記下的主機身分;舊資料沒有這個欄位時是 nil")
    func configurationRoundTripsPin() throws {
        var host = HostConfiguration(name: "Studio", hostService: HostServiceAddress("studio.tail1234.ts.net")!)
        let pin = HostKeyFingerprint(rawPublicKey: Data(repeating: 9, count: 32))
        host = host.settingIdentityPin(pin, for: host.currentConnectionID)
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(decoded.currentIdentityPin == pin)

        host = host.settingIdentityPin(nil, for: host.currentConnectionID)
        let legacy = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(legacy.currentIdentityPin == nil)
    }

    @Test("釘選規則:第一次記下、相同通過、不同擋下、主機不再出示就擋下、沒釘也沒身分維持現狀")
    func pinPolicy() {
        let first = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        let other = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
        #expect(HostIdentityPolicy.evaluate(presented: first, pinned: nil) == .remember(first))
        #expect(HostIdentityPolicy.evaluate(presented: first, pinned: first) == .accept)
        #expect(HostIdentityPolicy.evaluate(presented: other, pinned: first) == .reject(.hostIdentityChanged(presented: other, pinned: first)))
        #expect(HostIdentityPolicy.evaluate(presented: nil, pinned: first) == .reject(.hostIdentityMissing(pinned: first)))
        #expect(HostIdentityPolicy.evaluate(presented: nil, pinned: nil) == .accept)
    }
}
