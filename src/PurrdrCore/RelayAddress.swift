import Foundation

/// 中繼模式(Relay Mode,GLOSSARY)主機的連線設定(#979、purrdr.server#ADR-0018、purrdr.server#ADR-0019、purrdr.host#ADR-0027)。
///
/// 只放**不是祕密**的東西:中繼配對金鑰本身只在主機上(app 只留它的雜湊,用來向後台領憑證);
/// 裝置權杖另存 Keychain;中繼服務的網址依 app 環境(production／stage)決定,不存在主機設定裡。
/// 所以主機同步與分享連結都不需要、也不帶這個型別。
public struct RelayAddress: Sendable, Hashable, Codable {
    /// 中繼配對金鑰的雜湊(32 bytes 的 SHA-256,64 位小寫 hex,與後台 `relay_pairings.key_hash` 同算法)。
    public let keyHash: String
    /// 主機身分釘選:第一次配對時記下的 Noise 靜態公鑰(X25519,32 bytes,64 位小寫 hex)。之後每次握手都要對得上,不符一律擋下、不能略過。
    public let hostPublicKey: String

    public init?(keyHash: String, hostPublicKey: String) {
        guard Self.isLowercaseHex(keyHash, bytes: 32), Self.isLowercaseHex(hostPublicKey, bytes: 32) else { return nil }
        self.keyHash = keyHash
        self.hostPublicKey = hostPublicKey
    }

    private static func isLowercaseHex(_ text: String, bytes: Int) -> Bool {
        text.utf8.count == bytes * 2 && text.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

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
        case keyHash, hostPublicKey
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keyHash = try container.decode(String.self, forKey: .keyHash)
        let hostPublicKey = try container.decode(String.self, forKey: .hostPublicKey)
        guard let address = RelayAddress(keyHash: keyHash, hostPublicKey: hostPublicKey) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "中繼設定的雜湊或公鑰格式不對"))
        }
        self = address
    }
}

/// 「中繼模式」這個連線方式要不要出現(#979):只看會員有沒有被營運者開通(`GET /v1/members/me` 的 `relayMode`)。
/// 未登入、未開通、舊後台(沒有這個欄位)一律看不到。已存的中繼主機不受影響(畫面仍照主機的連線方式顯示)。
public enum RelayModeAvailability {
    public static func isAvailable(for member: Member?) -> Bool { member?.relayMode == true }

    /// 新增與編輯主機可選的連線方式(依畫面順序):中繼模式只在開通時加在最後。
    public static func selectableMethods(for member: Member?) -> [HostConfiguration.ConnectionMethod] {
        selectableMethods(relayAvailable: isAvailable(for: member))
    }

    public static func selectableMethods(relayAvailable: Bool) -> [HostConfiguration.ConnectionMethod] {
        [.tailscaleSSH, .openSSH, .https] + (relayAvailable ? [.relay] : [])
    }
}

/// 後台發的中繼憑證加上這個環境的中繼服務網址(#1047,purrdr.server#87)。
public struct RelayTicketGrant: Sendable, Equatable {
    public let ticket: String
    /// 後台下發的 `relayUrl`;`nil` 代表後台沒給或不合規格(後台尚未開通中繼網址)。
    public let relayURL: URL?
    /// 後台標註會員的中繼版本低於最低版本(purrdr.server#100);憑證照發,欄位缺席就是不需要。
    public let updateRequired: Bool
    public let minRelayVersion: String?

    public init(ticket: String, relayURL: URL?, updateRequired: Bool = false, minRelayVersion: String? = nil) {
        self.ticket = ticket
        self.relayURL = relayURL
        self.updateRequired = updateRequired
        self.minRelayVersion = minRelayVersion
    }
}

/// 後台下發的中繼網址規格(purrdr.server#87、purrdr.host#258):`wss://<網域>`,不帶路徑、query、fragment、帳密,
/// **直接用它連線、不再拼路徑**。app 不內建任何預設網址(production 與 stage 各自取後台給的值)。
public enum RelayURL {
    /// 合規回傳網址,否則 `nil`(後台本來就會把不合規的值整個省略,這裡再擋一次)。
    public static func validated(_ text: String?) -> URL? {
        guard let text, !text.isEmpty, text.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7f }),
              let components = URLComponents(string: text), let url = components.url
        else { return nil }
        guard components.scheme?.lowercased() == "wss", let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              components.path.isEmpty, !text.contains("?"), !text.contains("#"), !text.hasSuffix("/")
        else { return nil }
        return url
    }
}

/// 中繼服務的網址還拿不到(#1047):連線端不猜網址,明確失敗;畫面文字由上層決定。
public enum RelayEndpointError: Error, Equatable, Sendable {
    /// 後台沒下發 `relayUrl`(舊後台,或營運者還沒開通中繼網址)。
    case notProvisioned
}
