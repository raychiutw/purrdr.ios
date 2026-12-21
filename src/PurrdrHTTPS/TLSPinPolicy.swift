import Crypto
import Foundation
import PurrdrCore
#if canImport(Security)
import Security
#endif

/// TLS 公鑰釘選的信任判斷(purrdr.host ADR-0036):有指紋時以憑證 SPKI 的 SHA-256 比對取代系統信任評估,沒有指紋照舊交給系統。
enum TLSPinPolicy {
    enum Decision: Equatable {
        /// 沒有指紋:交給系統(公共 CA)。
        case useSystemTrust
        /// 指紋相符:信任這張憑證,不經系統 CA。
        case accept
        /// 指紋不符或讀不到憑證:擋下。
        case reject
    }

    /// 伺服器出示的葉憑證(DER)對照指紋。有指紋卻讀不到憑證一律擋下(不降級)。
    static func decision(pin: TLSKeyFingerprint?, leafCertificateDER: Data?) -> Decision {
        guard let pin else { return .useSystemTrust }
        guard let leafCertificateDER, fingerprint(ofCertificate: leafCertificateDER) == pin else { return .reject }
        return .accept
    }

    /// 憑證裡 SubjectPublicKeyInfo(DER 原樣位元組)的 SHA-256;不是合法的 X.509 憑證回 `nil`。
    static func fingerprint(ofCertificate der: Data) -> TLSKeyFingerprint? {
        guard let spki = subjectPublicKeyInfo(ofCertificate: Array(der)) else { return nil }
        return TLSKeyFingerprint(digest: Data(SHA256.hash(data: spki)))
    }

    #if canImport(Security)
    /// 握手中的 `SecTrust`:取葉憑證再比對指紋。
    static func decision(pin: TLSKeyFingerprint?, trust: SecTrust) -> Decision {
        guard pin != nil else { return .useSystemTrust }
        let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
        return decision(pin: pin, leafCertificateDER: leaf.map { SecCertificateCopyData($0) as Data })
    }
    #endif

    // MARK: - 最小的 DER 走訪

    /// Certificate ::= SEQUENCE { tbsCertificate, … };tbsCertificate ::= SEQUENCE { [0] version OPTIONAL, serialNumber, signature,
    /// issuer, validity, subject, subjectPublicKeyInfo, … }。回 SPKI 那個 SEQUENCE(含標頭)的位元組。
    private static func subjectPublicKeyInfo(ofCertificate der: [UInt8]) -> [UInt8]? {
        guard let certificate = element(in: der, at: 0), certificate.tag == 0x30,
              let tbs = element(in: der, at: certificate.contentStart), tbs.tag == 0x30
        else { return nil }
        var offset = tbs.contentStart
        if let first = element(in: der, at: offset), first.tag == 0xA0 { offset = first.end }
        // serialNumber、signature、issuer、validity、subject。
        for _ in 0..<5 {
            guard let skipped = element(in: der, at: offset), skipped.end <= tbs.end else { return nil }
            offset = skipped.end
        }
        guard let spki = element(in: der, at: offset), spki.tag == 0x30, spki.end <= tbs.end else { return nil }
        return Array(der[spki.start..<spki.end])
    }

    private struct Element {
        var tag: UInt8
        var start: Int
        var contentStart: Int
        var end: Int
    }

    /// 讀 `offset` 起的一個 DER 元素(標頭與長度);長度超出資料或超過 4 位元組長度欄位回 `nil`。
    private static func element(in bytes: [UInt8], at offset: Int) -> Element? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        let tag = bytes[offset]
        let first = Int(bytes[offset + 1])
        var length = first
        var contentStart = offset + 2
        if first & 0x80 != 0 {
            let count = first & 0x7F
            guard (1...4).contains(count), contentStart + count <= bytes.count else { return nil }
            length = bytes[contentStart..<contentStart + count].reduce(0) { $0 << 8 | Int($1) }
            contentStart += count
        }
        guard length >= 0, contentStart + length <= bytes.count else { return nil }
        return Element(tag: tag, start: offset, contentStart: contentStart, end: contentStart + length)
    }
}
