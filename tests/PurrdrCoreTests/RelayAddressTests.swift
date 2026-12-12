import Foundation
import PurrdrCore
import Testing

@Suite("中繼主機位址:房間 id、公鑰釘選與中繼服務網址")
struct RelayAddressTests {
    private static let roomID = String(repeating: "ab", count: 32)
    private static let publicKey = String(repeating: "cd", count: 32)

    @Test("記下中繼服務網址,並能換成連線用的 wss 網址")
    func keepsServiceURL() throws {
        let address = try #require(RelayAddress(keyHash: Self.roomID, hostPublicKey: Self.publicKey, relayURL: "https://relay.example.test"))

        #expect(address.relayURL == "https://relay.example.test")
        #expect(address.webSocketURL?.absoluteString == "wss://relay.example.test")
    }

    @Test("網址不合規:位址建不起來")
    func invalidURLIsRejected() {
        #expect(RelayAddress(keyHash: Self.roomID, hostPublicKey: Self.publicKey, relayURL: "http://relay.example.test") == nil)
    }

    @Test("沒有網址的舊設定仍可解碼,但沒有連線用的網址")
    func legacyAddressDecodes() throws {
        let json = #"{"keyHash":"\#(Self.roomID)","hostPublicKey":"\#(Self.publicKey)"}"#
        let address = try JSONDecoder().decode(RelayAddress.self, from: Data(json.utf8))

        #expect(address.relayURL == nil)
        #expect(address.webSocketURL == nil)
    }

    @Test("編碼再解碼:網址保留")
    func roundTrip() throws {
        let address = try #require(RelayAddress(keyHash: Self.roomID, hostPublicKey: Self.publicKey, relayURL: "https://relay.example.test"))
        let decoded = try JSONDecoder().decode(RelayAddress.self, from: JSONEncoder().encode(address))

        #expect(decoded == address)
    }

    @Test("解碼到不合規的網址:當成資料損毀")
    func corruptURLThrows() {
        let json = #"{"keyHash":"\#(Self.roomID)","hostPublicKey":"\#(Self.publicKey)","relayURL":"ftp://x"}"#

        #expect(throws: DecodingError.self) { _ = try JSONDecoder().decode(RelayAddress.self, from: Data(json.utf8)) }
    }
}
