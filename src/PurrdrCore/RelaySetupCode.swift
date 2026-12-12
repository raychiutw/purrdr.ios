import Crypto
import Foundation

/// 中繼設定碼(purrdr.host#ADR-0032):`purrdr-relay-v1:<base64url(主機中繼金鑰 32 bytes ∥ 中繼服務網址 ∥ 檢查碼 4 bytes)>`,
/// 檢查碼是 SHA-256(金鑰 ∥ 網址) 的前 4 bytes。使用者把它貼到主機上的 `purrdr relay set`。
///
/// 主機中繼金鑰只存在於這個值裡:app 產生後交出設定碼就不保留,留下的只有房間 id(金鑰的雜湊)。
/// 設定碼含金鑰,所以字串表示遮蔽它,呼叫端不得寫進 log。
public struct RelaySetupCode: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    /// 要在主機終端機執行的指令;設定碼只從 stdin 貼上,不放在命令列。
    public static let hostCommand = "purrdr relay set"

    private static let prefix = "purrdr-relay-v1:"
    private static let keyBytes = 32
    private static let checksumBytes = 4

    /// 單行設定碼(含金鑰,不得進 log)。
    public let code: String
    /// 房間 id:主機中繼金鑰的 SHA-256,64 位小寫 hex(之後配對 QR 的 `relay_key_hash` 就是它)。
    public let roomID: String

    private init(code: String, roomID: String) {
        self.code = code
        self.roomID = roomID
    }

    /// 產生設定碼。`relayURL` 可以是 `https://` 或中繼服務清單的 `wss://` 寫法;不合規或金鑰不是 32 bytes 回 `nil`。
    /// - Parameter key: 只給測試固定;預設是 32 bytes 的 CSPRNG 隨機值。
    public static func make(
        relayURL: String, key: Data = Data(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    ) -> RelaySetupCode? {
        guard key.count == keyBytes else { return nil }
        let httpsURL = RelayServiceURL.validatedHTTPS(relayURL) != nil ? relayURL : RelayServiceURL.httpsText(fromWebSocket: relayURL)
        guard let httpsURL, RelayServiceURL.validatedHTTPS(httpsURL) != nil else { return nil }
        let signed = key + Data(httpsURL.utf8)
        let checksum = Data(SHA256.hash(data: signed).prefix(checksumBytes))
        let code = prefix + base64URL(signed + checksum)
        return RelaySetupCode(code: code, roomID: hex(Data(SHA256.hash(data: key))))
    }

    public var description: String { "RelaySetupCode(<redacted>)" }
    public var debugDescription: String { description }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}
