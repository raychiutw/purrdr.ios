import Foundation

/// Tailscale SSH check mode(重新驗證)。
///
/// 依 Tailscale 文件與原始碼(見 `docs/research/tailscale-ssh-check-mode.md`):ACL 規則的 action 是 `check` 時，
/// tailscaled 在 SSH 認證階段送一則**認證橫幅**(SSH_MSG_USERAUTH_BANNER)帶驗證網址，接著**不回覆認證結果**,
/// 等使用者在瀏覽器登入(最多約 30 分鐘);登入完成才回認證成功，連線照常繼續。
public enum TailscaleCheck {
    /// 從 SSH 認證橫幅取出驗證網址;不是 check mode 的橫幅回 `nil`。
    ///
    /// 橫幅內容由 Tailscale 控制端決定、沒有固定格式，所以只認「提到 authenticate 且帶 https 網址」的橫幅，
    /// 一般的登入橫幅(即使帶網址)不算。只接受 https,不開其他 scheme。
    public static func authenticationURL(inBanner banner: String) -> URL? {
        guard banner.range(of: "authenticate", options: .caseInsensitive) != nil else { return nil }
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"'"))
        for token in banner.components(separatedBy: separators) where token.lowercased().hasPrefix("https://") {
            if let url = URL(string: token), url.scheme?.lowercased() == "https", url.host?.isEmpty == false {
                return url
            }
        }
        return nil
    }
}

/// 等待中的 Tailscale SSH check mode:畫面寫出是哪一台主機要求、顯示驗證網址(可一鍵開啟)，也可取消等待。
public struct TailscaleCheckPrompt: Sendable {
    /// 同一次撥號(含等驗證時斷線重撥)的識別;`TailscaleCheckEvent.ended` 帶它指出哪一個結束。
    public let id: UUID
    /// 要求登入的主機;`nil` 是 Demo 主機(沒有 SSH 端點)。
    public let endpoint: SSHEndpoint?
    /// 在瀏覽器開啟完成驗證的網址。
    public let url: URL
    private let cancelAction: @Sendable () async -> Void

    public init(id: UUID = UUID(), endpoint: SSHEndpoint?, url: URL, cancel: @escaping @Sendable () async -> Void) {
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
