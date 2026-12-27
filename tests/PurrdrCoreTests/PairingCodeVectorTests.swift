import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 配對驗證碼對拍 purrdr.host 的 `fixtures/https-pairing-code/` 與 `fixtures/relay-pairing-code/`。
@Suite("配對驗證碼:對拍 purrdr.host 的測試向量")
struct PairingCodeVectorTests {
    private static func root(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func bytes(_ hex: Any?) throws -> Data {
        let text = Array(try #require(hex as? String))
        return Data(stride(from: 0, to: text.count - 1, by: 2).compactMap { UInt8(String(text[$0...($0 + 1)]), radix: 16) })
    }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    @Test("位址的標準形式:每個案例與向量相同,算不出來的是 nil")
    func canonicalAddresses() throws {
        let cases = try #require(Self.root(Fixtures.httpsPairingCodeVectors())["addresses"] as? [[String: Any]])
        #expect(cases.count >= 44)
        for entry in cases {
            let address = try #require(entry["address"] as? String)
            #expect(HTTPSPairingAddress.canonical(address) == entry["canonical_address"] as? String, Comment(rawValue: address))
        }
    }

    @Test("HTTPS:綁定值、承諾與驗證碼")
    func httpsDerivations() throws {
        let cases = try #require(Self.root(Fixtures.httpsPairingCodeVectors())["derivations"] as? [[String: Any]])
        #expect(cases.count >= 5)
        for entry in cases {
            let name = Comment(rawValue: try #require(entry["name"] as? String))
            let address = try #require(entry["address"] as? String)
            let pin = (entry["tls_fingerprint"] as? String).flatMap(TLSKeyFingerprint.init(base64URL:))
            #expect((pin == nil) == (entry["tls_fingerprint"] is NSNull), name)
            let deviceNonce = try #require(PairingNonce(hex: entry["device_nonce"] as? String ?? ""))
            let hostNonce = try #require(PairingNonce(hex: entry["host_nonce"] as? String ?? ""))

            #expect(HTTPSPairingAddress.canonical(address) == entry["canonical_address"] as? String, name)
            let binding = try #require(HTTPSPairingCode.binding(address: address, tlsPin: pin))
            #expect(Self.hex(binding) == entry["binding"] as? String, name)
            #expect(Self.hex(HTTPSPairingCode.commitment(binding: binding, deviceNonce: deviceNonce)) == entry["commitment"] as? String, name)
            #expect(
                HTTPSPairingCode.verificationCode(binding: binding, deviceNonce: deviceNonce, hostNonce: hostNonce)
                    == entry["verification_code"] as? String, name)
        }
    }

    @Test("中繼:承諾與驗證碼")
    func relayDerivations() throws {
        let cases = try #require(Self.root(Fixtures.relayPairingCodeVectors())["derivations"] as? [[String: Any]])
        #expect(cases.count >= 3)
        for entry in cases {
            let name = Comment(rawValue: try #require(entry["name"] as? String))
            let handshakeHash = try Self.bytes(entry["handshake_hash"])
            let deviceNonce = try #require(PairingNonce(hex: entry["device_nonce"] as? String ?? ""))
            let hostNonce = try #require(PairingNonce(hex: entry["host_nonce"] as? String ?? ""))

            #expect(
                Self.hex(RelayPairingCode.commitment(handshakeHash: handshakeHash, deviceNonce: deviceNonce)) == entry["commitment"] as? String, name)
            #expect(
                RelayPairingCode.verificationCode(handshakeHash: handshakeHash, deviceNonce: deviceNonce, hostNonce: hostNonce)
                    == entry["verification_code"] as? String, name)
        }
    }

    @Test("中繼:種類 11 承諾、12 主機亂數、13 揭露的明文位元組")
    func relayMessages() throws {
        let cases = try #require(Self.root(Fixtures.relayPairingCodeVectors())["messages"] as? [[String: Any]])
        #expect(cases.count >= 3)
        for entry in cases {
            let name = Comment(rawValue: try #require(entry["name"] as? String))
            let plaintext = try Self.bytes(entry["plaintext"])
            switch entry["kind"] as? Int {
            case 11: #expect(RelayPairingCodec.encode(try RelayPairingCodec.decodeRequest(plaintext)) == plaintext, name)
            case 12: #expect(RelayPairingCodec.encode(try RelayPairingCodec.decodeStatus(plaintext)) == plaintext, name)
            case 13: #expect(RelayPairingCodec.encode(reveal: try RelayPairingCodec.decodeReveal(plaintext)) == plaintext, name)
            default: Issue.record("沒見過的種類")
            }
        }
    }

    @Test("中繼:格式錯誤的承諾、主機亂數與揭露都解不開")
    func relayMalformedMessages() throws {
        let cases = try #require(Self.root(Fixtures.relayPairingCodeVectors())["malformed"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for entry in cases {
            let name = Comment(rawValue: try #require(entry["name"] as? String))
            let plaintext = try Self.bytes(entry["plaintext"])
            let expected: RelayPairingDecodeError = entry["result"] as? String == "unsupported_version" ? .unsupportedVersion : .malformed
            #expect(throws: expected, name) {
                switch entry["kind"] as? Int {
                case 11: _ = try RelayPairingCodec.decodeRequest(plaintext)
                case 12: _ = try RelayPairingCodec.decodeStatus(plaintext)
                default: _ = try RelayPairingCodec.decodeReveal(plaintext)
                }
            }
        }
    }

    @Test("亂數只收 64 位小寫 hex,印出來時遮蔽")
    func nonceFormat() {
        #expect(PairingNonce(hex: String(repeating: "ab", count: 32)) != nil)
        #expect(PairingNonce(hex: String(repeating: "AB", count: 32)) == nil)
        #expect(PairingNonce(hex: String(repeating: "ab", count: 31)) == nil)
        #expect(PairingNonce(bytes: Data(repeating: 1, count: 31)) == nil)
        #expect(PairingNonce.random() != PairingNonce.random())
        #expect("\(PairingHostSide.hostNonce)" == "PairingNonce(<redacted>)")
    }
}
