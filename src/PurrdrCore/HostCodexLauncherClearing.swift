import Foundation

/// 主機上舊版 app 裝的 Codex 啟動器(`codex_launcher.*`):app 已移除這項功能,只剩查詢與移除。
public protocol HostCodexLauncherClearing: Sendable {
    func isInstalled() async throws -> Bool
    func remove() async throws
}

public enum CodexLauncherError: Error, Equatable {
    /// `~/.local/bin/codex` 已經是使用者自己的檔案(主機的錯誤碼,清除時忽略)。
    case codexAlreadyThere
    /// 主機回報不支援(主機的錯誤碼,清除時忽略)。
    case unsupported
}

/// 連線建立後清除 Codex 啟動器(#1484):已安裝才移除;唯讀或讀不到是否唯讀都不動,任何失敗都靜默略過,下次連線再試。
public enum HostCodexLauncherCleanup {
    @MainActor
    public static func run(host: any HostCodexLauncherClearing, isReadOnly: @MainActor () async throws -> Bool) async {
        guard (try? await isReadOnly()) == false else { return }
        guard (try? await host.isInstalled()) == true else { return }
        try? await host.remove()
    }
}
