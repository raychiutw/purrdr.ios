import Crypto
import Foundation

/// 以檔案存副本:每台主機一個資料夾、每個聊天一個 JSON,只有本人可讀。
public struct FileConversationReplicaStore: ConversationReplicaStore {
    public static let version = 1
    private static let directoryPrefix = "replica-v"

    private let root: URL

    /// - Parameter root: 放所有版本資料夾的上層;副本在 `replica-v<版本>` 底下。
    public init(root: URL) {
        self.root = root.appending(path: "\(Self.directoryPrefix)\(Self.version)", directoryHint: .isDirectory)
    }

    public func load(scope: String, chatKey: String) -> ConversationReplica? {
        let file = fileURL(scope: scope, chatKey: chatKey)
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard let replica = try? JSONDecoder().decode(ConversationReplica.self, from: data), replica.isConsistent else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return replica
    }

    public func save(_ replica: ConversationReplica, scope: String, chatKey: String) {
        guard replica.isConsistent, let data = try? JSONEncoder().encode(replica) else { return }
        try? FileManager.default.createDirectory(at: scopeDirectory(scope), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = fileURL(scope: scope, chatKey: chatKey)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public func remove(scope: String, chatKey: String) {
        try? FileManager.default.removeItem(at: fileURL(scope: scope, chatKey: chatKey))
    }

    public func removeAll(scope: String) {
        try? FileManager.default.removeItem(at: scopeDirectory(scope))
    }

    /// 舊版快取只留上一版:刪掉比 `currentVersion - 1` 更舊的版本資料夾。
    public static func pruneOldVersions(in parent: URL, currentVersion: Int) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in names where name.hasPrefix(directoryPrefix) {
            guard let version = Int(name.dropFirst(directoryPrefix.count)), version < currentVersion - 1 else { continue }
            try? FileManager.default.removeItem(at: parent.appending(path: name, directoryHint: .isDirectory))
        }
    }

    private func scopeDirectory(_ scope: String) -> URL {
        root.appending(path: Self.digest(scope), directoryHint: .isDirectory)
    }

    private func fileURL(scope: String, chatKey: String) -> URL {
        scopeDirectory(scope).appending(path: Self.digest(chatKey) + ".json", directoryHint: .notDirectory)
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
