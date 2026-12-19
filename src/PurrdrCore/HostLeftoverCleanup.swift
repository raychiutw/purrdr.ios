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
    /// 用 task group:呼叫端被取消時,讀唯讀與各清理一併取消。
    @MainActor
    public static func runAll(_ hosts: [any HostLeftoverClearing], isReadOnly: @escaping @MainActor () async throws -> Bool) async {
        guard !hosts.isEmpty, (try? await isReadOnly()) == false else { return }
        await withDiscardingTaskGroup { group in
            for host in hosts {
                group.addTask {
                    await run(host: host, isReadOnly: { false })
                }
            }
        }
    }
}
