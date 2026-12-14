import Foundation

/// 主機上舊版 app 留下的主題參考檔(`theme_reference.*`):只剩查詢與移除。
public protocol HostThemeReferenceClearing: Sendable {
    func isInstalled() async throws -> Bool
    func remove() async throws
}

/// 連線建立後清除主題參考檔(#1347):已安裝才移除;唯讀或讀不到是否唯讀都不動,任何失敗都靜默略過,下次連線再試。
public enum HostThemeReferenceCleanup {
    @MainActor
    public static func run(host: any HostThemeReferenceClearing, isReadOnly: @MainActor () async throws -> Bool) async {
        guard (try? await isReadOnly()) == false else { return }
        guard (try? await host.isInstalled()) == true else { return }
        try? await host.remove()
    }
}
