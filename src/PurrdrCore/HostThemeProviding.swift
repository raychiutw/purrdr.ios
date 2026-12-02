import Foundation

/// 同意前的檢查結果。
public struct HostThemeInspection: Equatable, Sendable {
    /// 會以這個主機使用者寫入參考檔;經主機服務時主機不回報使用者,是 `nil`。
    public var user: String?
    public var isInstalled: Bool

    public init(user: String?, isInstalled: Bool) {
        self.user = user
        self.isInstalled = isInstalled
    }
}

/// 主機主題的主機端(#23、#757):讀主機 herdr 的 `[theme]`,經同意後放主題參考檔,關閉時移除。
public protocol HostThemeProviding: Sendable {
    func inspect() async throws -> HostThemeInspection
    func install() async throws
    func restore() async throws
    /// 條件式讀主題(沒有已知版本時一定讀):版本沒變是 `.unchanged`;沒有設定、沒有 `[theme]`、設定檔壞掉都是預設主題。
    func readTheme(ifChangedFrom known: HostFileVersion?) async throws -> HostFileUpdate<HostTheme>
}
