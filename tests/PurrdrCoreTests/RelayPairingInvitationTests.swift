import Foundation
import PurrdrHTTPS
import Testing

@Suite("純中繼配對:QR 連結的邊界")
struct RelayPairingInvitationTests {
    private static let hash = String(repeating: "ab", count: 32)
    private static let fingerprint = String(repeating: "cd", count: 32)
    private static let base = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA"

    private func invitation(_ text: String) -> RelayPairingInvitation? {
        guard let url = URL(string: text) else { return nil }
        return RelayPairingInvitation(link: url)
    }

    @Test("兩個欄位只出現一個:當成沒有中繼欄位(退回 HTTPS 配對)")
    func onlyOneRelayFieldIsIgnored() throws {
        let hashOnly = try #require(invitation(Self.base + "&relay_key_hash=" + Self.hash))
        let fingerprintOnly = try #require(invitation(Self.base + "&host_fingerprint=" + Self.fingerprint))

        #expect(hashOnly.relay == nil)
        #expect(fingerprintOnly.relay == nil)
    }

    @Test("欄位不是 64 位 hex:當成沒有中繼欄位")
    func malformedHexIsIgnored() throws {
        let short = try #require(invitation(Self.base + "&relay_key_hash=abcd&host_fingerprint=" + Self.fingerprint))
        let junk = String(repeating: "zz", count: 32)
        let notHex = try #require(invitation(Self.base + "&relay_key_hash=" + junk + "&host_fingerprint=" + Self.fingerprint))

        #expect(short.relay == nil)
        #expect(notHex.relay == nil)
    }

    @Test("大寫 hex 正規化成小寫")
    func uppercaseHexIsLowercased() throws {
        let link = Self.base + "&relay_key_hash=" + Self.hash.uppercased() + "&host_fingerprint=" + Self.fingerprint.uppercased()
        let parsed = try #require(invitation(link))

        #expect(parsed.relay?.keyHash == Self.hash)
        #expect(parsed.relay?.hostFingerprint == Self.fingerprint)
    }

    @Test("不是配對連結,或缺位址或配對碼:解析失敗")
    func invalidLinks() {
        #expect(invitation("purrdr://settings") == nil)
        #expect(invitation("https://example.com/pair?address=x&code=y") == nil)
        #expect(invitation("purrdr://pair?code=K7QM-2XPA") == nil)
        #expect(invitation("purrdr://pair?address=https%3A%2F%2Fa.example") == nil)
    }
}
