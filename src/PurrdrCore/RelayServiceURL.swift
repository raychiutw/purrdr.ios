import Foundation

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

    /// 不分寫法(`https://` 或 `wss://`)取合規的 `https://` 文字(保留原本大小寫);不合規是 `nil`。
    public static func httpsText(from text: String?) -> String? {
        guard let text else { return nil }
        return validatedHTTPS(text) != nil ? text : httpsText(fromWebSocket: text)
    }

    /// 是不是合規的中繼服務網址(`https://` 或 `wss://` 寫法皆可)。
    public static func isValid(_ text: String?) -> Bool { httpsText(from: text) != nil }

    /// 中繼服務清單的 `wss://` 寫法(由 workers.dev 主機名組出)。
    public static func webSocketText(host: String) -> String { "wss://\(host)" }

    /// 兩個寫法(`https://` 或 `wss://`)指同一個中繼服務(網域不分大小寫)。
    public static func isSameService(_ left: String?, _ right: String?) -> Bool {
        guard let left = httpsText(from: left)?.lowercased(), let right = httpsText(from: right)?.lowercased() else { return false }
        return left == right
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
