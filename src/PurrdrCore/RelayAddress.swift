import Foundation
import Synchronization

/// 中繼模式(Relay Mode,GLOSSARY)主機的連線設定(#979、purrdr.host#ADR-0027、purrdr.host#ADR-0032)。
///
/// 只放**不是祕密**的東西:房間 id(主機中繼金鑰的雜湊)、主機身分釘選、中繼服務網址。
/// 主機中繼金鑰只在主機上;這台裝置的 app 金鑰與裝置權杖另存 Keychain。所以主機同步與分享連結都不需要、也不帶這個型別。
public struct RelayAddress: Sendable, Hashable, Codable {
    /// 房間 id:主機中繼金鑰的 SHA-256(32 bytes,64 位小寫 hex)。
    public let keyHash: String
    /// 主機身分釘選:第一次配對時記下的 Noise 靜態公鑰(X25519,32 bytes,64 位小寫 hex)。之後每次握手都要對得上,不符一律擋下、不能略過。
    public let hostPublicKey: String
    /// 這台主機用的中繼服務網址(`https://<網域>[:<埠>]`,來自配對 QR)。舊版設定沒有,連線時要求重新設定。
    public let relayURL: String?

    public init?(keyHash: String, hostPublicKey: String, relayURL: String? = nil) {
        guard Self.isLowercaseHex(keyHash, bytes: 32), Self.isLowercaseHex(hostPublicKey, bytes: 32) else { return nil }
        if let relayURL, RelayServiceURL.validatedHTTPS(relayURL) == nil { return nil }
        self.keyHash = keyHash
        self.hostPublicKey = hostPublicKey
        self.relayURL = relayURL
    }

    private static func isLowercaseHex(_ text: String, bytes: Int) -> Bool {
        text.utf8.count == bytes * 2 && text.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// 連線用的 `wss://` 網址;沒有記網址(舊設定)是 `nil`。
    public var webSocketURL: URL? { RelayServiceURL.webSocketURL(fromHTTPS: relayURL) }

    /// 釘住的主機公鑰原始位元組。
    public var hostPublicKeyData: Data {
        var data = Data()
        var index = hostPublicKey.startIndex
        while index < hostPublicKey.endIndex {
            let next = hostPublicKey.index(index, offsetBy: 2)
            data.append(UInt8(hostPublicKey[index..<next], radix: 16) ?? 0)
            index = next
        }
        return data
    }

    private enum CodingKeys: String, CodingKey {
        case keyHash, hostPublicKey, relayURL
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keyHash = try container.decode(String.self, forKey: .keyHash)
        let hostPublicKey = try container.decode(String.self, forKey: .hostPublicKey)
        let relayURL = try container.decodeIfPresent(String.self, forKey: .relayURL)
        guard let address = RelayAddress(keyHash: keyHash, hostPublicKey: hostPublicKey, relayURL: relayURL) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "中繼設定的雜湊、公鑰或網址格式不對"))
        }
        self = address
    }
}

/// 「中繼模式」這個連線方式要不要出現在編輯器的選項(#979):新增主機一律可選(沒有中繼服務時引導部署,purrdr.host#329);
/// 已存主機改用中繼(`relayAvailable`)另有條件。已存的中繼主機不受影響(畫面仍照主機的連線方式顯示)。
public enum RelayModeAvailability {
    /// 新增與編輯主機可選的連線方式(依畫面順序):中繼模式只在 `relayAvailable` 時加在最後。
    public static func selectableMethods(relayAvailable: Bool) -> [HostConfiguration.ConnectionMethod] {
        [.tailscaleSSH, .openSSH, .https] + (relayAvailable ? [.relay] : [])
    }
}

/// 中繼服務網址規格(purrdr.host#ADR-0032):`https://<網域>[:<埠>]`,不帶路徑、query、fragment、帳密與空白,最長 2048 bytes。
/// 連線時換成 `wss://`;手機上的中繼服務清單(`RelayService.relayURL`)存的是 `wss://` 寫法。
public enum RelayServiceURL {
    private static let maximumBytes = 2048

    /// 合規回傳 `https` 網址,否則 `nil`。
    public static func validatedHTTPS(_ text: String?) -> URL? { validated(text, scheme: "https") }

    /// `https://x` 換成連線用的 `wss://x`;不合規是 `nil`。
    public static func webSocketURL(fromHTTPS text: String?) -> URL? {
        guard validatedHTTPS(text) != nil, let text else { return nil }
        return URL(string: "wss" + text.dropFirst("https".count))
    }

    /// `wss://x`(中繼服務清單的寫法)換成設定碼與配對用的 `https://x`;不合規是 `nil`。
    public static func httpsText(fromWebSocket text: String?) -> String? {
        guard validated(text, scheme: "wss") != nil, let text else { return nil }
        return "https" + text.dropFirst("wss".count)
    }

    /// 兩個寫法(`https://` 或 `wss://`)指同一個中繼服務(網域不分大小寫)。
    public static func isSameService(_ left: String?, _ right: String?) -> Bool {
        guard let left = canonicalHost(left), let right = canonicalHost(right) else { return false }
        return left == right
    }

    private static func canonicalHost(_ text: String?) -> String? {
        guard let text else { return nil }
        let https = validatedHTTPS(text) != nil ? text : httpsText(fromWebSocket: text)
        return https?.lowercased()
    }

    private static func validated(_ text: String?, scheme: String) -> URL? {
        guard let text, !text.isEmpty, text.utf8.count <= maximumBytes, text.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7f }),
              let components = URLComponents(string: text), let url = components.url
        else { return nil }
        guard components.scheme?.lowercased() == scheme, let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              components.path.isEmpty, !text.contains("?"), !text.contains("#"), !text.hasSuffix("/")
        else { return nil }
        return url
    }
}

/// 一次連線要用的房間金鑰憑證(purrdr.host#ADR-0032):中繼服務網址(`wss://`)、房間 id、這台裝置的 app 金鑰。
/// app 金鑰不進 log 與診斷;字串表示遮蔽它。
public struct RelayCredential: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let url: URL
    public let room: String
    public let appKey: String

    public init(url: URL, room: String, appKey: String) {
        self.url = url
        self.room = room
        self.appKey = appKey
    }

    public var description: String { "RelayCredential(<redacted>)" }
    public var debugDescription: String { description }
}

/// 中繼服務的網址還拿不到:連線端不猜網址,明確失敗;畫面文字由上層決定。
public enum RelayEndpointError: Error, Equatable, Sendable {
    /// 這台主機沒有記中繼服務網址(舊版設定),或這支手機沒有這台主機的 app 金鑰:要重新設定中繼。
    case notConfigured
}

/// 這台裝置在某台主機上的 app 金鑰存放(purrdr.host#ADR-0032):依主機分開,正式實作是 Keychain(不同步)。
public protocol RelayAppKeyStore: Sendable {
    func appKey(for host: UUID) throws -> String?
    /// `nil` 表示刪除。
    func setAppKey(_ key: String?, for host: UUID) throws
}

/// 只存在記憶體:測試使用。
public final class InMemoryRelayAppKeyStore: RelayAppKeyStore {
    private let keys = Mutex<[UUID: String]>([:])

    public init() {}

    public func appKey(for host: UUID) throws -> String? { keys.withLock { $0[host] } }

    public func setAppKey(_ key: String?, for host: UUID) throws { keys.withLock { $0[host] = key } }
}
