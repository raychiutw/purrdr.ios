import Foundation

/// 主機上 Codex 啟動器的狀態(`codex_launcher.status`)。
public struct CodexLauncherInspection: Sendable, Equatable {
    /// `~/.local/bin/codex` 是 Purrdr 裝的(先前 app 用 SSH 裝的也算)。
    public var isInstalled: Bool
    /// 主機回報這個平台可以安裝。
    public var isSupported: Bool

    public init(isInstalled: Bool, isSupported: Bool) {
        self.isInstalled = isInstalled
        self.isSupported = isSupported
    }
}

public enum CodexLauncherError: Error, Equatable {
    /// `~/.local/bin/codex` 已經是使用者自己的檔案:不覆蓋。
    case codexAlreadyThere
    /// 主機回報不能安裝(`codex_launcher_unsupported`)。
    case unsupported
}

/// Codex 啟動器的主機端:一律經主機服務(ADR-0023),主機服務沒有或太舊時照實回報,不退回 SSH。
public protocol CodexLauncherProviding: Sendable {
    func inspect() async throws -> CodexLauncherInspection
    func install() async throws
    func restore() async throws
}
