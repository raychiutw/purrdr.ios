import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

@Suite("純中繼配對:QR 連結的邊界")
struct RelayPairingInvitationTests {
    private static let hash = String(repeating: "ab", count: 32)
    private static let fingerprint = String(repeating: "cd", count: 32)
    private static let appKey = String(repeating: "ef", count: 32)
    private static let serviceURL = "https%3A%2F%2Fpurrdr-relay.example.workers.dev"
    /// 四個中繼欄位。
    private static let relayFields =
        "&relay_key_hash=" + hash + "&host_fingerprint=" + fingerprint + "&relay_url=" + serviceURL + "&pairing_app_key=" + appKey
    private static let base = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA"

    private func invitation(_ text: String) -> RelayPairingInvitation? {
        guard let url = URL(string: text) else { return nil }
        return RelayPairingInvitation(link: url)
    }

    @Test("四個中繼欄位都在:取得房間 id、指紋、中繼服務網址與配對用 app 金鑰")
    func parsesAllRelayFields() throws {
        let parsed = try #require(invitation(Self.base + Self.relayFields))

        #expect(parsed.relay?.keyHash == Self.hash)
        #expect(parsed.relay?.hostFingerprint == Self.fingerprint)
        #expect(parsed.relay?.serviceURL == "https://purrdr-relay.example.workers.dev")
        #expect(parsed.relay?.pairingAppKey == Self.appKey)
        #expect(parsed.relay?.credential == RelayCredential(
            url: URL(string: "wss://purrdr-relay.example.workers.dev")!, room: Self.hash, appKey: Self.appKey))
    }

    private static let hashField = "&relay_key_hash=" + hash
    private static let fingerprintField = "&host_fingerprint=" + fingerprint
    private static let urlField = "&relay_url=" + serviceURL
    private static let keyField = "&pairing_app_key=" + appKey
    private static let partialFieldSets: [String] = [
        hashField, fingerprintField, hashField + fingerprintField, hashField + fingerprintField + urlField,
        hashField + fingerprintField + keyField, urlField + keyField,
    ]

    @Test("只有一部分中繼欄位:當成沒有中繼欄位(退回 HTTPS 配對)", arguments: partialFieldSets)
    func partialRelayFieldsAreIgnored(fields: String) throws {
        let parsed = try #require(invitation(Self.base + fields))

        #expect(parsed.relay == nil)
    }

    @Test("欄位格式不對(金鑰不是 64 位 hex、網址不合規):當成沒有中繼欄位")
    func malformedFieldsAreIgnored() throws {
        let junk = String(repeating: "zz", count: 32)
        let badKey = try #require(invitation(Self.base + Self.relayFields.replacingOccurrences(of: Self.appKey, with: junk)))
        let shortHash = try #require(invitation(Self.base + Self.relayFields.replacingOccurrences(of: Self.hash, with: "abcd")))
        let insecure = try #require(invitation(Self.base + Self.relayFields.replacingOccurrences(of: "https%3A", with: "http%3A")))
        let withPath = try #require(invitation(Self.base + Self.relayFields.replacingOccurrences(of: ".dev", with: ".dev%2Fv1")))

        #expect(badKey.relay == nil)
        #expect(shortHash.relay == nil)
        #expect(insecure.relay == nil)
        #expect(withPath.relay == nil)
    }

    @Test("大寫 hex 正規化成小寫")
    func uppercaseHexIsLowercased() throws {
        let link = Self.base + Self.relayFields.replacingOccurrences(of: Self.hash, with: Self.hash.uppercased())
            .replacingOccurrences(of: Self.fingerprint, with: Self.fingerprint.uppercased())
            .replacingOccurrences(of: Self.appKey, with: Self.appKey.uppercased())
        let parsed = try #require(invitation(link))

        #expect(parsed.relay?.keyHash == Self.hash)
        #expect(parsed.relay?.hostFingerprint == Self.fingerprint)
        #expect(parsed.relay?.pairingAppKey == Self.appKey)
    }

    @Test("只靠中繼的主機:address 是空值或缺席,仍可解析;位址是空字串")
    func emptyOrMissingAddressWithRelay() throws {
        let empty = try #require(invitation("purrdr://pair?address=&code=K7QM-2XPA" + Self.relayFields))
        let missing = try #require(invitation("purrdr://pair?code=K7QM-2XPA" + Self.relayFields))

        #expect(empty.address.isEmpty)
        #expect(missing.address.isEmpty)
        #expect(empty.relay != nil)
        #expect(missing.relay != nil)
    }

    @Test("沒有中繼欄位而缺位址:不是可用的連結")
    func missingAddressWithoutRelayIsInvalid() {
        #expect(invitation("purrdr://pair?address=&code=K7QM-2XPA") == nil)
        #expect(invitation("purrdr://pair?code=K7QM-2XPA") == nil)
    }

    @Test("中繼欄位的字串表示不含 app 金鑰")
    func descriptionHidesTheAppKey() throws {
        let parsed = try #require(invitation(Self.base + Self.relayFields))

        #expect(!"\(parsed.relay as Any)".contains(Self.appKey))
        #expect(!String(reflecting: parsed.relay).contains(Self.appKey))
    }

    @Test("不是配對連結,或缺配對碼:解析失敗")
    func invalidLinks() {
        #expect(invitation("purrdr://settings") == nil)
        #expect(invitation("https://example.com/pair?address=x&code=y") == nil)
        #expect(invitation("purrdr://pair?address=https%3A%2F%2Fa.example") == nil)
    }
}
