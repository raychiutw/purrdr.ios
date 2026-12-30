import Foundation

/// Tailscale SSH check mode(重新驗證)。
///
/// 依 Tailscale 文件與原始碼(見 `docs/research/tailscale-ssh-check-mode.md`):ACL 規則的 action 是 `check` 時，
/// tailscaled 在 SSH 認證階段送一則**認證橫幅**(SSH_MSG_USERAUTH_BANNER)帶驗證網址，接著**不回覆認證結果**,
/// 等使用者在瀏覽器登入(最多約 30 分鐘);登入完成才回認證成功，連線照常繼續。
///
/// 任何已信任的 SSH 主機都能送橫幅,被入侵的主機可以放假的登入網頁,所以只有官方登入頁能打開,
/// 規則和主機的連線套件相同(purrdr.host#ADR-0045、`relay-client/src/tailscale_sign_in.rs`)。
public enum TailscaleCheck {
    private static let officialPage = "https://login.tailscale.com/a/"
    private static let codeLimit = 128
    /// 橫幅的一行到這麼長(bytes)就不看。
    private static let lineLimit = 4096

    /// 從 SSH 認證橫幅認出重新驗證;不是 check mode 的橫幅回 `nil`。
    ///
    /// 有官方登入頁就是 `.official`;沒有,但提到 authenticate 又帶網頁網址的是 `.unofficial`(例如自架控制伺服器),
    /// 一般的登入橫幅(即使帶網址)不算。
    public static func signIn(inBanner banner: String) -> TailscaleSignIn? {
        for line in banner.utf8.split(separator: UInt8(ascii: "\n")) where line.count < lineLimit {
            let words = String(decoding: line, as: UTF8.self).unicodeScalars.split(whereSeparator: \.properties.isWhitespace)
            for word in words {
                if let url = officialURL(String(String.UnicodeScalarView(word))) { return .official(url) }
            }
        }
        guard banner.range(of: "authenticate", options: .caseInsensitive) != nil else { return nil }
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"'"))
        let hasAddress = banner.components(separatedBy: separators).contains { token in
            let token = token.lowercased()
            return token.hasPrefix("https://") || token.hasPrefix("http://")
        }
        return hasAddress ? .unofficial : nil
    }

    /// 整個字詞是官方登入頁加代碼(只有英數字、`-`、`_`,1–128 個)才算。以 bytes 比對:沒有大小寫、正規化或解碼。
    private static func officialURL(_ word: String) -> URL? {
        guard word.utf8.starts(with: officialPage.utf8) else { return nil }
        let code = word.utf8.dropFirst(officialPage.utf8.count)
        let allowed = code.allSatisfy { byte in
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
                || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "_")
        }
        guard (1...codeLimit).contains(code.count), allowed else { return nil }
        return URL(string: word)
    }
}

/// 主機要求重新驗證時給的登入網址能不能用。
public enum TailscaleSignIn: Sendable, Equatable {
    /// Tailscale 官方登入頁。
    case official(URL)
    /// 主機給了網址,但不是官方的:不顯示登入按鈕,也不打開。
    case unofficial

    public var url: URL? {
        if case .official(let url) = self { url } else { nil }
    }
}

/// 等待中的 Tailscale SSH check mode:畫面寫出是哪一台主機要求、顯示驗證網址(可一鍵開啟)，也可取消等待。
public struct TailscaleCheckPrompt: Sendable {
    /// 同一次撥號(含等驗證時斷線重撥)的識別;`TailscaleCheckEvent.ended` 帶它指出哪一個結束。
    public let id: UUID
    /// 要求登入的主機;`nil` 是 Demo 主機(沒有 SSH 端點)。
    public let endpoint: SSHEndpoint?
    /// 在瀏覽器開啟完成驗證的官方登入頁;`nil` 是主機給的網址不是官方的。
    public let url: URL?
    private let cancelAction: @Sendable () async -> Void

    public init(id: UUID = UUID(), endpoint: SSHEndpoint?, url: URL?, cancel: @escaping @Sendable () async -> Void) {
        self.id = id
        self.endpoint = endpoint
        self.url = url
        cancelAction = cancel
    }

    /// 不等了:關掉這次連線，等待中的指令以 `SSHConnectionError.tailscaleCheckCancelled` 結束。
    public func cancel() async {
        await cancelAction()
    }
}

/// 網址能讓打開的人代為登入,印出來(記錄、除錯輸出)時不帶它。
extension TailscaleCheckPrompt: CustomStringConvertible, CustomReflectable {
    public var description: String { "TailscaleCheckPrompt(\(id))" }
    public var customMirror: Mirror { Mirror(self, children: ["id": id]) }
}

/// 主機通道回報的 check mode 狀態。
public enum TailscaleCheckEvent: Sendable {
    /// 開始等使用者登入(同一個 `id` 再回報代表網址換了)。
    case waiting(TailscaleCheckPrompt)
    /// 那一個等待結束(完成、失敗或取消)。
    case ended(UUID)
}

public typealias TailscaleCheckObserver = @Sendable (TailscaleCheckEvent) -> Void
