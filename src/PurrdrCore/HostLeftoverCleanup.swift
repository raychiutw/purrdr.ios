import Foundation

/// 舊版 app 留在主機上的東西(主題參考檔、Codex 啟動器…):只剩查詢與移除。
/// 新增一項連線後的一次性清理,只要提供這兩個操作,執行規則(唯讀不動、失敗靜默)都在 `HostLeftoverCleanup`。
public protocol HostLeftoverClearing: Sendable {
    func isInstalled() async throws -> Bool
    func remove() async throws
}

/// 連線建立後清除舊版 app 留下的東西(#1347、#1484):已安裝才移除;唯讀或讀不到是否唯讀都不動,任何失敗都靜默略過,下次連線再試。
public enum HostLeftoverCleanup {
    @MainActor
    public static func run(host: any HostLeftoverClearing, isReadOnly: @MainActor () async throws -> Bool) async {
        guard (try? await isReadOnly()) == false else { return }
        guard (try? await host.isInstalled()) == true else { return }
        try? await host.remove()
    }

    /// 一次連線的所有清理:唯讀狀態**只讀一次**、交給每個清理;各清理並行,一個卡住不影響另一個。
    @MainActor
    public static func runAll(_ hosts: [any HostLeftoverClearing], isReadOnly: @escaping @MainActor () async throws -> Bool) async {
        guard !hosts.isEmpty else { return }
        let readOnly = Task { @MainActor in try? await isReadOnly() }
        let runs = hosts.map { host in
            Task { @MainActor in
                await run(host: host, isReadOnly: {
                    guard let value = await readOnly.value else { throw CancellationError() }
                    return value
                })
            }
        }
        for run in runs { await run.value }
    }
}
