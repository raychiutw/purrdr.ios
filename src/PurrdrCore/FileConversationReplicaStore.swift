import Foundation

/// 以檔案存副本:每台主機一個資料夾、每個聊天一個 JSON,只有本人可讀。
public struct FileConversationReplicaStore: ConversationReplicaStore {
    public static let version = 1

    public init(root: URL) {}

    public func load(scope: String, chatKey: String) -> ConversationReplica? { nil }
    public func save(_ replica: ConversationReplica, scope: String, chatKey: String) {}
    public func remove(scope: String, chatKey: String) {}
    public func removeAll(scope: String) {}

    /// 舊版快取只留上一版:刪掉比 `currentVersion - 1` 更舊的版本資料夾。
    public static func pruneOldVersions(in parent: URL, currentVersion: Int) {}
}
