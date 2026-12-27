import Crypto
import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 純中繼配對對拍(#1044、purrdr.host ADR-0030):以 purrdr.host 的 `fixtures/relay-pairing/vectors.json`
/// 逐案比對 QR 連結解析、種類 11／12 的明文位元組與格式錯誤的處理。向量是主機端手寫的規格,不是從實作算出來的。
/// 向量檔拷貝自 purrdr.host 的 integration/420-tls-listener(a1fc7b6)(見 Fixtures/relay-pairing/README.md)。
@Suite("純中繼配對:對拍 purrdr.host 的測試向量")
struct RelayPairingVectorTests {
    private let root: [String: Any]

    init() throws {
        root = try #require(try JSONSerialization.jsonObject(with: Fixtures.relayPairingVectors()) as? [String: Any])
    }

    private static func bytes(hex: String) -> Data {
        var result: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex, let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) {
            result.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        return Data(result)
    }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private func messages(_ key: String) -> [[String: Any]] {
        (root["messages"] as? [String: Any])?[key] as? [[String: Any]] ?? []
    }

    // MARK: - QR

    @Test("指紋與金鑰雜湊:由輸入的金鑰算出,等於連結裡的值")
    func fingerprintsMatchInputs() throws {
        let qr = try #require(root["qr"] as? [String: Any])
        let inputs = try #require(qr["inputs"] as? [String: String])
        let noise = Self.bytes(hex: try #require(inputs["host_noise_public_key"]))
        let relayKey = Self.bytes(hex: try #require(inputs["relay_key"]))

        #expect(RelayPairingInvitation.fingerprint(ofHostPublicKey: noise) == inputs["host_fingerprint"])
        #expect(Self.hex(Data(SHA256.hash(data: relayKey))) == inputs["relay_key_hash"])
    }

    @Test("主機啟用中繼的連結:取得位址、配對碼與四個中繼欄位")
    func relayEnabledLink() throws {
        let qr = try #require(root["qr"] as? [String: Any])
        let inputs = try #require(qr["inputs"] as? [String: String])
        let links = try #require(qr["links"] as? [String: String])
        let text = try #require(links["relay_enabled"])
        let url = try #require(URL(string: text))

        let invitation = try #require(RelayPairingInvitation(link: url))

        #expect(invitation.address == inputs["address"])
        #expect(invitation.pairingCode == inputs["code"])
        #expect(invitation.relay?.keyHash == inputs["relay_key_hash"])
        #expect(invitation.relay?.hostFingerprint == inputs["host_fingerprint"])
        #expect(invitation.relay?.serviceURL == inputs["relay_url"])
        #expect(invitation.relay?.pairingAppKey == inputs["pairing_app_key"])
    }

    @Test("沒有啟用中繼的連結:中繼欄位都沒有,不能走純中繼配對")
    func relayDisabledLink() throws {
        let qr = try #require(root["qr"] as? [String: Any])
        let inputs = try #require(qr["inputs"] as? [String: String])
        let links = try #require(qr["links"] as? [String: String])
        let text = try #require(links["relay_disabled"])
        let url = try #require(URL(string: text))

        let invitation = try #require(RelayPairingInvitation(link: url))

        #expect(invitation.address == inputs["address"])
        #expect(invitation.pairingCode == inputs["code"])
        #expect(invitation.relay == nil)
    }

    // MARK: - TLS 指紋 tf(purrdr.host ADR-0036)

    @Test("帶 tf 的連結:解出位址、配對碼與 TLS 指紋(SPKI 的 SHA-256),沒有中繼欄位")
    func tlsLink() throws {
        let qr = try #require(root["qr"] as? [String: Any])
        let inputs = try #require(qr["inputs"] as? [String: String])
        let links = try #require(qr["links"] as? [String: String])
        let text = try #require(links["tls"])
        let url = try #require(URL(string: text))

        let invitation = try #require(RelayPairingInvitation(link: url))

        #expect(invitation.address == inputs["tls_address"])
        #expect(invitation.pairingCode == inputs["code"])
        #expect(invitation.relay == nil)
        #expect(invitation.tlsPin?.hex == inputs["tls_spki_sha256"])
    }

    @Test("tf 接在精簡格式的中繼欄位後:兩者各自解出")
    func tlsWithCompactRelayLink() throws {
        let qr = try #require(root["qr"] as? [String: Any])
        let inputs = try #require(qr["inputs"] as? [String: String])
        let links = try #require(qr["links"] as? [String: String])
        let text = try #require(links["tls_relay_compact"])
        let url = try #require(URL(string: text))

        let invitation = try #require(RelayPairingInvitation(link: url))

        #expect(invitation.relay?.keyHash == inputs["relay_key_hash"])
        #expect(invitation.tlsPin?.hex == inputs["tls_spki_sha256"])
    }

    @Test("沒有 tf 的連結:沒有 TLS 指紋(照舊用系統 CA)", arguments: ["relay_disabled", "relay_enabled", "relay_enabled_compact"])
    func linksWithoutTLSPin(name: String) throws {
        let qr = try #require(root["qr"] as? [String: Any])
        let links = try #require(qr["links"] as? [String: String])
        let text = try #require(links[name])
        let url = try #require(URL(string: text))

        #expect(try #require(RelayPairingInvitation(link: url)).tlsPin == nil)
        #expect(try HostServicePairingLink(url: url).address.tlsPin == nil)
    }

    @Test("HTTPS 配對連結的 tf:存在這組位址上,與位址一起存取")
    func tlsPinLandsOnThePairedAddress() throws {
        let qr = try #require(root["qr"] as? [String: Any])
        let inputs = try #require(qr["inputs"] as? [String: String])
        let links = try #require(qr["links"] as? [String: String])
        let text = try #require(links["tls"])
        let url = try #require(URL(string: text))

        let link = try HostServicePairingLink(url: url)

        #expect(link.address.url.absoluteString == inputs["tls_address"])
        #expect(link.address.tlsPin?.hex == inputs["tls_spki_sha256"])
        #expect(link.pairingCode == inputs["code"])
    }

    // MARK: - 種類 11、12

    @Test("配對請求:編碼得到向量的位元組,解碼得到同樣的內容")
    func requestsEncodeAndDecode() throws {
        let cases = messages("pairing_request")
        #expect(cases.count >= 2)
        for entry in cases {
            let name = try #require(entry["name"] as? String)
            let plaintext = Self.bytes(hex: try #require(entry["plaintext"] as? String))
            let request = try RelayPairingCodec.decodeRequest(plaintext)

            #expect(request.pairingCode == "K7QM-2XPA", Comment(rawValue: name))
            #expect(request.deviceName == "Ray 的 iPhone", Comment(rawValue: name))
            #expect(RelayPairingCodec.encode(request) == plaintext, Comment(rawValue: name))
            #expect(String(decoding: plaintext.dropFirst(), as: UTF8.self) == entry["json"] as? String, Comment(rawValue: name))
        }
    }

    @Test("配對狀態:每個案例解碼得到預期內容,再編碼回同樣的位元組;舊主機的待核准沒有主機亂數,它帶的驗證碼不解出來")
    func statusesDecodeAndEncode() throws {
        let cases = messages("pairing_status")
        #expect(cases.count >= 12)
        for entry in cases {
            let name = try #require(entry["name"] as? String)
            let plaintext = Self.bytes(hex: try #require(entry["plaintext"] as? String))
            let status = try RelayPairingCodec.decodeStatus(plaintext)

            #expect(Self.expected(name) == status, Comment(rawValue: name))
            if case .pending = status { continue }
            #expect(RelayPairingCodec.encode(status) == plaintext, Comment(rawValue: name))
        }
    }

    private static func expected(_ name: String) -> RelayPairingHostStatus? {
        switch name {
        case "pending": .pending(hostNonce: nil, expiresAt: "2026-12-07T10:10:00Z")
        case "pending_with_approval_id": .pending(hostNonce: nil, expiresAt: "2026-12-07T10:10:00Z", approvalID: "9f2c41d07ab3e655")
        case "approved": .approved(deviceToken: nil)
        case "approved_with_device_token": .approved(deviceToken: "purrdr_dt_0123456789abcdef")
        case "approved_with_device_token_and_app_key":
            .approved(deviceToken: "purrdr_dt_0123456789abcdef", appKey: "c0c1c2c3c4c5c6c7c8c9cacbcccdcecf303132333435363738393a3b3c3d3e3f")
        case "denied": .denied
        case "expired": .expired
        case "failed_invalid_pairing_code": .failed(.invalidPairingCode, retryAfterMs: nil)
        case "failed_rate_limited": .failed(.rateLimited, retryAfterMs: 500)
        case "failed_no_approved_device": .failed(.noApprovedDevice, retryAfterMs: nil)
        case "failed_no_approver_available": .failed(.noApproverAvailable, retryAfterMs: nil)
        case "failed_unsupported_version": .failed(.unsupportedVersion, retryAfterMs: nil)
        case "failed_invalid_message": .failed(.invalidMessage, retryAfterMs: nil)
        case "failed_pairing_unavailable": .failed(.pairingUnavailable, retryAfterMs: nil)
        default: nil
        }
    }

    @Test("格式錯誤:解碼結果與向量的 result 一致")
    func malformedCases() throws {
        let cases = messages("malformed")
        #expect(cases.count >= 9)
        for entry in cases {
            let name = try #require(entry["name"] as? String)
            let plaintext = Self.bytes(hex: try #require(entry["plaintext"] as? String))
            let resultName = try #require(entry["result"] as? String)
            let expectedError = try #require(Self.error(named: resultName), Comment(rawValue: name))

            var thrown: RelayPairingDecodeError?
            do {
                if entry["decodes_as"] as? String == "pairing_request" {
                    _ = try RelayPairingCodec.decodeRequest(plaintext)
                } else {
                    _ = try RelayPairingCodec.decodeStatus(plaintext)
                }
            } catch let error as RelayPairingDecodeError {
                thrown = error
            }
            #expect(thrown == expectedError, Comment(rawValue: name))
        }
    }

    private static func error(named name: String) -> RelayPairingDecodeError? {
        switch name {
        case "wrong_kind": .wrongKind
        case "unsupported_version": .unsupportedVersion
        case "malformed": .malformed
        default: nil
        }
    }

    @Test("解碼忽略不認得的額外欄位")
    func extraFieldsIgnored() throws {
        let plaintext = Data([12]) + Data(#"{"v":1,"status":"denied","future":{"a":1}}"#.utf8)
        #expect(try RelayPairingCodec.decodeStatus(plaintext) == .denied)
    }
}
