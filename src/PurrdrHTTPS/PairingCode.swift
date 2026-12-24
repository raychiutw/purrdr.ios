import Crypto
import Foundation
import PurrdrCore

// 配對驗證碼由兩端各自算出(purrdr.host ADR-0043):只有算法,沒有 I/O。
// 與 purrdr.host 的 `fixtures/https-pairing-code/`、`fixtures/relay-pairing-code/` 對拍(`PairingCodeVectorTests`)。

/// 一次配對用的 32 bytes 亂數。JSON 裡是 64 位小寫 hex。
public struct PairingNonce: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let bytes: Data

    public init?(bytes: Data) {
        guard bytes.count == 32 else { return nil }
        self.bytes = Data(bytes)
    }

    /// 只收 64 位小寫 hex。
    public init?(hex: String) {
        guard let bytes = Self.bytes(lowercaseHex: hex) else { return nil }
        self.bytes = bytes
    }

    /// 系統的密碼學安全亂數。
    public static func random() -> PairingNonce {
        PairingNonce(unchecked: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    private init(unchecked bytes: Data) { self.bytes = bytes }

    public var hex: String { bytes.lowercaseHex }

    public var description: String { "PairingNonce(<redacted>)" }
    public var debugDescription: String { description }

    static func bytes(lowercaseHex text: String) -> Data? {
        guard text.utf8.count == 64, text.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else { return nil }
        return HostIdentityVerifier.bytes(hex: text)
    }
}

/// HTTPS 配對(`POST /v1/pair`)的綁定值、承諾與驗證碼。
public enum HTTPSPairingCode {
    /// app 實際連線的位址(標準形式)與釘住的 TLS 公鑰;位址算不出標準形式時是 `nil`。
    public static func binding(address: String, tlsPin: TLSKeyFingerprint?) -> Data? {
        guard let canonical = HTTPSPairingAddress.canonical(address) else { return nil }
        let pin = tlsPin.map { Data([0x01]) + $0.digest } ?? Data([0x00])
        return PairingDigest.sha256("purrdr-pair-https-v1", Data(canonical.utf8) + Data([0x00]) + pin)
    }

    public static func commitment(binding: Data, deviceNonce: PairingNonce) -> Data {
        PairingDigest.sha256("purrdr-pair-https-commit-v1", binding + deviceNonce.bytes)
    }

    public static func verificationCode(binding: Data, deviceNonce: PairingNonce, hostNonce: PairingNonce) -> String {
        PairingDigest.code(key: binding, label: "purrdr-pair-https-code-v1", deviceNonce: deviceNonce, hostNonce: hostNonce)
    }
}

/// 純中繼配對的承諾與驗證碼;`handshakeHash` 是這次 Noise 握手完成後的 handshake hash。
public enum RelayPairingCode {
    public static func commitment(handshakeHash: Data, deviceNonce: PairingNonce) -> Data {
        PairingDigest.sha256("purrdr-pair-commit-v1", handshakeHash + deviceNonce.bytes)
    }

    public static func verificationCode(handshakeHash: Data, deviceNonce: PairingNonce, hostNonce: PairingNonce) -> String {
        PairingDigest.code(key: handshakeHash, label: "purrdr-pair-code-v1", deviceNonce: deviceNonce, hostNonce: hostNonce)
    }
}

private enum PairingDigest {
    static func sha256(_ label: String, _ message: Data) -> Data {
        Data(SHA256.hash(data: Data(label.utf8) + Data([0x00]) + message))
    }

    static func code(key: Data, label: String, deviceNonce: PairingNonce, hostNonce: PairingNonce) -> String {
        let message = Data(label.utf8) + Data([0x00]) + deviceNonce.bytes + hostNonce.bytes
        let mac = Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
        let number = mac.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 1_000_000
        let digits = String(number)
        return String(repeating: "0", count: 6 - digits.count) + digits
    }
}

/// 位址的標準形式 `https://<主機>:<埠>`。直接處理字串、不經 URL 解析器:解析器會改寫或接受不收的寫法。
public enum HTTPSPairingAddress {
    public static func canonical(_ text: String) -> String? {
        var bytes = Array(text.utf8)
        guard bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        let scheme = Array("https://".utf8)
        guard bytes.count > scheme.count, bytes.prefix(scheme.count).map(lowercased) == scheme else { return nil }
        bytes.removeFirst(scheme.count)
        if bytes.last == UInt8(ascii: "/") { bytes.removeLast() }
        let host: String
        let rest: ArraySlice<UInt8>
        if bytes.first == UInt8(ascii: "[") {
            guard let end = bytes.firstIndex(of: UInt8(ascii: "]")), let groups = ipv6(bytes[1..<end]) else { return nil }
            host = "[" + groups.map(fourDigits).joined(separator: ":") + "]"
            rest = bytes[(end + 1)...]
        } else {
            let end = bytes.firstIndex(of: UInt8(ascii: ":")) ?? bytes.endIndex
            guard let name = domainOrIPv4(bytes[..<end].map(lowercased)) else { return nil }
            host = name
            rest = bytes[end...]
        }
        guard let port = port(rest) else { return nil }
        return "https://\(host):\(port)"
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 { (0x41...0x5a).contains(byte) ? byte + 0x20 : byte }
    private static func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
    private static func hexValue(_ byte: UInt8) -> UInt32? {
        switch byte {
        case 0x30...0x39: UInt32(byte - 0x30)
        case 0x41...0x46: UInt32(byte - 0x41 + 10)
        case 0x61...0x66: UInt32(byte - 0x61 + 10)
        default: nil
        }
    }

    private static func fourDigits(_ group: UInt32) -> String {
        let digits = String(group, radix: 16)
        return String(repeating: "0", count: 4 - digits.count) + digits
    }

    private static func port(_ text: ArraySlice<UInt8>) -> Int? {
        guard let colon = text.first else { return 443 }
        let digits = text.dropFirst()
        guard colon == UInt8(ascii: ":"), !digits.isEmpty, digits.allSatisfy(isDigit) else { return nil }
        var value = 0
        for digit in digits {
            value = value * 10 + Int(digit - 0x30)
            guard value <= 65_535 else { return nil }
        }
        return value > 0 ? value : nil
    }

    private static func domainOrIPv4(_ name: [UInt8]) -> String? {
        guard !name.isEmpty, name.count <= 253 else { return nil }
        let labels = name.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard labels.allSatisfy(isLabel), let last = labels.last else { return nil }
        let isNumeric = last.allSatisfy(isDigit)
            || (last.starts(with: Array("0x".utf8)) && last.dropFirst(2).allSatisfy { hexValue($0) != nil })
        if isNumeric, ipv4(name[...]) == nil { return nil }
        return String(decoding: name, as: UTF8.self)
    }

    private static func isLabel(_ label: ArraySlice<UInt8>) -> Bool {
        let hyphen = UInt8(ascii: "-")
        return (1...63).contains(label.count) && label.first != hyphen && label.last != hyphen
            && label.allSatisfy { isDigit($0) || (0x61...0x7a).contains($0) || $0 == hyphen }
    }

    private static func ipv4(_ text: ArraySlice<UInt8>) -> [UInt32]? {
        let parts = text.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [UInt32] = []
        for part in parts {
            guard (1...3).contains(part.count), part.allSatisfy(isDigit), part.count == 1 || part.first != 0x30 else { return nil }
            let value = part.reduce(UInt32(0)) { $0 * 10 + UInt32($1 - 0x30) }
            guard value <= 255 else { return nil }
            octets.append(value)
        }
        return octets
    }

    private static func ipv6(_ text: ArraySlice<UInt8>) -> [UInt32]? {
        let colon = UInt8(ascii: ":")
        let bytes = Array(text)
        guard let gap = bytes.indices.dropLast().first(where: { bytes[$0] == colon && bytes[$0 + 1] == colon }) else {
            guard let groups = groups(bytes[...], endsAddress: true), groups.count == 8 else { return nil }
            return groups
        }
        guard let head = groups(bytes[..<gap], endsAddress: false), let tail = groups(bytes[(gap + 2)...], endsAddress: true),
              head.count + tail.count <= 7
        else { return nil }
        return head + Array(repeating: 0, count: 8 - head.count - tail.count) + tail
    }

    private static func groups(_ text: ArraySlice<UInt8>, endsAddress: Bool) -> [UInt32]? {
        guard !text.isEmpty else { return [] }
        let parts = text.split(separator: UInt8(ascii: ":"), omittingEmptySubsequences: false)
        var groups: [UInt32] = []
        for (index, part) in parts.enumerated() {
            if endsAddress, index == parts.count - 1, part.contains(UInt8(ascii: ".")) {
                guard let octets = ipv4(part) else { return nil }
                groups += [octets[0] << 8 | octets[1], octets[2] << 8 | octets[3]]
                continue
            }
            guard (1...4).contains(part.count) else { return nil }
            var value: UInt32 = 0
            for byte in part {
                guard let digit = hexValue(byte) else { return nil }
                value = value << 4 | digit
            }
            groups.append(value)
        }
        return groups
    }
}
