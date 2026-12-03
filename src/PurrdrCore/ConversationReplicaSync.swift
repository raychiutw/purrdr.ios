import Foundation

/// 讀事件日誌的來源(主機服務連線)。
public protocol JournalReading: Sendable {
    func readJournal(path: String, position: HostServiceProtocol.JournalPosition?) async throws -> HostServiceProtocol.JournalReadResult
}

/// 副本的持久層。`scope` 是主機身分(刪除主機時整批清掉),`chatKey` 是那台主機上的聊天。
public protocol ConversationReplicaStore: Sendable {
    func load(scope: String, chatKey: String) -> ConversationReplica?
    func save(_ replica: ConversationReplica, scope: String, chatKey: String)
    func remove(scope: String, chatKey: String)
    func removeAll(scope: String)
}

public enum ReplicaSyncError: Error, Equatable {
    /// 不帶位置重讀後位置仍對不上。
    case inconsistent
}

/// 斷線回來只補差異:用副本的位置續讀,對不上就丟掉重抓。
public struct ConversationReplicaSync: Sendable {
    private let reader: any JournalReading
    private let store: any ConversationReplicaStore
    private let scope: String
    private let hostId: String
    private let now: @Sendable () -> Date

    public init(
        reader: any JournalReading, store: any ConversationReplicaStore, scope: String, hostId: String,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.now = now
        self.reader = reader
        self.store = store
        self.scope = scope
        self.hostId = hostId
    }

    @discardableResult
    public func sync(path: String, chatKey: String) async throws -> ConversationReplica {
        var replica = store.load(scope: scope, chatKey: chatKey)
        if let stored = replica, stored.hostId != hostId {
            replica = nil
        }
        var hasRefetched = false
        while true {
            let result = try await reader.readJournal(path: path, position: replica?.position)
            switch ConversationReplica.merge(replica, with: result, connectedHostId: hostId) {
            case .updated(var merged, _):
                merged.markUpdated(at: now())
                replica = merged
                store.save(merged, scope: scope, chatKey: chatKey)
                if !result.more { return merged }
            case .refetch:
                store.remove(scope: scope, chatKey: chatKey)
                guard !hasRefetched else { throw ReplicaSyncError.inconsistent }
                hasRefetched = true
                replica = nil
            }
        }
    }
}
