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
    public init(reader: any JournalReading, store: any ConversationReplicaStore, scope: String, hostId: String) {}

    @discardableResult
    public func sync(path: String, chatKey: String) async throws -> ConversationReplica {
        throw ReplicaSyncError.inconsistent
    }
}
